import Foundation

/// Network speed of one process over the last sampling interval.
struct ProcessTraffic: Equatable {
    let pid: Int32
    let name: String
    let rxBytesPerSecond: UInt64
    let txBytesPerSecond: UInt64

    var totalBytesPerSecond: UInt64 { rxBytesPerSecond &+ txBytesPerSecond }
}

/// Parses the CSV that `nettop -P -L <n> -x -J bytes_in,bytes_out` prints.
///
/// Shape seen on macOS (one header per sample, a trailing comma on every
/// line, no time column because `-J` lists only the two byte counters):
///
///     ,bytes_in,bytes_out,
///     Google Chrome H.1234,5678,910,
///
/// Older or other nettop builds may put a time column first:
///
///     time,,bytes_in,bytes_out,
///     08:40:01.123456,Google Chrome H.1234,5678,910,
///
/// Both are accepted. The process column is "<process name>.<pid>"; the name
/// itself may contain dots, spaces or even commas, so the numbers are read
/// from the end.
enum NettopParser {
    struct Row: Equatable {
        let secondsOfDay: TimeInterval?
        let pid: Int32
        let name: String
        let bytesIn: UInt64
        let bytesOut: UInt64
    }

    /// Splits the output into samples. A sample starts at a header line, or
    /// when a pid shows up a second time (in case nettop prints the header
    /// only once).
    static func parseSamples(_ text: String) -> [[Row]] {
        var samples: [[Row]] = []
        var current: [Row] = []
        var seenPids = Set<Int32>()
        var bytesOutFirst = false

        func flush() {
            if !current.isEmpty {
                samples.append(current)
            }
            current = []
            seenPids = []
        }

        for rawLine in text.split(whereSeparator: { $0.isNewline }) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if isHeader(line) {
                flush()
                let columns = line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                if let inIndex = columns.firstIndex(of: "bytes_in"),
                   let outIndex = columns.firstIndex(of: "bytes_out") {
                    bytesOutFirst = outIndex < inIndex
                }
                continue
            }
            guard let row = parseRow(line, bytesOutFirst: bytesOutFirst) else { continue }
            if seenPids.contains(row.pid) {
                flush()
            }
            seenPids.insert(row.pid)
            current.append(row)
        }
        flush()
        return samples
    }

    static func parseRow(_ line: String, bytesOutFirst: Bool = false) -> Row? {
        var fields = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        while let last = fields.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            fields.removeLast()
        }
        guard fields.count >= 3 else { return nil }

        let count = fields.count
        guard
            let last = UInt64(fields[count - 1].trimmingCharacters(in: .whitespaces)),
            let secondLast = UInt64(fields[count - 2].trimmingCharacters(in: .whitespaces))
        else { return nil }
        let bytesIn = bytesOutFirst ? last : secondLast
        let bytesOut = bytesOutFirst ? secondLast : last

        // A leading time column is present only if the first field is a time.
        let time = count >= 4 ? parseTime(fields[0]) : nil
        let nameStart = time == nil ? 0 : 1
        let nameAndPid = fields[nameStart..<(count - 2)].joined(separator: ",")
        guard let dot = nameAndPid.lastIndex(of: ".") else { return nil }
        let pidText = nameAndPid[nameAndPid.index(after: dot)...]
        guard !pidText.isEmpty, pidText.allSatisfy({ $0.isASCII && $0.isNumber }),
              let pid = Int32(pidText) else { return nil }
        let name = String(nameAndPid[..<dot]).trimmingCharacters(in: .whitespaces)

        return Row(
            secondsOfDay: time,
            pid: pid,
            name: name.isEmpty ? "pid \(pid)" : name,
            bytesIn: bytesIn,
            bytesOut: bytesOut
        )
    }

    /// The header line names the columns, e.g. ",bytes_in,bytes_out,".
    static func isHeader(_ line: String) -> Bool {
        line.split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces) == "bytes_in" }
    }

    /// "08:40:01.123456" -> seconds since midnight.
    static func parseTime(_ text: String) -> TimeInterval? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard parts.count == 3,
              let hours = Double(parts[0]),
              let minutes = Double(parts[1]),
              let seconds = Double(parts[2]) else { return nil }
        return hours * 3600 + minutes * 60 + seconds
    }

    /// Per-process speed between two samples of the same nettop run.
    /// Processes with no traffic are left out; the result is sorted by
    /// total speed, fastest first.
    static func rates(from first: [Row], to second: [Row], fallbackInterval: TimeInterval) -> [ProcessTraffic] {
        var interval = fallbackInterval
        if let t1 = first.first?.secondsOfDay, let t2 = second.first?.secondsOfDay {
            var measured = t2 - t1
            if measured < 0 { measured += 86_400 } // crossed midnight
            if measured > 0.2, measured < 10 { interval = measured }
        }
        interval = max(interval, 0.001)

        var previous: [Int32: Row] = [:]
        for row in first { previous[row.pid] = row }

        var result: [ProcessTraffic] = []
        for row in second {
            let before = previous[row.pid]
            // A pid missing from the first sample only has flows that started
            // during the interval, so its whole count is new traffic.
            let rxDelta = delta(row.bytesIn, before?.bytesIn ?? 0)
            let txDelta = delta(row.bytesOut, before?.bytesOut ?? 0)
            guard rxDelta > 0 || txDelta > 0 else { continue }
            result.append(ProcessTraffic(
                pid: row.pid,
                name: row.name,
                rxBytesPerSecond: UInt64(Double(rxDelta) / interval),
                txBytesPerSecond: UInt64(Double(txDelta) / interval)
            ))
        }

        return result.sorted {
            if $0.totalBytesPerSecond != $1.totalBytesPerSecond {
                return $0.totalBytesPerSecond > $1.totalBytesPerSecond
            }
            return $0.pid < $1.pid
        }
    }

    /// Counters can drop when a socket closes; treat that as no traffic.
    private static func delta(_ now: UInt64, _ before: UInt64) -> UInt64 {
        now >= before ? now - before : 0
    }
}

