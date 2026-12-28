import AppKit
import Combine
import ServiceManagement

enum RefreshIntervalOption: String, CaseIterable, Identifiable {
    case halfSecond = "0.5"
    case oneSecond = "1.0"
    case twoSeconds = "2.0"
    case fiveSeconds = "5.0"

    var id: String { rawValue }

    var timeInterval: TimeInterval {
        switch self {
        case .halfSecond:
            return 0.5
        case .oneSecond:
            return 1.0
        case .twoSeconds:
            return 2.0
        case .fiveSeconds:
            return 5.0
        }
    }

    var title: String {
        switch self {
        case .halfSecond:
            return "0.5 秒"
        case .oneSecond:
            return "1 秒"
        case .twoSeconds:
            return "2 秒"
        case .fiveSeconds:
            return "5 秒"
        }
    }
}

enum DisplayUnitPreference: String, CaseIterable, Identifiable {
    case automatic
    case kilobytes
    case megabytes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic:
            return "自动"
        case .kilobytes:
            return "固定为 KB/s"
        case .megabytes:
            return "固定为 MB/s"
        }
    }
}

enum StatusColorStyle: String, CaseIterable, Identifiable {
    case monochrome
    case coloredArrows

    var id: String { rawValue }

    var title: String {
        switch self {
        case .monochrome:
            return "单色"
        case .coloredArrows:
            return "彩色箭头"
        }
    }

    /// Colors the two arrows of the status text like the chart's lines. The
    /// numbers, and everything in monochrome, keep the menu bar's own color.
    func colorArrows(in text: NSMutableAttributedString) {
        guard self == .coloredArrows else { return }
        for (arrow, color) in [("↑", NSColor.systemOrange), ("↓", NSColor.systemBlue)] {
            let range = (text.string as NSString).range(of: arrow)
            if range.location != NSNotFound {
                text.addAttribute(.foregroundColor, value: color, range: range)
            }
        }
    }
}

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @Published var refreshInterval: RefreshIntervalOption {
        didSet {
            defaults.set(refreshInterval.rawValue, forKey: Keys.refreshInterval)
        }
    }

    @Published var displayUnit: DisplayUnitPreference {
        didSet {
            defaults.set(displayUnit.rawValue, forKey: Keys.displayUnit)
        }
    }

    @Published var statusColor: StatusColorStyle {
        didSet {
            defaults.set(statusColor.rawValue, forKey: Keys.statusColor)
        }
    }

    private let defaults: UserDefaults

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        refreshInterval = RefreshIntervalOption(
            rawValue: defaults.string(forKey: Keys.refreshInterval) ?? ""
        ) ?? .twoSeconds
        displayUnit = DisplayUnitPreference(
            rawValue: defaults.string(forKey: Keys.displayUnit) ?? ""
        ) ?? .automatic
        statusColor = StatusColorStyle(
            rawValue: defaults.string(forKey: Keys.statusColor) ?? ""
        ) ?? .monochrome
    }
}

/// Launch at login through `SMAppService`. Nothing is stored in
/// `UserDefaults`: the system's status is the only source of truth, and the
/// user can also change it in System Settings.
enum LoginItem {
    /// `.mixed` means registered but waiting for approval in System Settings.
    static var state: NSControl.StateValue {
        switch SMAppService.mainApp.status {
        case .enabled:
            return .on
        case .requiresApproval:
            return .mixed
        default:
            return .off
        }
    }

    static func toggle() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                try resolvePendingApproval(service)
            default:
                do {
                    try service.register()
                } catch {
                    // register() can throw and still leave the item waiting
                    // for approval; that is handled below, not an error.
                    guard service.status == .requiresApproval else { throw error }
                }
                if service.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
        } catch {
            NSLog("Failed to toggle launch at login: \(error)")
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert(error: error)
            alert.messageText = "无法更改开机自启动"
            alert.runModal()
        }
    }

    /// Without this the only way out of `.requiresApproval` would be to
    /// approve the item.
    private static func resolvePendingApproval(_ service: SMAppService) throws {
        let alert = NSAlert()
        alert.messageText = "开机自启动正在等待批准"
        alert.informativeText = "可以在「系统设置 → 登录项」中批准，或在这里取消开机自启动。"
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "取消开机自启动")
        alert.addButton(withTitle: "关闭")
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            SMAppService.openSystemSettingsLoginItems()
        case .alertSecondButtonReturn:
            try service.unregister()
        default:
            break
        }
    }
}

private enum Keys {
    static let refreshInterval = "settings.refreshInterval"
    static let displayUnit = "settings.displayUnit"
    static let statusColor = "settings.statusColor"
}
