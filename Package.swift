// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AgentBoard",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic, no AppKit: tested on Linux CI.
        .target(name: "BoardCore"),
        .executableTarget(name: "AgentBoard", dependencies: ["BoardCore"]),
        .testTarget(name: "BoardCoreTests", dependencies: ["BoardCore"]),
    ]
)
