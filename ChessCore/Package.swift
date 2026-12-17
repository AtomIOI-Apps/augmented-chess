// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ChessCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ChessCore", targets: ["ChessCore"]),
        // Test-only stub augments (draft filler, multi-move / ability / tile / shield probes).
        // Not for the shipping app; exported so later packages (bot, app tests) can reuse them.
        .library(name: "ChessCoreTestSupport", targets: ["ChessCoreTestSupport"]),
        .executable(name: "chess-sim", targets: ["chess-sim"]),
    ],
    targets: [
        .target(name: "ChessCore"),
        .target(name: "ChessCoreTestSupport", dependencies: ["ChessCore"]),
        .executableTarget(name: "chess-sim", dependencies: ["ChessCore", "ChessCoreTestSupport"]),
        .testTarget(name: "ChessCoreTests", dependencies: ["ChessCore", "ChessCoreTestSupport"]),
    ]
)
