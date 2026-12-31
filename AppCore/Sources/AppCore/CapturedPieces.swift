// What each player has taken and who has more on the board, for the counter under the top bar.

import ChessCore

/// The pieces one player has taken, and that player's lead.
public struct CaptureCount: Equatable, Sendable {
    public struct Group: Identifiable, Equatable, Sendable {
        public let kind: PieceKind
        public let count: Int
        public var id: PieceKind { kind }
    }

    /// Most valuable first.
    public let groups: [Group]
    /// Points ahead of the other player; negative when behind.
    public let balance: Int
    /// Points ahead of the other player; 0 when level or behind.
    public var lead: Int { max(0, balance) }

    public var isEmpty: Bool { groups.isEmpty && balance == 0 }

    public init(captured: [PieceKind], lead: Int) {
        groups = Self.grouped(captured)
        balance = lead
    }

    public static func grouped(_ kinds: [PieceKind]) -> [Group] {
        [PieceKind.queen, .rook, .bishop, .knight, .pawn].compactMap { kind in
            let count = kinds.count { $0 == kind }
            return count > 0 ? Group(kind: kind, count: count) : nil
        }
    }

    /// "+3" or "\u{2212}3"; nil when level.
    public var signed: String? {
        balance == 0 ? nil : balance > 0 ? "+\(balance)" : "\u{2212}\(-balance)"
    }

    /// "Mira took 1 rook, 2 pawns. 7 points ahead"
    public func spoken(_ name: String) -> String {
        let taken = groups.map { "\($0.count) \(Self.word($0.kind))\($0.count == 1 ? "" : "s")" }
        return [taken.isEmpty ? "\(name) took nothing" : "\(name) took " + taken.joined(separator: ", "),
                balance == 0 ? nil : "\(abs(balance)) \(abs(balance) == 1 ? "point" : "points") \(balance > 0 ? "ahead" : "behind")"]
            .compactMap { $0 }.joined(separator: ". ")
    }

    private static func word(_ kind: PieceKind) -> String {
        switch kind {
        case .pawn: "pawn"
        case .knight: "knight"
        case .bishop: "bishop"
        case .rook: "rook"
        case .queen: "queen"
        case .king: "king"
        }
    }
}

extension MatchProjection {
    /// The lead counts the pieces on the board, not the ones taken: promotions and cards change
    /// what a player has without a capture.
    public func captureCount(of color: PlayerColor) -> CaptureCount {
        let lead = squares.reduce(0) { sum, view in
            guard let piece = view.piece else { return sum }
            return sum + (piece.color == color ? 1 : -1) * piece.kind.classicValue
        }
        return CaptureCount(captured: players[color.rawValue].captured, lead: lead)
    }
}
