import AppKit
import Combine

final class StatusBarController: NSObject {
    private let statusItem: NSStatusItem
    private let settings = AppSettings.shared
    private let networkMonitor = NetworkMonitor()
    private var lastStatusText = ""
    private var preferencesWindowController: PreferencesWindowController?
    private var timer: Timer?
    private var cancellables = Set<AnyCancellable>()
    private var totalRxBytes: UInt64 = 0
    private var totalTxBytes: UInt64 = 0

    // Last hour of total speed: fed from the samples above, drawn only
    // while the menu is open.
    private let speedHistory = SpeedHistory()
    private var historyFedRxBytes: UInt64 = 0
    private var historyFedTxBytes: UInt64 = 0
    private lazy var chartView = SpeedChartView()
    private lazy var chartItem: NSMenuItem = {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.view = self.chartView
        return item
    }()

    // Per-process speed: sampled only while the menu is open.
    private static let maxProcessRows = 8
    private let processSampler = ProcessTrafficSampler()
    /// Average of the last 3 one-second samples, so rows don't jump.
    private var processAverager = ProcessTrafficAverager(windowSize: 3)
    private var isMenuOpen = false
    private var processNameCache: [Int32: String] = [:]
    private let uploadTotalItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let downloadTotalItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let processHeaderItem = NSMenuItem(title: "进程网速", action: nil, keyEquivalent: "")
    private let processStatusItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private lazy var processRowItems: [NSMenuItem] = (0..<StatusBarController.maxProcessRows).map { _ in
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.isHidden = true
        return item
    }

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        processSampler.onUpdate = { [weak self] traffic in
            self?.showProcessTraffic(traffic)
        }
        configureStatusItem()
        bindSettings()
        updateSpeed()
        startMonitoring()
    }

    deinit {
        timer?.invalidate()
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.image = nil
        button.lineBreakMode = .byClipping
        updateStatusLabels(uploadText: "0 B/s", downloadText: "0 B/s", colorStyle: settings.statusColor)

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu
    }

    private func startMonitoring(interval newInterval: TimeInterval? = nil) {
        timer?.invalidate()
        let interval = newInterval ?? settings.refreshInterval.timeInterval
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.updateSpeed()
        }
        // Let macOS batch the wake-ups; the speed divides by the real elapsed
        // time, so a late tick still shows the right per-second value.
        timer?.tolerance = interval * 0.1
        if let timer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func bindSettings() {
        // @Published sends before the property changes: use the sent value.
        settings.$refreshInterval
            .dropFirst()
            .sink { [weak self] option in
                self?.startMonitoring(interval: option.timeInterval)
                self?.updateSpeed()
            }
            .store(in: &cancellables)

        settings.$displayUnit
            .dropFirst()
            .sink { [weak self] unit in
                self?.updateSpeed(unit: unit)
            }
            .store(in: &cancellables)

        settings.$statusColor
            .dropFirst()
            .sink { [weak self] style in
                self?.updateSpeed(colorStyle: style)
            }
            .store(in: &cancellables)

    }

    private func updateSpeed(
        unit newUnit: DisplayUnitPreference? = nil,
        colorStyle: StatusColorStyle? = nil
    ) {
        let unit = newUnit ?? settings.displayUnit
        let speed = networkMonitor.sample()
        totalRxBytes = speed.totalRxBytes
        totalTxBytes = speed.totalTxBytes

        let uploadText = SpeedFormatter.formatSpeed(speed.txBytesPerSecond, preference: unit)
        let downloadText = SpeedFormatter.formatSpeed(speed.rxBytesPerSecond, preference: unit)
        updateStatusLabels(
            uploadText: uploadText,
            downloadText: downloadText,
            colorStyle: colorStyle ?? settings.statusColor
        )
        feedHistory(rxTotal: speed.totalRxBytes, txTotal: speed.totalTxBytes)
        if isMenuOpen {
            updateTotalItems()
        }
    }

    private func feedHistory(rxTotal: UInt64, txTotal: UInt64) {
        // The session totals drop to 0 on "重置统计"; count from 0 then.
        let rxDelta = rxTotal >= historyFedRxBytes ? rxTotal - historyFedRxBytes : rxTotal
        let txDelta = txTotal >= historyFedTxBytes ? txTotal - historyFedTxBytes : txTotal
        historyFedRxBytes = rxTotal
        historyFedTxBytes = txTotal

        let newPoint = speedHistory.add(rxBytes: rxDelta, txBytes: txDelta)
        if newPoint, isMenuOpen {
            refreshChart()
        }
    }

    private func refreshChart() {
        let points = speedHistory.points()
        chartView.update(rx: points.rx, tx: points.tx)
    }

    private func updateStatusLabels(uploadText: String, downloadText: String, colorStyle: StatusColorStyle) {
        // Only touch the status item when the text or its colors actually
        // change: every button update makes AppKit re-render the status bar
        // snapshot.
        let text = "↑ \(uploadText)\n↓ \(downloadText)"
        let key = "\(colorStyle.rawValue) \(text)"
        guard key != lastStatusText, let button = statusItem.button else { return }
        lastStatusText = key

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .left
        paragraph.lineSpacing = 0
        paragraph.maximumLineHeight = 9
        paragraph.minimumLineHeight = 9
        let title = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 8, weight: .regular),
            .paragraphStyle: paragraph,
            // Centers the two lines in the button: measured on macOS 27.3,
            // where -1 drew them 2.5 pt too high.
            .baselineOffset: -3.5
        ])
        colorStyle.colorArrows(in: title)
        button.attributedTitle = title
    }

    /// Fills the menu that is about to open in place. (Replacing
    /// `statusItem.menu` here would show the old menu and drop the delegate.)
    private func rebuildMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        uploadTotalItem.isEnabled = false
        downloadTotalItem.isEnabled = false
        updateTotalItems()
        menu.addItem(uploadTotalItem)
        menu.addItem(downloadTotalItem)

        menu.addItem(.separator())

        refreshChart()
        menu.addItem(chartItem)

        menu.addItem(.separator())

        processHeaderItem.isEnabled = false
        menu.addItem(processHeaderItem)
        processStatusItem.isEnabled = false
        processStatusItem.title = "统计中…"
        processStatusItem.isHidden = false
        menu.addItem(processStatusItem)
        for item in processRowItems {
            item.isHidden = true
            menu.addItem(item)
        }

        // No ⌘ shortcuts in this menu: NSMenu reserves a shortcut column
        // (about 45 pt) on every row once any item has one, which left a wide
        // blank after the speed columns and beside the chart.
        menu.addItem(.separator())

        let refreshIntervalItem = NSMenuItem(title: "刷新间隔: \(settings.refreshInterval.title)", action: nil, keyEquivalent: "")
        refreshIntervalItem.isEnabled = false
        menu.addItem(refreshIntervalItem)

        let displayUnitItem = NSMenuItem(title: "显示单位: \(settings.displayUnit.title)", action: nil, keyEquivalent: "")
        displayUnitItem.isEnabled = false
        menu.addItem(displayUnitItem)

        menu.addItem(.separator())

        let resetStatsItem = NSMenuItem(title: "重置统计", action: #selector(resetStatisticsFromMenu), keyEquivalent: "")
        resetStatsItem.target = self
        menu.addItem(resetStatsItem)

        let prefsItem = NSMenuItem(title: "偏好设置...", action: #selector(showPreferences), keyEquivalent: "")
        prefsItem.target = self
        menu.addItem(prefsItem)

        let launchAtLoginItem = NSMenuItem(title: "开机自启动", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchAtLoginItem.target = self
        launchAtLoginItem.state = LoginItem.state
        menu.addItem(launchAtLoginItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func updateTotalItems() {
        uploadTotalItem.title = "本次上传: \(SpeedFormatter.formatBytes(totalTxBytes))"
        downloadTotalItem.title = "本次下载: \(SpeedFormatter.formatBytes(totalRxBytes))"
    }

    private func showProcessTraffic(_ traffic: [ProcessTraffic]?) {
        guard isMenuOpen else { return }

        guard let sample = traffic else {
            processAverager.reset()
            processStatusItem.title = "无法读取进程网速"
            processStatusItem.isHidden = false
            processRowItems.forEach { $0.isHidden = true }
            return
        }

        let averaged = processAverager.add(sample)
        let rows = averaged.prefix(StatusBarController.maxProcessRows)
        processStatusItem.title = "暂无进程在用网"
        processStatusItem.isHidden = !rows.isEmpty

        for (index, item) in processRowItems.enumerated() {
            guard index < rows.count else {
                item.isHidden = true
                continue
            }
            let entry = rows[rows.startIndex + index]
            item.attributedTitle = processRowTitle(
                name: displayName(for: entry),
                download: SpeedFormatter.formatSpeed(entry.rxBytesPerSecond),
                upload: SpeedFormatter.formatSpeed(entry.txBytesPerSecond)
            )
            item.isHidden = false
        }
    }

    /// nettop shortens names (for example "Google Chrome H"), so prefer the
    /// app's own name when the pid belongs to a running app.
    private func displayName(for entry: ProcessTraffic) -> String {
        if let cached = processNameCache[entry.pid] {
            return cached
        }
        var name = entry.name
        if let app = NSRunningApplication(processIdentifier: entry.pid),
           let localizedName = app.localizedName, !localizedName.isEmpty {
            name = localizedName
        }
        name = truncated(name, toWidth: Self.processNameWidth)
        processNameCache[entry.pid] = name
        return name
    }

    /// Keeps long (or CJK) names left of the speed columns.
    private func truncated(_ name: String, toWidth maxWidth: CGFloat) -> String {
        let attributes: [NSAttributedString.Key: Any] = [.font: Self.processRowFont]
        guard (name as NSString).size(withAttributes: attributes).width > maxWidth else { return name }
        var shortened = name
        while !shortened.isEmpty,
              ((shortened + "…") as NSString).size(withAttributes: attributes).width > maxWidth {
            shortened.removeLast()
        }
        return shortened + "…"
    }

    private static let processRowFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    /// Speeds use the smaller size so the name gets the room.
    private static let processSpeedFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)

    // Row layout (pt), total width 264 like the chart:
    // name 0...110 | 4 gap | download right-aligned at 188 | 4 gap | upload right-aligned at 264.
    // Each speed column fits "↓ 99.99 MB/s" (about 73 pt at the small size).
    private static let processNameWidth: CGFloat = 110
    private static let downloadColumnRight: CGFloat = 188
    private static let uploadColumnRight: CGFloat = 264

    private func processRowTitle(name: String, download: String, upload: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = [
            NSTextTab(textAlignment: .right, location: Self.downloadColumnRight),
            NSTextTab(textAlignment: .right, location: Self.uploadColumnRight)
        ]
        let title = NSMutableAttributedString(string: name, attributes: [
            .font: Self.processRowFont,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ])
        title.append(NSAttributedString(string: "\t↓ \(download)\t↑ \(upload)", attributes: [
            .font: Self.processSpeedFont,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ]))
        return title
    }

    @objc
    private func showPreferences() {
        if preferencesWindowController == nil {
            preferencesWindowController = PreferencesWindowController(settings: settings)
        }

        preferencesWindowController?.showWindow(nil)
        preferencesWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc
    private func resetStatisticsFromMenu() {
        resetStatistics()
    }

    @objc
    private func toggleLaunchAtLogin() {
        LoginItem.toggle()
        preferencesWindowController?.refreshLoginItem()
    }

    /// Stops the per-process sampler (and its nettop) before the app exits.
    func stopSampling() {
        processSampler.stopNow()
    }

    @objc
    private func quit() {
        NSApplication.shared.terminate(nil)
    }

    private func resetStatistics() {
        networkMonitor.resetStatistics()
        totalRxBytes = 0
        totalTxBytes = 0
        updateSpeed()
    }
}

extension StatusBarController: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
        processAverager.reset()
        rebuildMenu(menu)
        processSampler.start()
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
        processSampler.stop()
        processNameCache.removeAll()
    }
}
