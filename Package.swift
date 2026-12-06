// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MboxViewer",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MboxCore"),
        .executableTarget(name: "MboxViewer", dependencies: ["MboxCore"]),
        .executableTarget(name: "mboxcheck", dependencies: ["MboxCore"]),
        // `mbox`: the command line for agents (docs/STORIES.md M8).
        .target(name: "MboxCLI", dependencies: ["MboxCore"]),
        .executableTarget(name: "mbox", dependencies: ["MboxCLI"]),
        .testTarget(name: "MboxCoreTests", dependencies: ["MboxCore"]),
        .testTarget(name: "MboxCLITests", dependencies: ["MboxCLI", "MboxCore"]),
    ],
    swiftLanguageModes: [.v5]
)
