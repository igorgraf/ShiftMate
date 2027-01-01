// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShiftMate",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "SwitcherCore", targets: ["SwitcherCore"]),
        .executable(name: "ShiftMate", targets: ["ShiftMate"]),
        .executable(name: "AXFixture", targets: ["AXFixture"])
    ],
    targets: [
        .target(name: "SwitcherCore"),
        .target(name: "SwitcherMac", dependencies: ["SwitcherCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "ShiftMate", dependencies: ["SwitcherMac", "SwitcherCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "AXFixture", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "SwitcherCoreTests", dependencies: ["SwitcherCore"]),
        .testTarget(name: "SwitcherMacTests", dependencies: ["SwitcherMac", "SwitcherCore"], swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
