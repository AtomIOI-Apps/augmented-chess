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
    /// Points ahead of the other player; 0 when level or behind.
    public let lead: Int

    public var isEmpty: Bool { groups.isEmpty && lead == 0 }

    public init(captured: [PieceKind], lead: Int) {
        groups = Self.grouped(captured)
        self.lead = max(0, lead)
    }

    public static func grouped(_ kinds: [PieceKind]) -> [Group] {
        [PieceKind.queen, .rook, .bishop, .knight, .pawn].compactMap { kind in
            let count = kinds.count { $0 == kind }
            return count > 0 ? Group(kind: kind, count: count) : nil
        }
    }

    /// "Mira took 1 rook, 2 pawns. 7 points ahead"
    public func spoken(_ name: String) -> String {
        let taken = groups.map { "\($0.count) \(Self.word($0.kind))\($0.count == 1 ? "" : "s")" }
        return [taken.isEmpty ? "\(name) took nothing" : "\(name) took " + taken.joined(separator: ", "),
                lead > 0 ? "\(lead) \(lead == 1 ? "point" : "points") ahead" : nil]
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
