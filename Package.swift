// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "IntervalRoom",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "IntervalRoomCore", targets: ["IntervalRoomCore"]),
        .library(name: "IntervalRoomUI", targets: ["IntervalRoomUI"]),
        .executable(name: "IntervalRoom", targets: ["IntervalRoom"])
    ],
    targets: [
        .target(
            name: "IntervalRoomCore",
            path: ".",
            exclude: [".github", "LICENSE", "README.md", "CONTRIBUTING.md", "IMPLEMENTATION_SPEC.md",
                      "docs", "preview", "tools", "macOS", "IntervalRoom.xcodeproj", "Tests",
                      "Sources/IntervalRoom", "Sources/IntervalRoomUI"],
            sources: ["Sources/IntervalRoomCore"],
            resources: [.copy("workouts/catalog.json")]
        ),
        .target(name: "IntervalRoomUI", dependencies: ["IntervalRoomCore"], resources: [.process("Resources")]),
        .executableTarget(name: "IntervalRoom", dependencies: ["IntervalRoomUI"]),
        .testTarget(name: "IntervalRoomCoreTests", dependencies: ["IntervalRoomCore"]),
        .testTarget(name: "IntervalRoomSceneryTests", dependencies: ["IntervalRoomUI"])
    ],
    swiftLanguageModes: [.v5]
)
