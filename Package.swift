// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AlbaStudio",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "AlbaCore", targets: ["AlbaCore"])],
    targets: [
        .target(name: "AlbaCore", swiftSettings: [.unsafeFlags(["-O"])]),
        .executableTarget(name: "AlbaStudio", dependencies: ["AlbaCore"]),
        .testTarget(name: "AlbaCoreTests", dependencies: ["AlbaCore"])
    ],
    swiftLanguageVersions: [.v5]
)
