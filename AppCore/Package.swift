// swift-tools-version: 6.0
import PackageDescription

// App-level logic that has no UI: ranks, ratings, bots, augment catalog copy, match history,
// persistence and formatting. Kept free of SwiftUI/UIKit so it builds and tests on Linux.
let package = Package(
    name: "AppCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AppCore", targets: ["AppCore"]),
    ],
    dependencies: [
        .package(path: "../ChessCore"),
        .package(path: "../MatchLink"),
    ],
    targets: [
        .target(
            name: "AppCore",
            dependencies: [
                .product(name: "ChessCore", package: "ChessCore"),
                .product(name: "MatchLink", package: "MatchLink"),
            ]),
        .testTarget(
            name: "AppCoreTests",
            dependencies: ["AppCore", .product(name: "ChessCoreTestSupport", package: "ChessCore")],
            exclude: ["Fixtures"]),
    ]
)
