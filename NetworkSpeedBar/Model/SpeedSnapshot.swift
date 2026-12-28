import Foundation

/// Cumulative byte counters of one interface, as the kernel reports them.
struct InterfaceCounters: Equatable {
    let rxBytes: UInt64
    let txBytes: UInt64
}

struct SpeedSnapshot {
    /// By interface name.
    let counters: [String: InterfaceCounters]
    /// Seconds on a monotonic clock that keeps running during sleep.
    let timestamp: TimeInterval
}

/// Turns successive counter snapshots into speeds and session totals.
///
/// Differences are taken per interface, never between the sums:
/// - an interface seen for the first time (or again after being away) only
///   sets its baseline, so its whole count does not show up as one spike;
/// - a counter that got smaller (32-bit wrap or a reset; they look the same)
///   counts as 0 for that sample. A wrap therefore loses one sample.
struct SpeedCalculator {
    /// Samples closer together than this are ignored: counters move in
    /// bursts, and dividing a burst by a few microseconds gives a huge speed.
    static let minimumInterval: TimeInterval = 0.2

    private var last: SpeedSnapshot?
    private(set) var rxBytesPerSecond: UInt64 = 0
    private(set) var txBytesPerSecond: UInt64 = 0
    private(set) var totalRxBytes: UInt64 = 0
    private(set) var totalTxBytes: UInt64 = 0

    mutating func add(_ snapshot: SpeedSnapshot) {
        guard let previous = last else {
            last = snapshot
            return
        }
        let interval = snapshot.timestamp - previous.timestamp
        guard interval >= Self.minimumInterval else { return } // keep the older baseline
        last = snapshot

        var rxDelta: UInt64 = 0
        var txDelta: UInt64 = 0
        for (name, now) in snapshot.counters {
            guard let before = previous.counters[name] else { continue }
            if now.rxBytes >= before.rxBytes { rxDelta &+= now.rxBytes - before.rxBytes }
            if now.txBytes >= before.txBytes { txDelta &+= now.txBytes - before.txBytes }
        }

        totalRxBytes &+= rxDelta
        totalTxBytes &+= txDelta
        rxBytesPerSecond = UInt64(Double(rxDelta) / interval)
        txBytesPerSecond = UInt64(Double(txDelta) / interval)
    }

    /// Zeroes speeds and totals and starts again from `snapshot` (nil when the
    /// counters could not be read: the next one becomes the baseline).
    mutating func reset(to snapshot: SpeedSnapshot?) {
        self = SpeedCalculator()
        last = snapshot
    }
}
