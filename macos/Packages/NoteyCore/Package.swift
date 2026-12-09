// swift-tools-version:5.10
import PackageDescription

// The core imports only Foundation (and CryptoKit), so it builds and tests without Xcode.
let package = Package(
    name: "NoteyCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "NoteyCore", targets: ["NoteyCore"])],
    targets: [
        .target(name: "NoteyCore"),
        .testTarget(name: "NoteyCoreTests", dependencies: ["NoteyCore"]),
    ]
)
