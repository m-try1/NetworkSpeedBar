import CoreWLAN
import Darwin
import Foundation

struct NetworkSpeed {
    let rxBytesPerSecond: UInt64
    let txBytesPerSecond: UInt64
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
    /// a physical interface (`en*`: Wi-Fi, Ethernet, USB tethering) that is up
    /// and running. Tunnels (`utun*`, `ppp*`, …) are left out, because what
    /// goes through them also crosses a physical interface and would be
    /// counted twice; bridges are left out for the same reason.
    static func isCounted(name: String, flags: Int32, family: Int32) -> Bool {
        let isPhysical = name.hasPrefix("en")
        let isUp = (flags & IFF_UP) != 0
        let isRunning = (flags & IFF_RUNNING) != 0
        return family == AF_LINK && isPhysical && isUp && isRunning
    }

    /// The 64-bit byte counters of one interface, from the interface MIB.
    ///
    /// `getifaddrs` has 32-bit counters, and `NET_RT_IFLIST2`'s `if_data64`
    /// gives an ordinary process the same value cut to 32 bits and rounded
    /// to 1 KiB (measured on macOS 27.3). This one matched `netstat -ib`.
    static func readCounters(index: Int32) -> InterfaceCounters? {
        // The 0 is NETLINK_GENERIC.
        var mib: [Int32] = [CTL_NET, PF_LINK, 0, IFMIB_IFDATA, index, IFDATA_GENERAL]
        var data = ifmibdata()
        var size = MemoryLayout<ifmibdata>.size
        guard sysctl(&mib, u_int(mib.count), &data, &size, nil, 0) == 0 else { return nil }
        return InterfaceCounters(rxBytes: data.ifmd_data.ifi_ibytes, txBytes: data.ifmd_data.ifi_obytes)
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

            // An interface whose counters cannot be read is left out, so it
            // only sets a new baseline later. No fallback to the 32-bit
            // `ifa_data`: mixing the two would show up as a spike.
            // Read only the 2-byte index: a short address can be smaller than
            // `sockaddr_dl`.
            if counted,
               let offset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_index),
               Int(address.pointee.sa_len) >= offset + MemoryLayout<UInt16>.size {
                let index = UnsafeRawPointer(address).loadUnaligned(fromByteOffset: offset, as: UInt16.self)
                counters[interfaceName] = Self.readCounters(index: Int32(index))
            }

            cursor = ifa.ifa_next
        }

        return SpeedSnapshot(counters: counters, timestamp: monotonicSeconds())
    }
}
