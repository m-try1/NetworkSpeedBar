import Foundation

/// The last hour of total upload/download speed, for the menu's chart.
///
/// Fed from the menu bar's existing samples (no extra sampling): bytes are
/// summed into 10-second buckets, and each finished bucket's average speed
/// goes into a fixed ring of 360 points (one hour). That is about 3 KB in
/// total and a few additions per tick.
final class SpeedHistory {
    static let bucketSeconds: TimeInterval = 10
    static let capacity = 360 // 360 x 10 s = 1 hour

    private var rx = [Float](repeating: 0, count: SpeedHistory.capacity)
    private var tx = [Float](repeating: 0, count: SpeedHistory.capacity)
    private var head = 0 // next slot to write
    private(set) var count = 0

    /// A longer pause between two calls means the Mac slept (the longest
    /// refresh interval is 5 s).
    static let gapSeconds: TimeInterval = 30

    // Seconds on the clock of `monotonicSeconds()`.
    private var bucketStart: TimeInterval?
    private var lastAdd: TimeInterval = 0
    private var bucketRxBytes: UInt64 = 0
    private var bucketTxBytes: UInt64 = 0

    /// Adds the bytes moved since the previous call. Returns true when a
    /// bucket was finished, i.e. the chart has a new point.
    @discardableResult
    func add(rxBytes: UInt64, txBytes: UInt64, at now: TimeInterval = monotonicSeconds()) -> Bool {
        guard let start = bucketStart else {
            bucketStart = now
            lastAdd = now
            return false
        }

        let previous = lastAdd
        lastAdd = now
        if now - previous > Self.gapSeconds {
            closeBeforeGap(start: start, end: previous, now: now)
            return true
        }

        bucketRxBytes &+= rxBytes
        bucketTxBytes &+= txBytes

        let elapsed = now - start
        guard elapsed >= Self.bucketSeconds else { return false }

        // A short pause can still span several buckets: repeat the average so
        // the time axis stays right.
        let rxSpeed = Float(Double(bucketRxBytes) / elapsed)
        let txSpeed = Float(Double(bucketTxBytes) / elapsed)
        for _ in 0..<max(Int(elapsed / Self.bucketSeconds), 1) {
            append(rx: rxSpeed, tx: txSpeed)
        }
        resetBucket(at: now)
        return true
    }

    /// The bucket open before a sleep becomes one point at its awake speed,
    /// the rest of the gap is 0 so the time axis stays right. The bytes of
    /// the call that spans the gap are left out of the chart (they would be
    /// a false spike or a false plateau); the session totals still have them.
    private func closeBeforeGap(start: TimeInterval, end: TimeInterval, now: TimeInterval) {
        let awake = end - start
        append(
            rx: awake > 0 ? Float(Double(bucketRxBytes) / awake) : 0,
            tx: awake > 0 ? Float(Double(bucketTxBytes) / awake) : 0
        )
        let zeros = min(max(Int((now - start) / Self.bucketSeconds) - 1, 0), Self.capacity)
        for _ in 0..<zeros {
            append(rx: 0, tx: 0)
        }
        resetBucket(at: now)
    }

    /// Oldest first.
    func points() -> (rx: [Float], tx: [Float]) {
        var rxOut: [Float] = []
        var txOut: [Float] = []
        rxOut.reserveCapacity(count)
        txOut.reserveCapacity(count)
        let first = (head - count + Self.capacity) % Self.capacity
        for offset in 0..<count {
            let index = (first + offset) % Self.capacity
            rxOut.append(rx[index])
            txOut.append(tx[index])
        }
        return (rxOut, txOut)
    }

    private func append(rx rxSpeed: Float, tx txSpeed: Float) {
        rx[head] = rxSpeed
        tx[head] = txSpeed
        head = (head + 1) % Self.capacity
        count = min(count + 1, Self.capacity)
    }

    private func resetBucket(at now: TimeInterval) {
        bucketStart = now
        bucketRxBytes = 0
        bucketTxBytes = 0
    }
}
