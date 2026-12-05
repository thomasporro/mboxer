// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MboxViewer",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MboxCore"),
        .executableTarget(name: "MboxViewer", dependencies: ["MboxCore"]),
        .executableTarget(name: "mboxcheck", dependencies: ["MboxCore"]),
        .testTarget(name: "MboxCoreTests", dependencies: ["MboxCore"]),
    ],
    swiftLanguageModes: [.v5]
)
