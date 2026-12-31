import AppKit
import Testing
@testable import NetworkSpeedBarCore

// MARK: - Formatting

@Test func automaticSpeedUnits() {
    #expect(SpeedFormatter.formatSpeed(0) == "0 B/s")
    #expect(SpeedFormatter.formatSpeed(1_023) == "1023 B/s")
    #expect(SpeedFormatter.formatSpeed(1_024) == "1.0 KB/s")
    #expect(SpeedFormatter.formatSpeed(1_048_576) == "1.0 MB/s")
    #expect(SpeedFormatter.formatSpeed(1_073_741_824) == "1.0 GB/s")
}

@Test func fixedSpeedUnits() {
    #expect(SpeedFormatter.formatSpeed(512, preference: .kilobytes) == "0.5 KB/s")
    #expect(SpeedFormatter.formatSpeed(524_288, preference: .megabytes) == "0.5 MB/s")
    #expect(SpeedFormatter.formatSpeed(0, preference: .megabytes) == "0.0 MB/s")
}

@Test func byteTotals() {
    #expect(SpeedFormatter.formatBytes(1_023) == "1023 B")
    #expect(SpeedFormatter.formatBytes(1_536) == "1.5 KB")
    #expect(SpeedFormatter.formatBytes(1_048_576) == "1.00 MB")
    #expect(SpeedFormatter.formatBytes(1_073_741_824) == "1.00 GB")
}

// MARK: - Interface filter

@Test func interfaceFilter() {
    let live = IFF_UP | IFF_RUNNING
    #expect(NetworkMonitor.isCounted(name: "en0", flags: live, family: AF_LINK))
    #expect(NetworkMonitor.isCounted(name: "en15", flags: live, family: AF_LINK))
    for name in ["utun3", "ppp0", "ipsec0", "bridge0", "awdl0", "lo0"] {
        #expect(!NetworkMonitor.isCounted(name: name, flags: live, family: AF_LINK))
    }
    #expect(!NetworkMonitor.isCounted(name: "en0", flags: live, family: AF_INET))
    #expect(!NetworkMonitor.isCounted(name: "en0", flags: IFF_UP, family: AF_LINK))
    #expect(!NetworkMonitor.isCounted(name: "en0", flags: IFF_RUNNING, family: AF_LINK))
}

// MARK: - Speed calculation

private func snapshot(_ time: Double, _ counters: [String: (UInt64, UInt64)]) -> SpeedSnapshot {
    SpeedSnapshot(
        counters: counters.mapValues { InterfaceCounters(rxBytes: $0.0, txBytes: $0.1) },
        timestamp: time
    )
}

private func calculator(_ snapshots: SpeedSnapshot...) -> SpeedCalculator {
    var result = SpeedCalculator()
    snapshots.forEach { result.add($0) }
    return result
}

@Test func speedIsDeltaOverInterval() {
    let c = calculator(snapshot(10, ["en0": (1_000, 500)]), snapshot(12, ["en0": (5_000, 1_500)]))
    #expect(c.rxBytesPerSecond == 2_000)
    #expect(c.txBytesPerSecond == 500)
    #expect(c.totalRxBytes == 4_000)
    #expect(c.totalTxBytes == 1_000)
}

@Test func firstSampleIsOnlyABaseline() {
    let c = calculator(snapshot(10, ["en0": (3_000_000_000, 1)]))
    #expect(c.rxBytesPerSecond == 0)
    #expect(c.totalRxBytes == 0)
}

@Test func newInterfaceDoesNotSpike() {
    var c = calculator(
        snapshot(0, ["en0": (100, 0)]),
        snapshot(2, ["en0": (300, 0), "utun0": (3_000_000_000, 2_000_000_000)])
    )
    #expect(c.rxBytesPerSecond == 100)
    #expect(c.txBytesPerSecond == 0)
    c.add(snapshot(4, ["en0": (300, 0), "utun0": (3_000_000_200, 2_000_000_000)]))
    #expect(c.rxBytesPerSecond == 100)
}

