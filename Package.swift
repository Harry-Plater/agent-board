// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AgentBoard",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic, no AppKit: tested on Linux CI.
        .target(name: "BoardCore"),
        .executableTarget(name: "AgentBoard", dependencies: ["BoardCore"]),
        // Tiny, Foundation only: Claude Code runs it on every tool call.
        .executableTarget(name: "agentboard-hook", dependencies: ["BoardCore"]),
        .testTarget(name: "BoardCoreTests", dependencies: ["BoardCore"]),
    ]
)
