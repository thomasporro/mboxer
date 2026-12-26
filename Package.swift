// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Mboxer",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Updates (S-156). Exact: build.sh ships this framework as it comes, and it replaces the app on disk.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0"),
    ],
    targets: [
        .target(name: "MboxCore"),
        // FoundationModels (S-108) exists from macOS 26: weak, so the app still launches on 14 and 15.
        .executableTarget(name: "Mboxer", dependencies: ["MboxCore", .product(name: "Sparkle", package: "Sparkle")],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-weak_framework", "-Xlinker", "FoundationModels",
                                                         "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "mboxcheck", dependencies: ["MboxCore"]),
        // `mbox`: the command line for agents (docs/STORIES.md M8).
        .target(name: "MboxCLI", dependencies: ["MboxCore"]),
        .executableTarget(name: "mbox", dependencies: ["MboxCLI", "MboxCore"]),
        // Quick Look preview of .mbox files in Finder (S-061); build.sh wraps it as an .appex.
        .executableTarget(name: "MboxQuickLook", dependencies: ["MboxCore"]),
        .target(name: "TestEnvironment", path: "Tests/TestEnvironment"),   // a home folder of their own for the tests
        .testTarget(name: "MboxCoreTests", dependencies: ["MboxCore", "TestEnvironment"]),
        .testTarget(name: "MboxCLITests", dependencies: ["MboxCLI", "MboxCore", "TestEnvironment"]),
    ],
    swiftLanguageModes: [.v5]
)
