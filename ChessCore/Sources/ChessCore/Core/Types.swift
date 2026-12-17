// Core value types: colors, pieces, squares. Pure Swift stdlib — no Foundation.

public enum PlayerColor: Int, Hashable, Sendable, Codable, CaseIterable, CustomStringConvertible {
    case white = 0
    case black = 1

    public var opponent: PlayerColor { self == .white ? .black : .white }
    /// Rank direction pawns advance in (+1 White, -1 Black).
    public var pawnDirection: Int { self == .white ? 1 : -1 }
    /// Back rank index (0 for White, 7 for Black).
    public var homeRank: Int { self == .white ? 0 : 7 }
    public var pawnStartRank: Int { self == .white ? 1 : 6 }
    public var promotionRank: Int { self == .white ? 7 : 0 }
    public var description: String { self == .white ? "white" : "black" }
}

public enum PieceKind: Int, Hashable, Sendable, Codable, CaseIterable, CustomStringConvertible {
    case pawn, knight, bishop, rook, queen, king

    public static let promotionChoices: [PieceKind] = [.queen, .rook, .bishop, .knight]

    /// Lower-case FEN letter.
    public var fenLetter: Character {
        switch self {
        case .pawn: "p"
        case .knight: "n"
        case .bishop: "b"
        case .rook: "r"
        case .queen: "q"
        case .king: "k"
        }
    }

    public init?(fenLetter: Character) {
        switch fenLetter.lowercased() {
        case "p": self = .pawn
        case "n": self = .knight
        case "b": self = .bishop
        case "r": self = .rook
        case "q": self = .queen
        case "k": self = .king
        default: return nil
        }
    }

    /// Classic material value (King = 0). Used by UI / bots, never by rules.
    public var classicValue: Int {
        switch self {
        case .pawn: 1
        case .knight, .bishop: 3
        case .rook: 5
        case .queen: 9
        case .king: 0
        }
    }

    public var isSlider: Bool { self == .bishop || self == .rook || self == .queen }
    public var description: String { "\(self.fenLetter)" }
}

/// Stable identity of a physical piece for the whole match. Statuses (shield, heir…) key on it,
/// so they follow the piece around and survive promotion.
public typealias PieceID = Int

public struct Piece: Hashable, Sendable, Codable, CustomStringConvertible {
    public var kind: PieceKind
    public var color: PlayerColor
    public var id: PieceID

    public init(_ kind: PieceKind, _ color: PlayerColor, id: PieceID) {
        self.kind = kind
        self.color = color
        self.id = id
    }

    public var fenCharacter: Character {
        color == .white ? Character(kind.fenLetter.uppercased()) : kind.fenLetter
    }

    public var description: String { "\(fenCharacter)#\(id)" }
}

/// A board square, a1 = 0 … h8 = 63. Encodes as its algebraic name ("e4").
public struct Square: Hashable, Sendable, Comparable, CustomStringConvertible, Codable {
    public let index: Int

    public init(index: Int) {
        precondition((0..<64).contains(index), "square index out of range: \(index)")
        self.index = index
    }

    public init?(file: Int, rank: Int) {
        guard (0..<8).contains(file), (0..<8).contains(rank) else { return nil }
        self.index = rank * 8 + file
    }

    /// Parses "a1"…"h8".
    public init?(_ name: String) {
        let chars = Array(name.utf8)
        guard chars.count == 2 else { return nil }
        let f = Int(chars[0]) - 97 // 'a'
        let r = Int(chars[1]) - 49 // '1'
        self.init(file: f, rank: r)
    }

    /// Crashes on an invalid literal — for tests and static tables.
    public static func named(_ name: String) -> Square {
        guard let sq = Square(name) else { preconditionFailure("bad square name \(name)") }
        return sq
    }

    public var file: Int { index & 7 }
    public var rank: Int { index >> 3 }

    public func offset(_ df: Int, _ dr: Int) -> Square? { Square(file: file + df, rank: rank + dr) }

    public var name: String {
        let f = Character(Unicode.Scalar(UInt8(97 + file)))
        return "\(f)\(rank + 1)"
    }

    public var isEdge: Bool { file == 0 || file == 7 || rank == 0 || rank == 7 }
    public var isCorner: Bool { (file == 0 || file == 7) && (rank == 0 || rank == 7) }

    public static let all: [Square] = (0..<64).map { Square(index: $0) }

    public static func < (a: Square, b: Square) -> Bool { a.index < b.index }
    public var description: String { name }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        let s = try c.decode(String.self)
        guard let sq = Square(s) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "bad square \(s)")
        }
        self = sq
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(name)
    }
}

/// Deterministic, process-independent string hash (FNV-1a 64). Never use `Hasher` for game
/// logic: it is randomly seeded per process and would break replays.
@inlinable
public func stableHash(_ s: String) -> UInt64 {
    var h: UInt64 = 0xcbf2_9ce4_8422_2325
    for b in s.utf8 {
        h ^= UInt64(b)
        h = h &* 0x0000_0100_0000_01b3
    }
    return h
}
