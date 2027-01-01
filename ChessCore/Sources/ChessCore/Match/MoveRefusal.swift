// Why a tapped move is not offered under standard endings (rules 3), for the player's screen.

/// A move the pieces and cards allow, refused because of the own King.
public enum MoveRefusal: Hashable, Sendable {
    /// The King is in check and the move does not end it.
    case staysInCheck
    /// The King is not in check, but would be.
    case exposesKing
    /// The King would step onto an attacked square.
    case kingIntoCheck
    /// Castling out of, through or into check.
    case castling
}

extension ChessEngine {
    /// The first step of a two-step turn that is already chosen, and the card behind the turn.
    public typealias FirstStep = (source: AugmentID, move: Move)

    /// Why the side to move may not go from `from` to `to`; nil if it may, or if the move would not
    /// be possible with a safe King either. Always nil without standard endings.
    /// - first: asks about the second step of a two-step turn instead.
    public func refusal(_ s: MatchState, after first: FirstStep? = nil, from: Square, to: Square) -> MoveRefusal? {
        guard let step = tappedStep(s, after: first) else { return nil }
        let moves = step.moves.filter { $0.from == from && $0.to == to }
        if moves.contains(where: step.isLegal) { return nil }
        let isKing = step.state.position[from]?.kind == .king
        guard let move = moves.first else {
            return isKing && attackStopsCastling(king: from, to: to, step) ? .castling : nil
        }
        if move.flag == .quickCastle { return .castling }
        if isKing { return .kingIntoCheck }
        return isInCheck(step.state, s.sideToMove) ? .staysInCheck : .exposesKing
    }

    /// The piece on `square` could move, but every move would leave the King of the side to move attacked.
    public func isHeldByKing(_ s: MatchState, after first: FirstStep? = nil, _ square: Square) -> Bool {
        guard let step = tappedStep(s, after: first) else { return false }
        let moves = step.moves.filter { $0.from == square }
        return !moves.isEmpty && !moves.contains(where: step.isLegal)
    }

    /// The board a tap is about, the moves possible on it apart from the King's safety, and the test for that.
    private struct TappedStep {
        var state: MatchState
        var moves: [Move]
        var isLegal: (Move) -> Bool
    }

    private func tappedStep(_ s: MatchState, after first: FirstStep?) -> TappedStep? {
        guard s.rules.isStandard, s.phase == .play else { return nil }
        let color = s.sideToMove
        guard let first else {
            return TappedStep(state: s, moves: candidateMoves(s, for: color)) {
                isLegalTurn(.move($0), by: color, in: s)
            }
        }
        guard let piece = s.position[first.move.from], piece.color == color,
            let grant = multiMoveGrants(s, color).first(where: { $0.source == first.source })
        else { return nil }
        var middle = s
        resolveStep(first.move, mover: color, state: &middle, runTriggers: true)
        guard !middle.isOver else { return nil }
        let moves = stepMoves(grant, middle, step: 1, used: [piece.id], color: color).map(\.move)
        return TappedStep(state: middle, moves: moves) {
            isLegalStep($0, after: [first.move], of: grant, from: s, color: color)
        }
    }

    /// Ordinary castling to `to` is missing only because the King's path is attacked: the move list
    /// leaves it out altogether.
    private func attackStopsCastling(king from: Square, to: Square, _ step: TappedStep) -> Bool {
        guard let color = step.state.position[from]?.color, color == step.state.sideToMove else { return false }
        var castles: [Move] = []
        castlingMoves(king: from, color: color, state: step.state, testingSafety: false, into: &castles)
        guard castles.contains(where: { $0.to == to }) else { return false }
        // Quick Castling may still do it, with a tap on the Rook.
        return !step.moves.contains {
            $0.flag == .quickCastle && ($0.to.file > from.file) == (to.file > from.file) && step.isLegal($0)
        }
    }
}
