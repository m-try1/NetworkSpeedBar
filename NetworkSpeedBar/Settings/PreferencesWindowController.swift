import AppKit
import Combine

/// The preferences window, in plain AppKit: two pop-up menus bound to
/// `AppSettings` (changes are saved by AppSettings at once, as before).
final class PreferencesWindowController: NSWindowController {
    private let settings: AppSettings
    private let refreshPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let unitPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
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
        bindSettings()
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

        let grid = NSGridView(views: [
            [label("刷新间隔"), refreshPopUp],
            [label("显示单位"), unitPopUp]
        ])
        grid.rowSpacing = 12
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .leading
        grid.rowAlignment = .firstBaseline

        let note = NSTextField(wrappingLabelWithString: "当前版本默认统计全部活动网络接口。")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [grid, note])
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
    }

    @objc
    private func refreshIntervalChanged(_ sender: NSPopUpButton) {
        let options = RefreshIntervalOption.allCases
        let index = sender.indexOfSelectedItem
        guard options.indices.contains(index), options[index] != settings.refreshInterval else { return }
        settings.refreshInterval = options[index]
    }

    @objc
    private func displayUnitChanged(_ sender: NSPopUpButton) {
        let options = DisplayUnitPreference.allCases
        let index = sender.indexOfSelectedItem
        guard options.indices.contains(index), options[index] != settings.displayUnit else { return }
        settings.displayUnit = options[index]
    }
}
