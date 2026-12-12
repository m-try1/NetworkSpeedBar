import Darwin
import Foundation

/// Samples per-process network speed with the system's `nettop`, but only
/// while `start()` is active (the app calls it when the menu opens and
/// `stop()` when it closes), so the menu bar's normal cost stays unchanged.
///
/// One nettop process runs for as long as the menu is open
/// (`nettop -P -L 0 -s 1`: a sample every second, until it is stopped).
/// Starting nettop is the expensive part (measured on the Mac: about 1.4 s
/// of CPU per launch), so it is launched once per menu opening, not once per
/// sample. Each speed is the difference between two consecutive samples.
///
/// nettop's output goes to a pseudo-terminal, not a pipe, so it is written
/// line by line instead of being held in a pipe buffer.
final class ProcessTrafficSampler {
    /// Called on the main thread with the latest speeds, or nil when nettop
    /// could not be read.
    var onUpdate: (([ProcessTraffic]?) -> Void)?

    private static let nettopPath = "/usr/bin/nettop"
    private static let sampleSeconds: TimeInterval = 1
    private static let baseArguments = ["-P", "-L", "0", "-s", "1", "-x", "-J", "bytes_in,bytes_out"]
    /// Leave out loopback traffic, like the menu bar total does.
    private static let preferredArguments = baseArguments + ["-t", "external"]
    /// nettop writes a whole sample in one burst; this much silence ends it.
    private static let quietGap: TimeInterval = 0.15

    private let queue = DispatchQueue(label: "NetworkSpeedBar.ProcessTrafficSampler", qos: .utility)

    // All state below is used on `queue` only.
    private var wanted = false
    private var session = 0
    private var process: Process?
    private var readSource: DispatchSourceRead?
    private var parser = NettopStreamParser()
    private var previousSample: [NettopParser.Row]?
    private var quietTimer: DispatchWorkItem?
    private var samplesThisLaunch = 0
    private var usePreferredArguments = true

    deinit {
        // Best effort if the controller ever goes away while sampling.
        process?.terminate()
        readSource?.cancel()
    }

    func start() {
        queue.async { [weak self] in
            guard let self, !self.wanted else { return }
            self.wanted = true
            self.launch()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self, self.wanted else { return }
            self.wanted = false
            self.shutDown()
        }
    }

    // MARK: - Launch and stop (on `queue`)

    private func launch() {
        session += 1
        let thisSession = session
        parser = NettopStreamParser()
        previousSample = nil
        samplesThisLaunch = 0

        guard let terminal = PseudoTerminal.open() else {
            report(nil)
            return
        }

        let child = Process()
        child.executableURL = URL(fileURLWithPath: Self.nettopPath)
        child.arguments = usePreferredArguments ? Self.preferredArguments : Self.baseArguments
        let childOutput = FileHandle(fileDescriptor: terminal.secondary, closeOnDealloc: true)
        child.standardOutput = childOutput
        child.standardError = FileHandle.nullDevice
        child.standardInput = FileHandle.nullDevice
        child.terminationHandler = { [weak self] _ in
            self?.queue.async { self?.childExited(session: thisSession) }
        }

        do {
            try child.run()
        } catch {
            try? childOutput.close()
            Darwin.close(terminal.primary)
            report(nil)
            return
        }
        // The child has its own copy; closing ours lets reads end when it exits.
        try? childOutput.close()
        process = child

        let source = DispatchSource.makeReadSource(fileDescriptor: terminal.primary, queue: queue)
        source.setEventHandler { [weak self] in
            self?.readAvailable(fd: terminal.primary, session: thisSession)
        }
        source.setCancelHandler {
            Darwin.close(terminal.primary)
        }
        readSource = source
        source.resume()
    }

    private func shutDown() {
        session += 1 // late callbacks from the old nettop are ignored
        quietTimer?.cancel()
        quietTimer = nil
        readSource?.cancel()
        readSource = nil
        if let process, process.isRunning {
            process.terminate()
        }
        process = nil
        previousSample = nil
    }

    private func childExited(session exited: Int) {
        guard exited == session else { return } // already stopped or replaced
        let hadSamples = samplesThisLaunch > 0
        shutDown()
        guard wanted else { return }

        if !hadSamples && usePreferredArguments {
            // This macOS may not know `-t external`: try once without it.
            usePreferredArguments = false
            launch()
            return
        }
        report(nil)
        // nettop died while the menu is open: try again shortly, never in a
        // tight loop.
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.wanted, self.process == nil else { return }
            self.launch()
        }
    }

    // MARK: - Reading (on `queue`)

    private func readAvailable(fd: Int32, session current: Int) {
        guard current == session else { return }
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        let count = buffer.withUnsafeMutableBytes { raw in
            Darwin.read(fd, raw.baseAddress, raw.count)
        }
        if count < 0 && (errno == EAGAIN || errno == EINTR) {
            return // nothing to read right now
        }
        guard count > 0 else {
            // EOF or EIO: nettop has exited; the termination handler cleans up.
            readSource?.cancel()
            readSource = nil
            return
        }

        let text = String(decoding: buffer[0..<count], as: UTF8.self)
        for sample in parser.feed(text) {
            handle(sample)
        }

        quietTimer?.cancel()
        let timer = DispatchWorkItem { [weak self] in
            guard let self, current == self.session else { return }
            if let sample = self.parser.finishSample() {
                self.handle(sample)
            }
        }
        quietTimer = timer
        queue.asyncAfter(deadline: .now() + Self.quietGap, execute: timer)
    }

    private func handle(_ sample: [NettopParser.Row]) {
        samplesThisLaunch += 1
        defer { previousSample = sample }
        guard let previousSample else { return } // first sample: totals only
        report(NettopParser.rates(from: previousSample, to: sample, fallbackInterval: Self.sampleSeconds))
    }

    private func report(_ traffic: [ProcessTraffic]?) {
        guard wanted else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onUpdate?(traffic)
        }
    }
}

/// A pseudo-terminal pair: nettop writes to `secondary`, we read `primary`.
private struct PseudoTerminal {
    let primary: Int32
    let secondary: Int32

    static func open() -> PseudoTerminal? {
        let primary = posix_openpt(O_RDWR | O_NOCTTY)
        guard primary >= 0 else { return nil }
        guard grantpt(primary) == 0, unlockpt(primary) == 0, let name = ptsname(primary) else {
            Darwin.close(primary)
            return nil
        }
        let secondary = Darwin.open(String(cString: name), O_RDWR | O_NOCTTY)
        guard secondary >= 0 else {
            Darwin.close(primary)
            return nil
        }
        // Raw mode: no echo and no "\n" -> "\r\n" rewriting.
        var settings = termios()
        if tcgetattr(secondary, &settings) == 0 {
            cfmakeraw(&settings)
            _ = tcsetattr(secondary, TCSANOW, &settings)
        }
        // Reads on our side must never block the queue.
        let flags = fcntl(primary, F_GETFL)
        _ = fcntl(primary, F_SETFL, flags | O_NONBLOCK)
        return PseudoTerminal(primary: primary, secondary: secondary)
    }
}
