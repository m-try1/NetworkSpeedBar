import Foundation

/// Samples per-process network speed with the system's `nettop`, but only
/// while `start()` is active (the app calls it when the menu opens and
/// `stop()` when it closes), so the menu bar's normal cost stays unchanged.
///
/// Each round runs `nettop -L 2 -s 1`: two samples one second apart, then
/// nettop exits. The speed is the difference between the two samples, so we
/// never depend on nettop flushing a long-running pipe.
final class ProcessTrafficSampler {
    /// Called on the main thread with the latest speeds, or nil when nettop
    /// could not be read.
    var onUpdate: (([ProcessTraffic]?) -> Void)?

    private static let nettopPath = "/usr/bin/nettop"
    private static let sampleSeconds: TimeInterval = 1
    private static let baseArguments = ["-P", "-L", "2", "-s", "1", "-x", "-J", "bytes_in,bytes_out"]
    /// Leave out loopback traffic, like the menu bar total does.
    private static let preferredArguments = baseArguments + ["-t", "external"]

    private let queue = DispatchQueue(label: "NetworkSpeedBar.ProcessTrafficSampler", qos: .utility)
    private let lock = NSLock()

    // Main thread only.
    private var isRunning = false
    private var generation = 0

    // Guarded by `lock`.
    private var currentProcess: Process?
    private var usePreferredArguments = true
    private var activeRound = 0

    deinit {
        terminateCurrentProcess()
    }

    func start() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !isRunning else { return }
        isRunning = true
        generation += 1
        setActiveRound(generation)
        scheduleRound(generation: generation, delay: 0)
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard isRunning else { return }
        isRunning = false
        generation += 1
        setActiveRound(generation)
        terminateCurrentProcess()
    }

    private func scheduleRound(generation round: Int, delay: TimeInterval) {
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            let startedAt = Date()
            let result = self.sampleOnce(round: round)
            let elapsed = Date().timeIntervalSince(startedAt)

            DispatchQueue.main.async { [weak self] in
                guard let self, self.isRunning, round == self.generation else { return }
                self.onUpdate?(result)
                // Back off when nettop fails or returns at once, so a broken
                // nettop can never turn into a busy loop.
                let nextDelay: TimeInterval
                if result == nil {
                    nextDelay = 2
                } else if elapsed < Self.sampleSeconds / 2 {
                    nextDelay = Self.sampleSeconds
                } else {
                    nextDelay = 0
                }
                self.scheduleRound(generation: round, delay: nextDelay)
            }
        }
    }

    /// Runs one nettop round on `queue`. Falls back to the arguments without
    /// `-t external` once if this macOS version rejects them.
    private func sampleOnce(round: Int) -> [ProcessTraffic]? {
        lock.lock()
        let preferred = usePreferredArguments
        let isCurrent = activeRound == round
        lock.unlock()
        guard isCurrent else { return nil }

        if preferred {
            if let traffic = runNettop(arguments: Self.preferredArguments) {
                return traffic
            }
            // Stopped while nettop ran (menu closed): not a reason to fall back.
            guard isActive(round) else { return nil }
            guard let traffic = runNettop(arguments: Self.baseArguments) else { return nil }
            lock.lock()
            usePreferredArguments = false
            lock.unlock()
            return traffic
        }
        return runNettop(arguments: Self.baseArguments)
    }

    private func runNettop(arguments: [String]) -> [ProcessTraffic]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.nettopPath)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        lock.lock()
        currentProcess = process
        lock.unlock()

        // Read to EOF before waiting, so a full pipe can never block nettop.
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        lock.lock()
        if currentProcess === process { currentProcess = nil }
        lock.unlock()

        guard process.terminationReason == .exit else { return nil }
        // Lossy decoding: one odd process name must not hide every row.
        let text = String(decoding: data, as: UTF8.self)

        let samples = NettopParser.parseSamples(text)
        guard samples.count >= 2 else { return nil }
        return NettopParser.rates(
            from: samples[samples.count - 2],
            to: samples[samples.count - 1],
            fallbackInterval: Self.sampleSeconds
        )
    }

    private func setActiveRound(_ round: Int) {
        lock.lock()
        activeRound = round
        lock.unlock()
    }

    private func isActive(_ round: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeRound == round
    }

    private func terminateCurrentProcess() {
        lock.lock()
        let process = currentProcess
        lock.unlock()
        if let process, process.isRunning {
            process.terminate()
        }
    }
}