/// Incremental parser for a long-running `nettop -L 0` stream.
///
/// Feed it raw text as it arrives. A sample is complete when the next
/// header (or a repeated pid) shows up, or when the caller sees the stream go
/// quiet and calls `finishSample()`; nettop writes each sample in one burst.
struct NettopStreamParser {
    private var partialLine = ""
    private var current: [NettopParser.Row] = []
    private var seenPids = Set<Int32>()
    private var bytesOutFirst = false

    /// Returns the samples completed by this chunk.
    mutating func feed(_ text: String) -> [[NettopParser.Row]] {
        partialLine += text
        var completed: [[NettopParser.Row]] = []

        // Keep the last, possibly unfinished line for the next chunk.
        guard let lastBreak = partialLine.lastIndex(where: { $0.isNewline }) else {
            if partialLine.count > 64 * 1024 { partialLine = "" } // never grow without bound
            return completed
        }
        let ready = partialLine[..<lastBreak]
        partialLine = String(partialLine[partialLine.index(after: lastBreak)...])

        for rawLine in ready.split(whereSeparator: { $0.isNewline }) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if NettopParser.isHeader(line) {
                if let sample = finishSample() { completed.append(sample) }
                let columns = line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                if let inIndex = columns.firstIndex(of: "bytes_in"),
                   let outIndex = columns.firstIndex(of: "bytes_out") {
                    bytesOutFirst = outIndex < inIndex
                }
                continue
            }
            guard let row = NettopParser.parseRow(line, bytesOutFirst: bytesOutFirst) else { continue }
            if seenPids.contains(row.pid), let sample = finishSample() {
                completed.append(sample)
            }
            seenPids.insert(row.pid)
            current.append(row)
        }
        return completed
    }

    /// Closes the sample in progress, if it has any rows.
    mutating func finishSample() -> [NettopParser.Row]? {
        defer {
            current = []
            seenPids = []
        }
        return current.isEmpty ? nil : current
    }
}

/// Moving average of the last few per-process samples, so the menu's
/// numbers and order change smoothly instead of jumping every second.
/// A process missing from a sample had no traffic in it and counts as 0.
struct ProcessTrafficAverager {
    let windowSize: Int
    private var window: [[ProcessTraffic]] = []

    init(windowSize: Int) {
        self.windowSize = max(windowSize, 1)
    }

    mutating func reset() {
        window = []
    }

    /// Adds one sample and returns the averages over the samples kept so
    /// far (at most `windowSize`), sorted fastest first.
    mutating func add(_ sample: [ProcessTraffic]) -> [ProcessTraffic] {
        window.append(sample)
        if window.count > windowSize {
            window.removeFirst(window.count - windowSize)
        }

        var rx: [Int32: UInt64] = [:]
        var tx: [Int32: UInt64] = [:]
        var names: [Int32: String] = [:]
        for sample in window {
            for entry in sample {
                rx[entry.pid, default: 0] &+= entry.rxBytesPerSecond
                tx[entry.pid, default: 0] &+= entry.txBytesPerSecond
                names[entry.pid] = entry.name // the newest sample wins
            }
        }

        let count = UInt64(window.count)
        return names.map { pid, name in
            ProcessTraffic(
                pid: pid,
                name: name,
                rxBytesPerSecond: (rx[pid] ?? 0) / count,
                txBytesPerSecond: (tx[pid] ?? 0) / count
            )
        }
        .filter { $0.totalBytesPerSecond > 0 }
        .sorted {
            if $0.totalBytesPerSecond != $1.totalBytesPerSecond {
                return $0.totalBytesPerSecond > $1.totalBytesPerSecond
            }
            return $0.pid < $1.pid
        }
    }
}
