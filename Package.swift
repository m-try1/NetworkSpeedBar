// swift-tools-version:5.9
// Only for `swift test`: the app itself is built by build.sh or Xcode.
import PackageDescription

let package = Package(
    name: "NetworkSpeedBar",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "NetworkSpeedBarCore",
            path: "NetworkSpeedBar",
            exclude: [
                "AppDelegate.swift",
                "NetworkSpeedBarApp.swift",
                "Core/ProcessTrafficSampler.swift",
                "MenuBar",
                "Resources",
                "Settings"
            ]
        ),
        .testTarget(
            name: "NetworkSpeedBarTests",
            dependencies: ["NetworkSpeedBarCore"],
            path: "Tests"
        )
    ]
)
