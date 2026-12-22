// swift-tools-version: 6.0
// TokenMonitorCore: pure logic (no AppKit, network or Keychain).
// TokenMonitorServices: Foundation-only services behind protocols (process, HTTP, files).
// TokenMonitorFixtures: small JSON fixtures shared by tests and the app's --fixture demo mode.
import PackageDescription

let package = Package(
    name: "TokenMonitorCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TokenMonitorCore", targets: ["TokenMonitorCore"]),
        .library(name: "TokenMonitorServices", targets: ["TokenMonitorServices"]),
        .library(name: "TokenMonitorFixtures", targets: ["TokenMonitorFixtures"]),
    ],
    targets: [
        .target(name: "TokenMonitorCore"),
        .target(name: "TokenMonitorFixtures", resources: [.copy("usage")]),
        .target(name: "TokenMonitorServices", dependencies: ["TokenMonitorCore", "TokenMonitorFixtures"]),
        .testTarget(name: "TokenMonitorCoreTests", dependencies: ["TokenMonitorCore", "TokenMonitorFixtures"]),
        .testTarget(
            name: "TokenMonitorServicesTests",
            dependencies: ["TokenMonitorServices", "TokenMonitorCore", "TokenMonitorFixtures"]
        ),
    ]
)
