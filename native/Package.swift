// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ChessAnalyser",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ChessAnalyser", targets: ["ChessAnalyser"]),
        .library(name: "CoachCore", targets: ["CoachCore"])
    ],
    targets: [
        .target(name: "ChessKit", path: "Vendor/ChessKit", exclude: ["LICENSE", "UPSTREAM.md"]),
        .target(name: "CoachCore", dependencies: ["ChessKit"]),
        .executableTarget(name: "ChessAnalyser", dependencies: ["CoachCore"]),
        .testTarget(name: "CoachCoreTests", dependencies: ["CoachCore"])
    ],
    swiftLanguageModes: [.v5]
)
