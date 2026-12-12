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

    private var bucketStart: Date?
    private var bucketRxBytes: UInt64 = 0
    private var bucketTxBytes: UInt64 = 0

    /// Adds the bytes moved since the previous call. Returns true when a
    /// bucket was finished, i.e. the chart has a new point.
    @discardableResult
    func add(rxBytes: UInt64, txBytes: UInt64, at now: Date = Date()) -> Bool {
        guard let start = bucketStart else {
            bucketStart = now
            return false
        }

        bucketRxBytes &+= rxBytes
        bucketTxBytes &+= txBytes

        let elapsed = now.timeIntervalSince(start)
        if elapsed < 0 {
            // Clock went backwards: start a fresh bucket.
            resetBucket(at: now)
            return false
        }
        guard elapsed >= Self.bucketSeconds else { return false }

        // After sleep the gap can span many buckets: spread the average over
        // all of them so the time axis stays right.
        let buckets = min(max(Int(elapsed / Self.bucketSeconds), 1), Self.capacity)
        let rxSpeed = Float(Double(bucketRxBytes) / elapsed)
        let txSpeed = Float(Double(bucketTxBytes) / elapsed)
        for _ in 0..<buckets {
            append(rx: rxSpeed, tx: txSpeed)
        }
        resetBucket(at: now)
        return true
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

    private func resetBucket(at now: Date) {
        bucketStart = now
        bucketRxBytes = 0
        bucketTxBytes = 0
    }
}
