// swift-tools-version:6.0
import PackageDescription

// Note: Command Line Tools ship neither a working XCTest nor swift-testing macros,
// so unit tests live in small executable runners: `scripts/test.sh`.
let package = Package(
    name: "Elements",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "G102Kit"),
        .target(name: "KeyRemapKit"),
        .target(name: "SystemStatsKit"),
        .target(name: "CleanerKit"),
        .target(name: "CursorKit"),
        .executableTarget(name: "g102ctl", dependencies: ["G102Kit"]),
        .executableTarget(name: "Elements", dependencies: ["G102Kit", "KeyRemapKit", "SystemStatsKit", "CleanerKit", "CursorKit"]),
        .executableTarget(name: "G102KitTests", dependencies: ["G102Kit"], path: "Tests/G102KitTests"),
        .executableTarget(name: "SystemStatsKitTests", dependencies: ["SystemStatsKit"], path: "Tests/SystemStatsKitTests"),
        .executableTarget(name: "CleanerKitTests", dependencies: ["CleanerKit"], path: "Tests/CleanerKitTests"),
        .executableTarget(name: "KeyRemapKitTests", dependencies: ["KeyRemapKit"], path: "Tests/KeyRemapKitTests"),
        .executableTarget(name: "CursorKitTests", dependencies: ["CursorKit"], path: "Tests/CursorKitTests"),
    ],
    swiftLanguageModes: [.v5]
)
