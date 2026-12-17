// Board placement + classic chess state (side to move, castling, en passant, move counters).

public struct CastlingRights: OptionSet, Hashable, Sendable, Codable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let whiteKingside = CastlingRights(rawValue: 1)
    public static let whiteQueenside = CastlingRights(rawValue: 2)
    public static let blackKingside = CastlingRights(rawValue: 4)
    public static let blackQueenside = CastlingRights(rawValue: 8)
    public static let all: CastlingRights = [.whiteKingside, .whiteQueenside, .blackKingside, .blackQueenside]

    public static func kingside(_ c: PlayerColor) -> CastlingRights { c == .white ? .whiteKingside : .blackKingside }
    public static func queenside(_ c: PlayerColor) -> CastlingRights { c == .white ? .whiteQueenside : .blackQueenside }
    public static func both(_ c: PlayerColor) -> CastlingRights { [kingside(c), queenside(c)] }
}

public enum FENError: Error, Hashable, Sendable {
    case malformed(String)
}

public struct Position: Hashable, Sendable, Codable {
    public var board: [Piece?]
    public var sideToMove: PlayerColor
    public var castling: CastlingRights
    public var enPassant: Square?
    public var halfmoveClock: Int
    public var fullmoveNumber: Int
    /// Next unused PieceID (for spawned pieces).
    public var nextPieceID: PieceID

    public static let startFEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    public static let kiwipeteFEN = "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"

    public static var standard: Position {
        // startFEN is a constant known to parse.
        try! Position(fen: startFEN)
    }

    public subscript(_ sq: Square) -> Piece? {
        get { board[sq.index] }
        set { board[sq.index] = newValue }
    }

    /// Parses a FEN string. Piece IDs are assigned a1→h8 so they are deterministic.
    /// Castling rights that don't match the placement (king/rook off their home squares) are dropped.
    public init(fen: String) throws {
        let fields = fen.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard fields.count >= 2 else { throw FENError.malformed("need at least placement and side") }
        let ranks = fields[0].split(separator: "/", omittingEmptySubsequences: false)
        guard ranks.count == 8 else { throw FENError.malformed("need 8 ranks") }

        var board = [Piece?](repeating: nil, count: 64)
        for (i, rankStr) in ranks.enumerated() {
            let rank = 7 - i
            var file = 0
            for ch in rankStr {
                if let n = ch.wholeNumberValue {
                    guard (1...8).contains(n) else { throw FENError.malformed("bad run \(ch)") }
                    file += n
                } else if let kind = PieceKind(fenLetter: ch) {
                    guard file < 8 else { throw FENError.malformed("rank \(rank + 1) overflows") }
                    board[rank * 8 + file] = Piece(kind, ch.isUppercase ? .white : .black, id: 0)
                    file += 1
                } else {
                    throw FENError.malformed("bad piece \(ch)")
                }
            }
            guard file == 8 else { throw FENError.malformed("rank \(rank + 1) has \(file) files") }
        }
        var nextID = 1
        for i in 0..<64 where board[i] != nil {
            board[i]!.id = nextID
            nextID += 1
        }

        switch fields[1] {
        case "w": sideToMove = .white
        case "b": sideToMove = .black
        default: throw FENError.malformed("bad side \(fields[1])")
        }

        var rights: CastlingRights = []
        if fields.count > 2, fields[2] != "-" {
            for ch in fields[2] {
                switch ch {
                case "K": rights.insert(.whiteKingside)
                case "Q": rights.insert(.whiteQueenside)
                case "k": rights.insert(.blackKingside)
                case "q": rights.insert(.blackQueenside)
                default: throw FENError.malformed("bad castling \(ch)")
                }
            }
        }
        var ep: Square? = nil
        if fields.count > 3, fields[3] != "-" {
            guard let sq = Square(fields[3]) else { throw FENError.malformed("bad ep \(fields[3])") }
            ep = sq
        }
        self.board = board
        self.castling = rights
        self.enPassant = ep
        self.halfmoveClock = fields.count > 4 ? (Int(fields[4]) ?? 0) : 0
        self.fullmoveNumber = fields.count > 5 ? (Int(fields[5]) ?? 1) : 1
        self.nextPieceID = nextID
        sanitizeCastlingRights()
    }

    /// Drops castling rights whose king or rook isn't on its home square.
    public mutating func sanitizeCastlingRights() {
        for c in PlayerColor.allCases {
            let kingHome = Square(file: 4, rank: c.homeRank)!
            let kingOK = self[kingHome].map { $0.kind == .king && $0.color == c } ?? false
            let hRook = self[Square(file: 7, rank: c.homeRank)!].map { $0.kind == .rook && $0.color == c } ?? false
            let aRook = self[Square(file: 0, rank: c.homeRank)!].map { $0.kind == .rook && $0.color == c } ?? false
            if !kingOK || !hRook { castling.remove(.kingside(c)) }
            if !kingOK || !aRook { castling.remove(.queenside(c)) }
        }
    }

    public var fen: String {
        var out = ""
        for rank in stride(from: 7, through: 0, by: -1) {
            var empty = 0
            for file in 0..<8 {
                if let p = board[rank * 8 + file] {
                    if empty > 0 { out += "\(empty)"; empty = 0 }
                    out.append(p.fenCharacter)
                } else {
                    empty += 1
                }
            }
            if empty > 0 { out += "\(empty)" }
            if rank > 0 { out += "/" }
        }
        out += sideToMove == .white ? " w " : " b "
        var c = ""
        if castling.contains(.whiteKingside) { c += "K" }
        if castling.contains(.whiteQueenside) { c += "Q" }
        if castling.contains(.blackKingside) { c += "k" }
        if castling.contains(.blackQueenside) { c += "q" }
        out += c.isEmpty ? "-" : c
        out += " \(enPassant?.name ?? "-") \(halfmoveClock) \(fullmoveNumber)"
        return out
    }

    public func kingSquare(of color: PlayerColor) -> Square? {
        for i in 0..<64 {
            if let p = board[i], p.kind == .king, p.color == color { return Square(index: i) }
        }
        return nil
    }

    public func square(ofPiece id: PieceID) -> Square? {
        for i in 0..<64 where board[i]?.id == id { return Square(index: i) }
        return nil
    }

    public func pieces(of color: PlayerColor) -> [(square: Square, piece: Piece)] {
        var out: [(Square, Piece)] = []
        for i in 0..<64 {
            if let p = board[i], p.color == color { out.append((Square(index: i), p)) }
        }
        return out
    }

    /// Multi-line ASCII diagram (rank 8 on top) for logs and test failures.
    public var ascii: String {
        var out = ""
        for rank in stride(from: 7, through: 0, by: -1) {
            out += "\(rank + 1) "
            for file in 0..<8 {
                out.append(board[rank * 8 + file]?.fenCharacter ?? ".")
                out += " "
            }
            out += "\n"
        }
        out += "  a b c d e f g h"
        return out
    }
}
