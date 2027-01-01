// What phones and the referee say to each other. Every message is a JSON object with a `type`
// field. Raise `protocolVersion` when a message changes shape.

import ChessCore

/// 2: a minute away loses (`ManualReason.abandoned`, and the time left with `presence` and in the
/// snapshot).
public let protocolVersion = 2
/// The oldest protocol a server still talks. Its rooms get only what those phones can read.
public let oldestProtocolServed = 1

/// The two numbers both ends must agree on, sent with the first message of a connection.
public struct Versions: Codable, Hashable, Sendable {
    public var protocolNumber: Int
    public var rulesNumber: Int

    public init(protocolNumber: Int, rulesNumber: Int) {
        self.protocolNumber = protocolNumber
        self.rulesNumber = rulesNumber
    }

    public static let current = Versions(protocolNumber: protocolVersion, rulesNumber: rulesVersion)

    private enum CodingKeys: String, CodingKey {
        case protocolNumber = "protocol"
        case rulesNumber = "rules"
    }
}

public let maxNameLength = 24
public let defaultName = "Player"

/// Trimmed, at most `maxNameLength` characters, never empty.
public func displayName(_ raw: String) -> String {
    func trimmed(_ text: Substring) -> Substring {
        var t = text.drop(while: \.isWhitespace)
        while t.last?.isWhitespace == true { t.removeLast() }
        return t
    }
    let name = trimmed(trimmed(raw[...]).prefix(maxNameLength))
    return name.isEmpty ? defaultName : String(name)
}

public let maxPictureLength = 24

/// The id of one of the app's own pictures, never a picture itself. Anything else is dropped.
public func pictureID(_ raw: String?) -> String? {
    guard let raw, (1...maxPictureLength).contains(raw.utf8.count),
          raw.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) else { return nil }
    return raw
}

public enum RefusalReason: String, Error, Codable, Hashable, Sendable {
    case wrongVersion
    /// Online matches are always timed.
    case untimed
    case badClock
    /// The message makes no sense here (e.g. `create` on a seated connection).
    case badRequest
    case unknownCode
    case codeUsed
    case codeExpired
    case roomClosed
    case badToken
    case notStarted
    case gameOver
    case notOver
    case wrongGame
    case badCounter
    case notYourTurn
    case wrongPhase
    case illegalAction
    case drawOpen
    case drawLimit
    case noDrawOffer
    case opponentLeft
    /// A server limit: too many tries, rooms or connections.
    case tryLater
}

public enum ManualReason: String, Codable, Hashable, Sendable {
    case resignation
    case agreedDraw
    /// Away for `Room.awayGraceMs`. No winner if both ran out at the same moment. From protocol 2.
    case abandoned
}

/// A result the engine log knows nothing about.
public struct ManualResult: Codable, Hashable, Sendable {
    /// nil = draw.
    public var winner: PlayerColor?
    public var reason: ManualReason

    public init(winner: PlayerColor?, reason: ManualReason) {
        self.winner = winner
        self.reason = reason
    }
}

/// Everything a phone needs to rebuild the match. Two-element arrays are indexed by
/// `PlayerColor.rawValue`.
public struct Snapshot: Codable, Hashable, Sendable {
    public var game: Int
    public var config: MatchConfig
    public var log: [LogEntry]
    /// Of the state the log leads to, so a phone notices a bad rebuild at once.
    public var fingerprint: UInt64
    public var names: [String]
    public var color: PlayerColor
    public var started: Bool
    /// Time since the turn (or that player's draft timer) was last charged.
    public var thinkingMs: [Int]
    public var drawOffer: PlayerColor?
    public var rematchOffers: [PlayerColor]
    public var connected: [Bool]
    public var result: ManualResult?
    /// The last action counter the referee accepted from this phone in this game.
    public var lastCounter: Int
    public var opponentLeft: Bool
    /// How long each player still has to come back; nil for a player who is here. From protocol 2.
    public var awayMsLeft: [Int?]?
    /// Which of the app's pictures each player has, if known. Servers and phones without it leave it out.
    public var pictures: [String?]?
}

private enum TypeKey: String, CodingKey { case type }

private func decodeType<T: RawRepresentable>(
    _ type: T.Type, from container: KeyedDecodingContainer<TypeKey>
) throws -> T where T.RawValue == String {
    let raw = try container.decode(String.self, forKey: .type)
    guard let value = T(rawValue: raw) else {
        throw DecodingError.dataCorruptedError(
            forKey: .type, in: container, debugDescription: "unknown message type \"\(raw.prefix(40))\"")
    }
    return value
}

// MARK: - Phone to referee

