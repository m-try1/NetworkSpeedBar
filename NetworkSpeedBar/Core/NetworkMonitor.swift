import CoreWLAN
import Darwin
import Foundation

struct NetworkSpeed {
    let rxBytesPerSecond: UInt64
    let txBytesPerSecond: UInt64
    let activeInterfaces: [String]
    let totalRxBytes: UInt64
    let totalTxBytes: UInt64
}

/// Seconds since boot, including time asleep, unaffected by clock changes.
func monotonicSeconds() -> TimeInterval {
    TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
}

final class NetworkMonitor {
    private var calculator = SpeedCalculator()

    /// Whether an entry of `getifaddrs` is counted: the link-layer entry of
    /// an interface that is up, running and not loopback.
    static func isCounted(name: String, flags: Int32, family: Int32) -> Bool {
        let isLoopback = (flags & IFF_LOOPBACK) != 0 || name.hasPrefix("lo")
        let isUp = (flags & IFF_UP) != 0
        let isRunning = (flags & IFF_RUNNING) != 0
        return family == AF_LINK && !isLoopback && isUp && isRunning
    }

    func sample() -> NetworkSpeed {
        let snapshot = readSnapshot()
        if let snapshot {
            calculator.add(snapshot)
        }

        // A failed read keeps the old baseline and shows 0.
        return NetworkSpeed(
            rxBytesPerSecond: snapshot == nil ? 0 : calculator.rxBytesPerSecond,
            txBytesPerSecond: snapshot == nil ? 0 : calculator.txBytesPerSecond,
            activeInterfaces: snapshot?.counters.keys.sorted() ?? [],
            totalRxBytes: calculator.totalRxBytes,
            totalTxBytes: calculator.totalTxBytes
        )
    }

    func resetStatistics() {
        calculator.reset(to: readSnapshot())
    }

    private func readSnapshot() -> SpeedSnapshot? {
        var counters: [String: InterfaceCounters] = [:]

        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let firstAddress = ifaddrPointer else {
            return nil
        }
        defer { freeifaddrs(ifaddrPointer) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddress
        while let interface = cursor {
            let ifa = interface.pointee
            guard let address = ifa.ifa_addr else {
                cursor = ifa.ifa_next
                continue
            }

            let interfaceName = String(cString: ifa.ifa_name)
            let counted = Self.isCounted(
                name: interfaceName,
                flags: Int32(bitPattern: ifa.ifa_flags),
                family: Int32(address.pointee.sa_family)
            )

            guard counted, let rawData = ifa.ifa_data else {
                cursor = ifa.ifa_next
                continue
            }

            let data = rawData.assumingMemoryBound(to: if_data.self).pointee
            counters[interfaceName] = InterfaceCounters(
                rxBytes: UInt64(data.ifi_ibytes),
                txBytes: UInt64(data.ifi_obytes)
            )

            cursor = ifa.ifa_next
        }

        return SpeedSnapshot(counters: counters, timestamp: monotonicSeconds())
    }
}
