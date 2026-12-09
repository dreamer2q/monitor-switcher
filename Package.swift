// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "monitor-switcher",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "MonitorSwitcher", targets: ["MonitorSwitcher"]),
        .library(name: "MonitorSwitcherCore", targets: ["MonitorSwitcherCore"]),
    ],
    targets: [
        .target(
            name: "MonitorSwitcherCore",
            path: "Sources/MonitorSwitcherCore"
        ),
        .executableTarget(
            name: "MonitorSwitcher",
            dependencies: ["MonitorSwitcherCore"],
            path: "Sources/MonitorSwitcher"
        ),
        .testTarget(
            name: "MonitorSwitcherCoreTests",
            dependencies: ["MonitorSwitcherCore"],
            path: "Tests/MonitorSwitcherCoreTests"
        ),
    ]
)