public enum ClientMessage: Codable, Hashable, Sendable {
    /// `picture` is a `pictureID`. Servers that do not know it ignore it.
    /// `augments` false asks for classic chess: no drafts in any match of the room. Left out when true.
    case create(versions: Versions, name: String, clock: ClockConfig?, picture: String? = nil, augments: Bool = true)
    case join(versions: Versions, code: String, name: String, picture: String? = nil)
    case resume(versions: Versions, roomID: String, token: String)
    case ready(game: Int)
    case act(game: Int, counter: Int, action: Action)
    case resign(game: Int)
    case offerDraw(game: Int)
    case answerDraw(game: Int, accept: Bool)
    case offerRematch(game: Int)
    case leave

    private enum Kind: String {
        case create, join, resume, ready, act, resign, offerDraw, answerDraw, offerRematch, leave
    }

    private enum Key: String, CodingKey {
        case name, clock, code, roomID, token, game, counter, action, accept, picture, augments
    }

    public init(from decoder: any Decoder) throws {
        let kind = try decodeType(Kind.self, from: decoder.container(keyedBy: TypeKey.self))
        let c = try decoder.container(keyedBy: Key.self)
        func game() throws -> Int { try c.decode(Int.self, forKey: .game) }
        func string(_ key: Key) throws -> String { try c.decode(String.self, forKey: key) }
        switch kind {
        case .create:
            self = .create(
                versions: try Versions(from: decoder), name: try string(.name),
                clock: try c.decodeIfPresent(ClockConfig.self, forKey: .clock),
                picture: try? c.decodeIfPresent(String.self, forKey: .picture),
                augments: try c.decodeIfPresent(Bool.self, forKey: .augments) ?? true)
        case .join:
            self = .join(
                versions: try Versions(from: decoder), code: try string(.code), name: try string(.name),
                picture: try? c.decodeIfPresent(String.self, forKey: .picture))
        case .resume:
            self = .resume(versions: try Versions(from: decoder), roomID: try string(.roomID), token: try string(.token))
        case .ready: self = .ready(game: try game())
        case .act:
            self = .act(
                game: try game(), counter: try c.decode(Int.self, forKey: .counter),
                action: try c.decode(Action.self, forKey: .action))
        case .resign: self = .resign(game: try game())
        case .offerDraw: self = .offerDraw(game: try game())
        case .answerDraw: self = .answerDraw(game: try game(), accept: try c.decode(Bool.self, forKey: .accept))
        case .offerRematch: self = .offerRematch(game: try game())
        case .leave: self = .leave
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var t = encoder.container(keyedBy: TypeKey.self)
        var c = encoder.container(keyedBy: Key.self)
        func tag(_ kind: Kind) throws { try t.encode(kind.rawValue, forKey: .type) }
        func tag(_ kind: Kind, game: Int) throws {
            try tag(kind)
            try c.encode(game, forKey: .game)
        }
        switch self {
        case .create(let versions, let name, let clock, let picture, let augments):
            try tag(.create)
            try versions.encode(to: encoder)
            try c.encode(name, forKey: .name)
            try c.encodeIfPresent(clock, forKey: .clock)
            try c.encodeIfPresent(picture, forKey: .picture)
            if !augments { try c.encode(false, forKey: .augments) }
        case .join(let versions, let code, let name, let picture):
            try tag(.join)
            try versions.encode(to: encoder)
            try c.encode(code, forKey: .code)
            try c.encode(name, forKey: .name)
            try c.encodeIfPresent(picture, forKey: .picture)
        case .resume(let versions, let roomID, let token):
            try tag(.resume)
            try versions.encode(to: encoder)
            try c.encode(roomID, forKey: .roomID)
            try c.encode(token, forKey: .token)
        case .ready(let game): try tag(.ready, game: game)
        case .act(let game, let counter, let action):
            try tag(.act, game: game)
            try c.encode(counter, forKey: .counter)
            try c.encode(action, forKey: .action)
        case .resign(let game): try tag(.resign, game: game)
        case .offerDraw(let game): try tag(.offerDraw, game: game)
        case .answerDraw(let game, let accept):
            try tag(.answerDraw, game: game)
            try c.encode(accept, forKey: .accept)
        case .offerRematch(let game): try tag(.offerRematch, game: game)
        case .leave: try tag(.leave)
        }
    }
}

// MARK: - Referee to phone

public enum ServerMessage: Codable, Hashable, Sendable {
    /// `color` is nil until somebody has joined.
    case seated(roomID: String, token: String, code: String, color: PlayerColor?)
    case snapshot(Snapshot)
    /// `index` is the entry's position in the log; `clocks` are the time left after it.
    case entry(game: Int, index: Int, entry: LogEntry, clocks: [Int], fingerprint: UInt64)
    case started(game: Int)
    /// Resignation, agreed draw or a minute away. Engine results arrive as entries.
    case ended(game: Int, winner: PlayerColor?, reason: ManualReason)
    case drawOffered(game: Int, by: PlayerColor)
    case drawDeclined(game: Int)
    case rematchOffered(game: Int, by: PlayerColor)
    /// `awayMsLeft`: the player loses unless back within this time. Only in a running match, and from
    /// protocol 2.
    case presence(color: PlayerColor, connected: Bool, awayMsLeft: Int? = nil)
    case opponentLeft
    case refused(RefusalReason)

