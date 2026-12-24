// swift-tools-version: 6.0
import PackageDescription

// Online play without a network: messages, the referee's `Room`, the phone's `Replica` and the
// state fingerprint. Pure values, so the server and the app share it and it tests on Linux.
let package = Package(
    name: "MatchLink",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "MatchLink", targets: ["MatchLink"]),
    ],
    dependencies: [
        .package(path: "../ChessCore"),
    ],
    targets: [
        .target(name: "MatchLink", dependencies: [.product(name: "ChessCore", package: "ChessCore")]),
        .testTarget(
            name: "MatchLinkTests",
            dependencies: ["MatchLink", .product(name: "ChessCoreTestSupport", package: "ChessCore")],
            exclude: ["Recorded"]),
    ]
)
