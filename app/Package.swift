// swift-tools-version: 6.0
import PackageDescription
import Foundation

// The Rust static library is built by ../scripts/build-ffi.sh.
let rustLib = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("../target/release/libstringhub_ffi.a")
    .standardized.path

let package = Package(
    name: "StringHub",
    defaultLocalization: "es",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "StringHub", targets: ["StringHub"]),
    ],
    dependencies: [
        .package(path: "Packages/AudioCore"),
        .package(path: "Packages/ReaderCore"),
    ],
    targets: [
        // C module map + header for the UniFFI scaffolding in libstringhub_ffi.a
        .target(name: "StringHubFFI", path: "Sources/StringHubFFI", publicHeadersPath: "include"),
        // Generated bindings + stores (no UI).
        .target(
            name: "StringHubKit",
            dependencies: ["StringHubFFI"],
            path: "Sources/StringHubKit",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                // Link the static archive by path: with `-l` the linker prefers the .dylib next to it,
                // and the app would then depend on the build folder at run time.
                .unsafeFlags([rustLib]),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreFoundation"),
            ]
        ),
        // Polymeter's metronome model and store (vendored, see Packages/ORIGIN.md).
        .target(
            name: "MetronomeKit",
            dependencies: ["StringHubKit"],
            path: "Packages/MetronomeKit/Sources/MetronomeKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Polymeter's instrument face (vendored, see Packages/ORIGIN.md), drawn with String Hub's tokens.
        .target(
            name: "PolymeterUI",
            dependencies: ["MetronomeKit", "StringHubDesign"],
            path: "Packages/PolymeterUI/Sources/PolymeterUI",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // DESIGN.md tokens.
        .target(name: "StringHubDesign", path: "Sources/StringHubDesign"),
        .target(name: "StringHubUI", dependencies: ["StringHubKit", "StringHubDesign", "MetronomeKit", "PolymeterUI", .product(name: "AudioCore", package: "AudioCore"), .product(name: "ReaderPDF", package: "ReaderCore")], path: "Sources/StringHubUI"),
        .executableTarget(name: "StringHub", dependencies: ["StringHubKit", "StringHubUI"], path: "Sources/StringHub"),
        // Renders the screens to PNG for the design handoff: swift run sh-preview <dir>
        .executableTarget(name: "sh-preview", dependencies: ["StringHubKit", "StringHubUI", "StringHubDesign"], path: "Sources/sh-preview"),
        .testTarget(name: "StringHubDesignTests", dependencies: ["StringHubDesign"], path: "Tests/StringHubDesignTests"),
        .testTarget(name: "StringHubUITests", dependencies: ["StringHubUI"], path: "Tests/StringHubUITests"),
    ]
)
