// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AlbaStudio",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "AlbaCore", swiftSettings: [.unsafeFlags(["-O"])]),
        .executableTarget(name: "AlbaStudio", dependencies: ["AlbaCore"]),
        .testTarget(name: "AlbaCoreTests", dependencies: ["AlbaCore"])
    ],
    swiftLanguageVersions: [.v5]
)
