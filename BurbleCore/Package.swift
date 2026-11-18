// swift-tools-version: 5.9
import PackageDescription

// Platform-independent logic for Burble: vocabulary processing, the hotkey
// gesture state machine, status rules, meeting policy and Claude request
// building. Foundation only, so it is fully unit-testable with `swift test`.
let package = Package(
    name: "BurbleCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BurbleCore", targets: ["BurbleCore"]),
    ],
    targets: [
        .target(name: "BurbleCore"),
        .testTarget(name: "BurbleCoreTests", dependencies: ["BurbleCore"]),
    ]
)
