import AppKit
import Combine

/// The preferences window, in plain AppKit: pop-up menus bound to
/// `AppSettings` (changes are saved by AppSettings at once, as before) and
/// the launch-at-login checkbox, which reflects the system's status.
final class PreferencesWindowController: NSWindowController {
    private let settings: AppSettings
    private let refreshPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let unitPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let colorPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let loginCheckbox = NSButton(checkboxWithTitle: "开机自启动", target: nil, action: nil)
    private var cancellables = Set<AnyCancellable>()

    init(settings: AppSettings) {
        self.settings = settings

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 150),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "偏好设置"
        window.isReleasedWhenClosed = false

        super.init(window: window)

        buildContent(in: window)
        window.center()
        window.delegate = self
        bindSettings()
        refreshLoginItem()
    }

    /// Also called when the window becomes key: the user may have changed the
    /// login item in System Settings.
    func refreshLoginItem() {
        loginCheckbox.state = LoginItem.state
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildContent(in window: NSWindow) {
        refreshPopUp.addItems(withTitles: RefreshIntervalOption.allCases.map(\.title))
        refreshPopUp.target = self
        refreshPopUp.action = #selector(refreshIntervalChanged(_:))

        unitPopUp.addItems(withTitles: DisplayUnitPreference.allCases.map(\.title))
        unitPopUp.target = self
        unitPopUp.action = #selector(displayUnitChanged(_:))

        colorPopUp.addItems(withTitles: StatusColorStyle.allCases.map(\.title))
        colorPopUp.target = self
        colorPopUp.action = #selector(statusColorChanged(_:))

        let grid = NSGridView(views: [
            [label("刷新间隔"), refreshPopUp],
            [label("显示单位"), unitPopUp],
            [label("菜单栏颜色"), colorPopUp]
        ])
        grid.rowSpacing = 12
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .leading
        grid.rowAlignment = .firstBaseline

        // Mixed is display-only (waiting for approval); a click never sets it.
        loginCheckbox.allowsMixedState = true
        loginCheckbox.target = self
        loginCheckbox.action = #selector(launchAtLoginChanged(_:))

        let note = NSTextField(wrappingLabelWithString: "当前版本默认统计全部活动网络接口。")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [grid, loginCheckbox, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            content.widthAnchor.constraint(equalToConstant: 320)
        ])
        window.contentView = content
    }

    private func label(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.alignment = .left
        return field
    }

    /// Keeps the pop-ups showing the current values, also when a setting
    /// changes elsewhere.
    private func bindSettings() {
        settings.$refreshInterval
            .sink { [weak self] option in
                if let index = RefreshIntervalOption.allCases.firstIndex(of: option) {
                    self?.refreshPopUp.selectItem(at: index)
                }
            }
            .store(in: &cancellables)

        settings.$displayUnit
            .sink { [weak self] option in
                if let index = DisplayUnitPreference.allCases.firstIndex(of: option) {
                    self?.unitPopUp.selectItem(at: index)
                }
            }
            .store(in: &cancellables)

        settings.$statusColor
            .sink { [weak self] option in
                if let index = StatusColorStyle.allCases.firstIndex(of: option) {
                    self?.colorPopUp.selectItem(at: index)
                }
            }
            .store(in: &cancellables)
    }

    @objc
    private func refreshIntervalChanged(_ sender: NSPopUpButton) {
        let options = RefreshIntervalOption.allCases
        let index = sender.indexOfSelectedItem
        guard options.indices.contains(index), options[index] != settings.refreshInterval else { return }
        settings.refreshInterval = options[index]
    }

    @objc
    private func statusColorChanged(_ sender: NSPopUpButton) {
        let options = StatusColorStyle.allCases
        let index = sender.indexOfSelectedItem
        guard options.indices.contains(index), options[index] != settings.statusColor else { return }
        settings.statusColor = options[index]
    }

    @objc
    private func launchAtLoginChanged(_ sender: NSButton) {
        refreshLoginItem() // undo AppKit's own flip while an alert is up
        LoginItem.toggle()
        refreshLoginItem()
    }

    @objc
    private func displayUnitChanged(_ sender: NSPopUpButton) {
        let options = DisplayUnitPreference.allCases
        let index = sender.indexOfSelectedItem
        guard options.indices.contains(index), options[index] != settings.displayUnit else { return }
        settings.displayUnit = options[index]
    }
}

extension PreferencesWindowController: NSWindowDelegate {
    func windowDidBecomeKey(_ notification: Notification) {
        refreshLoginItem()
    }
}
