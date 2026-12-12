import AppKit

/// Plain AppKit entry point. The SwiftUI `App` entry it replaces cost about
/// 5 MB of memory on its own (measured on the Mac, 2026-12-12).
///
/// This is an `@main` type rather than a `main.swift` file, so build.sh can
/// keep compiling with `-parse-as-library`.
@main
enum NetworkSpeedBarMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // Menu bar only, no Dock icon (Info.plist also sets LSUIElement).
        app.setActivationPolicy(.accessory)
        // NSApplication holds its delegate weakly.
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