    private enum Kind: String {
        case seated, snapshot, entry, started, ended, drawOffered, drawDeclined, rematchOffered, presence,
            opponentLeft, refused
    }

    private enum Key: String, CodingKey {
        case roomID, token, code, color, game, index, entry, clocks, fingerprint, winner, reason, by, connected,
            awayMsLeft
    }

    public init(from decoder: any Decoder) throws {
        let kind = try decodeType(Kind.self, from: decoder.container(keyedBy: TypeKey.self))
        let c = try decoder.container(keyedBy: Key.self)
        func game() throws -> Int { try c.decode(Int.self, forKey: .game) }
        func color(_ key: Key) throws -> PlayerColor { try c.decode(PlayerColor.self, forKey: key) }
        switch kind {
        case .seated:
            self = .seated(
                roomID: try c.decode(String.self, forKey: .roomID), token: try c.decode(String.self, forKey: .token),
                code: try c.decode(String.self, forKey: .code),
                color: try c.decodeIfPresent(PlayerColor.self, forKey: .color))
        case .snapshot: self = .snapshot(try Snapshot(from: decoder))
        case .entry:
            self = .entry(
                game: try game(), index: try c.decode(Int.self, forKey: .index),
                entry: try c.decode(LogEntry.self, forKey: .entry), clocks: try c.decode([Int].self, forKey: .clocks),
                fingerprint: try c.decode(UInt64.self, forKey: .fingerprint))
        case .started: self = .started(game: try game())
        case .ended:
            self = .ended(
                game: try game(), winner: try c.decodeIfPresent(PlayerColor.self, forKey: .winner),
                reason: try c.decode(ManualReason.self, forKey: .reason))
        case .drawOffered: self = .drawOffered(game: try game(), by: try color(.by))
        case .drawDeclined: self = .drawDeclined(game: try game())
        case .rematchOffered: self = .rematchOffered(game: try game(), by: try color(.by))
        case .presence:
            self = .presence(
                color: try color(.color), connected: try c.decode(Bool.self, forKey: .connected),
                awayMsLeft: try c.decodeIfPresent(Int.self, forKey: .awayMsLeft))
        case .opponentLeft: self = .opponentLeft
        case .refused: self = .refused(try c.decode(RefusalReason.self, forKey: .reason))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var t = encoder.container(keyedBy: TypeKey.self)
        var c = encoder.container(keyedBy: Key.self)
        func tag(_ kind: Kind) throws { try t.encode(kind.rawValue, forKey: .type) }
        func tag(_ kind: Kind, game: Int) throws {
            try tag(kind)
            try c.encode(game, forKey: .game)
        }
        switch self {
        case .seated(let roomID, let token, let code, let color):
            try tag(.seated)
            try c.encode(roomID, forKey: .roomID)
            try c.encode(token, forKey: .token)
            try c.encode(code, forKey: .code)
            try c.encodeIfPresent(color, forKey: .color)
        case .snapshot(let snapshot):
            try tag(.snapshot)
            try snapshot.encode(to: encoder)
        case .entry(let game, let index, let entry, let clocks, let fingerprint):
            try tag(.entry, game: game)
            try c.encode(index, forKey: .index)
            try c.encode(entry, forKey: .entry)
            try c.encode(clocks, forKey: .clocks)
            try c.encode(fingerprint, forKey: .fingerprint)
        case .started(let game): try tag(.started, game: game)
        case .ended(let game, let winner, let reason):
            try tag(.ended, game: game)
            try c.encodeIfPresent(winner, forKey: .winner)
            try c.encode(reason, forKey: .reason)
        case .drawOffered(let game, let by):
            try tag(.drawOffered, game: game)
            try c.encode(by, forKey: .by)
        case .drawDeclined(let game): try tag(.drawDeclined, game: game)
        case .rematchOffered(let game, let by):
            try tag(.rematchOffered, game: game)
            try c.encode(by, forKey: .by)
        case .presence(let color, let connected, let awayMsLeft):
            try tag(.presence)
            try c.encode(color, forKey: .color)
            try c.encode(connected, forKey: .connected)
            try c.encodeIfPresent(awayMsLeft, forKey: .awayMsLeft)
        case .opponentLeft: try tag(.opponentLeft)
        case .refused(let reason):
            try tag(.refused)
            try c.encode(reason, forKey: .reason)
        }
    }
}
