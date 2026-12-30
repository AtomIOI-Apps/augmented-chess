// swift-tools-version: 6.0
import PackageDescription

// The server for online duels and a robot that plays against it. Linux and macOS only: the app
// must never depend on this package.
let package = Package(
    name: "Referee",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "referee", targets: ["referee"]),
        .executable(name: "referee-bot", targets: ["referee-bot"]),
    ],
    dependencies: [
        .package(path: "../ChessCore"),
        .package(path: "../MatchLink"),
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.0.0"),
        .package(url: "https://github.com/hummingbird-project/hummingbird-websocket.git", from: "2.8.2"),
        .package(url: "https://github.com/hummingbird-project/swift-websocket.git", from: "1.0.0"),
        .package(url: "https://github.com/apple/swift-log.git", from: "1.5.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.60.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "5.0.0"),
        .package(url: "https://github.com/apple/swift-http-types.git", from: "1.0.0"),
    ],
    targets: [
        .target(
            name: "RefereeKit",
            dependencies: [
                .product(name: "ChessCore", package: "ChessCore"),
                .product(name: "MatchLink", package: "MatchLink"),
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "HummingbirdWebSocket", package: "hummingbird-websocket"),
                .product(name: "WSClient", package: "swift-websocket"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "CryptoExtras", package: "swift-crypto"),
            ]),
        .executableTarget(name: "referee", dependencies: ["RefereeKit"]),
        .executableTarget(name: "referee-bot", dependencies: ["RefereeKit"]),
        .testTarget(name: "RefereeKitTests", dependencies: ["RefereeKit", "referee"]),
    ]
)
