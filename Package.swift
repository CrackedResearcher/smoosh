// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "JellyTile",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "JellyCore"),
        .executableTarget(name: "JellyTile", dependencies: ["JellyCore"]),
        .testTarget(name: "JellyCoreTests", dependencies: ["JellyCore"]),
    ],
    swiftLanguageModes: [.v5]
)
