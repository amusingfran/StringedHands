// swift-tools-version:5.9
// Copied from ~/Documents/Reader (ReaderKit + ReaderPDF). See ORIGIN.md.
import PackageDescription

let package = Package(
    name: "ReaderCore",
    defaultLocalization: "en",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "ReaderKit", targets: ["ReaderKit"]),
        .library(name: "ReaderPDF", targets: ["ReaderPDF"]),
    ],
    targets: [
        .target(name: "ReaderKit", exclude: ["Resources"], resources: [.process("Tables")]),
        .target(name: "ReaderPDF", dependencies: ["ReaderKit"]),
        .testTarget(name: "ReaderKitTests", dependencies: ["ReaderKit"]),
        .testTarget(name: "ReaderPDFTests", dependencies: ["ReaderPDF"]),
    ]
)
