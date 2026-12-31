// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Smoosh",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "SmooshCore"),
        .executableTarget(name: "Smoosh", dependencies: ["SmooshCore"]),
        .testTarget(name: "SmooshCoreTests", dependencies: ["SmooshCore"]),
    ],
    swiftLanguageModes: [.v5]
)