@Test func interfaceThatComesBackSetsANewBaseline() {
    let c = calculator(
        snapshot(0, ["en0": (100, 100), "en1": (5_000, 5_000)]),
        snapshot(2, ["en1": (5_200, 5_000)]),
        snapshot(4, ["en0": (900_000_000, 900_000_000), "en1": (5_400, 5_000)])
    )
    #expect(c.rxBytesPerSecond == 100)
    #expect(c.txBytesPerSecond == 0)
    #expect(c.totalRxBytes == 400)
}

/// A reset or recreated interface has smaller counters.
@Test(arguments: [UInt64(0), 100, 2_000_000_000])
func smallerCounterCountsAsZero(after: UInt64) {
    var c = calculator(
        snapshot(0, ["en0": (4_294_967_000, 4_294_967_000), "en1": (0, 0)]),
        snapshot(2, ["en0": (after, after), "en1": (2_000, 4_000)])
    )
    // The other interface is still counted.
    #expect(c.rxBytesPerSecond == 1_000)
    #expect(c.txBytesPerSecond == 2_000)
    c.add(snapshot(4, ["en0": (after + 600, after), "en1": (2_000, 4_000)]))
    #expect(c.rxBytesPerSecond == 300)
    #expect(c.totalRxBytes == 2_600)
}

@Test func longSleepGivesAnAverageNotASpike() {
    let c = calculator(snapshot(0, ["en0": (0, 0)]), snapshot(3_600, ["en0": (3_600_000, 0)]))
    #expect(c.rxBytesPerSecond == 1_000)
    #expect(c.totalRxBytes == 3_600_000)
}

@Test func tooCloseSamplesKeepTheLastSpeedAndBaseline() {
    var c = calculator(snapshot(0, ["en0": (0, 0)]), snapshot(2, ["en0": (2_000, 0)]))
    c.add(snapshot(2.000_01, ["en0": (3_500, 0)]))
    #expect(c.rxBytesPerSecond == 1_000)
    #expect(c.totalRxBytes == 2_000)
    c.add(snapshot(4, ["en0": (6_000, 0)]))
    #expect(c.rxBytesPerSecond == 2_000)
    #expect(c.totalRxBytes == 6_000)
}

@Test func clockGoingBackwardsIsIgnored() {
    let c = calculator(snapshot(100, ["en0": (0, 0)]), snapshot(50, ["en0": (1_000_000, 0)]))
    #expect(c.rxBytesPerSecond == 0)
}

@Test func resetClearsAndRebases() {
    var c = calculator(snapshot(0, ["en0": (0, 0)]), snapshot(2, ["en0": (2_000, 2_000)]))
    c.reset(to: snapshot(3, ["en0": (9_000, 9_000)]))
    c.add(snapshot(3.000_01, ["en0": (10_500, 9_000)]))
    #expect(c.rxBytesPerSecond == 0)
    #expect(c.totalRxBytes == 0)
    c.add(snapshot(5, ["en0": (11_000, 9_000)]))
    #expect(c.rxBytesPerSecond == 1_000)
    // Reset after a failed read: the next sample is the baseline.
    c.reset(to: nil)
    c.add(snapshot(7, ["en0": (50_000, 9_000)]))
    #expect(c.rxBytesPerSecond == 0)
    #expect(c.totalRxBytes == 0)
}

// MARK: - Per-process rates

private func row(_ pid: Int32, _ bytesIn: UInt64, _ bytesOut: UInt64) -> NettopParser.Row {
    NettopParser.Row(secondsOfDay: nil, pid: pid, name: "p\(pid)", bytesIn: bytesIn, bytesOut: bytesOut)
}

