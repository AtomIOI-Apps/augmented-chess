// Settings, limits, time, logging and random values.

import Foundation
import Synchronization

/// Every limit in one place. Tests shorten them.
public struct Limits: Sendable {
    public var maxMessageBytes = 8 * 1024
    public var messagesPerSecond = 20
    public var messageBurst = 40
    public var wrongTries = 10
    public var wrongWindowMs = 10 * 60 * 1_000
    public var roomsPerAddress = 10
    public var roomsWindowMs = 60 * 60 * 1_000
    public var maxOpenRooms = 200
    public var maxSockets = 500
    public var firstMessageTimeout = Duration.seconds(10)
    public var pingInterval = Duration.seconds(20)
    public var unansweredPings = 2
    /// Messages waiting for one phone. The socket is closed when this is full.
    public var outgoingQueue = 64
    /// The kernel's send buffer for a socket; nil leaves the system default.
    public var sendBufferBytes: Int?
    public var heartbeat = Duration.seconds(5)
    public var sweep = Duration.seconds(180)

    public var signInTries = 30
    public var signInWindowMs = 10 * 60 * 1_000
    public var sessionsPerAccount = 20
    public var maxAccounts = 20_000
    /// Profile and history.
    public var maxDocumentBytes = 8 * 1024 * 1024
    /// The moves of one game.
    public var maxGameBytes = 512 * 1024
    /// The app keeps the moves of 200; the rest is room for two phones that sync at once.
    public var gamesPerAccount = 250

    public init() {}
}

public struct Settings: Sendable {
    public var host = "127.0.0.1"
    public var port = 8787
    public var dataFolder: String
    /// Peers whose `CF-Connecting-IP` header is believed.
    public var trustedProxies: Set<String> = []
    /// The app's bundle identifier, which Apple's tokens are made out to. Nil: no accounts.
    public var appleAudience: String?
    public var limits = Limits()

    public init(dataFolder: String) {
        self.dataFolder = dataFolder
    }

    public struct Invalid: Error, CustomStringConvertible {
        public var description: String
    }

    public static func fromEnvironment(
        _ environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> Settings {
        var settings = Settings(dataFolder: environment["REFEREE_DATA"] ?? "referee-data")
        if let host = environment["REFEREE_HOST"], !host.isEmpty { settings.host = host }
        if let text = environment["REFEREE_PORT"] {
            guard let port = Int(text), (0...65_535).contains(port) else {
                throw Invalid(description: "REFEREE_PORT is not a port number")
            }
            settings.port = port
        }
        if let list = environment["REFEREE_TRUSTED_PROXIES"] {
            settings.trustedProxies = Set(
                list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        }
        if let audience = environment["REFEREE_APPLE_AUDIENCE"], !audience.isEmpty {
            settings.appleAudience = audience
        }
        return settings
    }
}

/// Milliseconds since 1970 that only move with the monotonic clock: the wall time is read once, so
/// a change to the system clock cannot flag anybody.
public final class RefereeTime: Sendable {
    private let wallStartMs = Int(Date().timeIntervalSince1970 * 1_000)
    private let start = ContinuousClock.now
    private let offset = Mutex(0)

    public init() {}

    public func now() -> Int {
        let parts = (ContinuousClock.now - start).components
        let elapsed = Int(parts.seconds) * 1_000 + Int(parts.attoseconds / 1_000_000_000_000_000)
        return wallStartMs + elapsed + offset.withLock { $0 }
    }

    /// Jumps ahead. For tests.
    public func advance(ms: Int) {
        offset.withLock { $0 += ms }
    }
}

/// The server's log. Never pass it names, codes, tokens or addresses.
public struct Log: Sendable {
    private let sink: @Sendable (String) -> Void

    public init(_ sink: @escaping @Sendable (String) -> Void) {
        self.sink = sink
    }

    public static let standardError = Log { line in
        FileHandle.standardError.write(Data((line + "\n").utf8))
    }

    public func callAsFunction(_ line: String) {
        sink(line)
    }
}

enum Secrets {
    /// No 0/O or 1/I/L, so a code can be read aloud and typed.
    static let codeAlphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")

    static func hex(bytes: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        let digits = Array("0123456789abcdef")
        var out = ""
        for _ in 0..<bytes {
            let byte = UInt8.random(in: .min ... .max, using: &generator)
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 15)])
        }
        return out
    }

    static func code() -> String {
        var generator = SystemRandomNumberGenerator()
        return String((0..<8).map { _ in codeAlphabet.randomElement(using: &generator)! })
    }

    static func seed() -> UInt64 {
        var generator = SystemRandomNumberGenerator()
        return generator.next()
    }

    static func coin() -> Bool {
        var generator = SystemRandomNumberGenerator()
        return Bool.random(using: &generator)
    }
}

/// What a typed code is compared as.
public func normalizedCode(_ code: String) -> String {
    code.uppercased().filter { !$0.isWhitespace && $0 != "-" }
}
