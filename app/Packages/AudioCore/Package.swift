// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AudioCore",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [.library(name: "AudioCore", targets: ["AudioCore"])],
    targets: [
        .target(name: "AudioCore"),
        .testTarget(name: "AudioCoreTests", dependencies: ["AudioCore"], exclude: ["Fixtures"]),
    ],
    swiftLanguageModes: [.v6]
)