@Test func processCounterThatDropsIsNotNegative() {
    let rates = NettopParser.rates(from: [row(1, 9_000, 9_000)], to: [row(1, 100, 9_500)], fallbackInterval: 1)
    #expect(rates.map(\.rxBytesPerSecond) == [0])
    #expect(rates.map(\.txBytesPerSecond) == [500])
}

@Test func processRateUsesTheGivenGap() {
    let rates = NettopParser.rates(from: [row(1, 0, 0)], to: [row(1, 600_000, 0)], fallbackInterval: 600)
    #expect(rates.map(\.rxBytesPerSecond) == [1_000])
}

// MARK: - Chart history

/// Feeds 1 000 B/s every 5 s from `start` through `end`.
private func feed(_ history: SpeedHistory, from start: Int, through end: Int) {
    for time in stride(from: start, through: end, by: 5) {
        history.add(rxBytes: 5_000, txBytes: 0, at: Double(time))
    }
}

@Test func regularSamplesAreNotAGap() {
    let history = SpeedHistory()
    feed(history, from: 0, through: 60)
    #expect(history.points().rx == [Float](repeating: 1_000, count: 6))
}

@Test func shortPauseKeepsTheTimeAxis() {
    let history = SpeedHistory()
    feed(history, from: 0, through: 5)
    history.add(rxBytes: 25_000, txBytes: 0, at: 30) // 25 s later, not a sleep
    #expect(history.points().rx == [1_000, 1_000, 1_000])
}

@Test func sleepKeepsTheSpeedBeforeItAndFillsZeros() {
    let history = SpeedHistory()
    feed(history, from: 0, through: 15) // one point, then 5 s in the open bucket
    history.add(rxBytes: 9_000_000, txBytes: 0, at: 615) // wake
    #expect(history.points().rx == [1_000, 1_000] + [Float](repeating: 0, count: 59))
    feed(history, from: 620, through: 625)
    #expect(history.points().rx.last == 1_000)
}

@Test func sleepRightAfterAPointAddsOnlyZeros() {
    let history = SpeedHistory()
    feed(history, from: 0, through: 10)
    history.add(rxBytes: 1, txBytes: 1, at: 110)
    #expect(history.points().rx == [1_000] + [Float](repeating: 0, count: 10))
}

@Test func sleepLongerThanTheChartLeavesOnlyZeros() {
    let history = SpeedHistory()
    feed(history, from: 0, through: 15)
    history.add(rxBytes: 1, txBytes: 1, at: 10_000)
    #expect(history.points().rx == [Float](repeating: 0, count: SpeedHistory.capacity))
}

// MARK: - 64-bit counters

@Test func countersPastFourGiBAreNotAWrap() {
    let c = calculator(
        snapshot(0, ["en0": (4_294_967_000, 0)]),
        snapshot(2, ["en0": (4_294_969_000, 0)])
    )
    #expect(c.rxBytesPerSecond == 1_000)
    #expect(c.totalRxBytes == 2_000)
}

@Test func interfaceCountersCanBeRead() {
    #expect(NetworkMonitor.readCounters(index: Int32(if_nametoindex("lo0"))) != nil)
    #expect(NetworkMonitor.readCounters(index: 100_000) == nil)
}

// MARK: - Status item colors

private func colors(_ style: StatusColorStyle) -> [Int: NSColor] {
    let text = NSMutableAttributedString(string: "↑ 1 B/s\n↓ 2 B/s")
    style.colorArrows(in: text)
    var result: [Int: NSColor] = [:]
    for index in 0..<text.length {
        let value = text.attribute(.foregroundColor, at: index, effectiveRange: nil)
        result[index] = value as? NSColor
    }
    return result
}

@Test func monochromeSetsNoColor() {
    #expect(colors(.monochrome).isEmpty)
}

@Test func coloredStyleColorsOnlyTheArrows() {
    #expect(colors(.coloredArrows) == [0: .systemOrange, 8: .systemBlue])
}
