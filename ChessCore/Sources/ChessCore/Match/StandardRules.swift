// Standard endings (rules 3): a turn may not leave the own King attacked, and the match ends by
// checkmate, stalemate or an automatic draw. Everything here is used only when `RuleConfig.isStandard`.

extension ChessEngine {
    // MARK: Legality

    /// The position after the whole turn (all steps, card effects, end of turn) if it leaves
    /// `color`'s King safe, else nil. `action` must be one the pieces and cards allow. The clock, the
    /// log, the end of the match and a draft that follows are not part of the result.
    public func resultIfLegal(_ action: Action, by color: PlayerColor, in s: MatchState) -> MatchState? {
        resultIfLegal(action, by: color, in: s, counting: true)
    }

    private func resultIfLegal(
        _ action: Action, by color: PlayerColor, in s: MatchState, counting: Bool
    ) -> MatchState? {
        guard case .play = s.phase, !action.isDraftAction else { return nil }
        var after = s
        resolveTurn(action, mover: color, counting: counting, state: &after)
        if !after.isOver, isInCheck(after, color) { return nil }
        return after
    }

    /// `resultIfLegal(...) != nil`, without the work that only the result needs.
    func isLegalTurn(_ action: Action, by color: PlayerColor, in s: MatchState) -> Bool {
        resultIfLegal(action, by: color, in: s, counting: false) != nil
    }

    /// Every move that is legal if the turn turns out well for the own King. None lands on a King.
    func candidateMoves(_ s: MatchState, for color: PlayerColor) -> [Move] {
        pseudoMoves(s, for: color).filter { isCandidate($0, for: color, in: s) }
    }

    private func isCandidate(_ m: Move, for color: PlayerColor, in s: MatchState) -> Bool {
        if capturesKing(m, in: s) { return false }
        return m.flag != .quickCastle || s.rules.quickCastlingIgnoresCheck
            || !quickCastleCrossesAttack(m, color: color, in: s)
    }

    /// Is there any legal single move or ability? Goes piece by piece and stops at the first one,
    /// the King last. A legal multi-step turn always means there is a legal single move.
    func hasLegalTurn(_ s: MatchState, for color: PlayerColor) -> Bool {
        func canMove(_ square: Square) -> Bool {
            pseudoMoves(s, from: square).contains {
                isCandidate($0, for: color, in: s) && isLegalTurn(.move($0), by: color, in: s)
            }
        }
        var king: Square?
        for i in 0..<64 {
            guard let piece = s.position.board[i], piece.color == color else { continue }
            let square = Square(index: i)
            if piece.kind == .king { king = square } else if canMove(square) { return true }
        }
        if let king, canMove(king) { return true }
        return candidateAbilities(s, color).contains { isLegalTurn(.ability($0), by: color, in: s) }
    }

    // MARK: Search

    /// For searches with standard endings: `legalActions` without the optional multi-step turns, but
    /// also with actions that turn out to leave the own King attacked, in the same order. A search
    /// that looks at the best few saves judging the rest. Judge each one with `resultOfCandidate`.
    public func candidateActions(_ s: MatchState, for color: PlayerColor) -> [Action] {
        guard s.rules.isStandard, case .play = s.phase, color == s.sideToMove else {
            return legalActions(s, for: color, includingOptionalMultiMoves: false)
        }
        var out: [Action] = []
        for g in multiMoveGrants(s, color) where g.mandatory {
            // One legal sequence is enough to rule out single moves.
            guard !enumerateMultiMoves(g, state: s, color: color, limit: 1).isEmpty else { continue }
            out += enumerateMultiMoves(g, state: s, color: color, judgingLastStep: false)
                .map { .multiMove(MultiMove(source: g.source, steps: $0)) }
        }
        if out.isEmpty { out = candidateMoves(s, for: color).map { .move($0) } }
        return out + candidateAbilities(s, color).map { .ability($0) }
    }

    /// The match after an action from `candidateActions` or `legalActions`, or nil if the action is
    /// not legal. As `applying` under standard endings, but it trusts the list instead of making it
    /// again, writes no log and leaves the clocks alone. For searches only.
    /// - testingRepetition: false leaves out the draw by repetition and the position history.
    public func resultOfCandidate(
        _ action: Action, by color: PlayerColor, in s: MatchState, testingRepetition: Bool = true
    ) -> MatchState? {
        guard var after = resultIfLegal(action, by: color, in: s) else { return nil }
        if after.isOver { return after }
        if after.sideToMove == color {
            checkStuck(&after)
        } else {
            settleStandard(mover: color, testingRepetition: testingRepetition, state: &after)
        }
        return after
    }

    /// Has the position now on the board been there before in this match? Counted since the last change
    /// that cannot be undone, as for the draw by repetition.
    public func hasOccurredBefore(_ s: MatchState) -> Bool {
        guard let history = s.positionHistory, let now = history.last else { return false }
        return history.dropLast().contains(now)
    }

    /// May `m` follow `prefix` in a turn of grant `g` that began in `start`? The first step must be a
    /// legal single move, so a legal pair always means there is a legal single move too. Later
    /// steps are judged by the whole turn up to there.
    func isLegalStep(
        _ m: Move, after prefix: [Move], of g: MultiMoveGrant, from start: MatchState, color: PlayerColor
    ) -> Bool {
        let turn: Action = prefix.isEmpty && g.steps > 1
            ? .move(m) : .multiMove(MultiMove(source: g.source, steps: prefix + [m]))
        return isLegalTurn(turn, by: color, in: start)
    }

    // MARK: Check

    /// The side to move is in check through every Ghost that disappears at the end of this turn,
    /// because such a Ghost will not protect its King. The other side sees the board as it stands.
    func fadeGhosts(for color: PlayerColor, in s: inout MatchState) {
        guard s.rules.isStandard, color == s.sideToMove else { return }
        for i in 0..<64 where s.tiles[i].kind == .ghost {
            if let end = s.tiles[i].expiresAtTurn, end <= s.turnsTaken + 1 { s.tiles[i] = .normal }
        }
    }

    // MARK: Castling

    /// Would `color`'s King be safe on `square`? It stands there in the test, so cards that protect
    /// it count, and its old square is empty.
    func kingIsSafe(_ color: PlayerColor, movedTo square: Square, in s: MatchState) -> Bool {
        guard let from = s.position.kingSquare(of: color) else { return true }
        guard square != from else { return !isInCheck(s, color) }
        var probe = s
        probe.position[square] = probe.position[from]
        probe.position[from] = nil
        return !isInCheck(probe, color)
    }

    /// Only asked when Quick Castling has the limits of ordinary castling: not out of check and not
    /// across an attacked square.
    private func quickCastleCrossesAttack(_ m: Move, color: PlayerColor, in s: MatchState) -> Bool {
        let to = Self.quickCastleDestinations(king: m.from, rook: m.to).king
        return (min(m.from.file, to.file)...max(m.from.file, to.file)).contains { file in
            !kingIsSafe(color, movedTo: Square(file: file, rank: m.from.rank)!, in: s)
        }
    }

    // MARK: End of the turn

    /// The fifty-move counter, once per turn whatever `resolveStep` counted, and the end of the
    /// position history when pieces or the board changed for good. A Pawn move keeps the history,
    /// because Vanguard Swap can put the Pawn back.
    func countProgress(since old: Position, tiles: [TileState], endsTurn: Bool, state s: inout MatchState) {
        var left: [Piece] = []
        var arrived: [Piece] = []
        var ranks: [PieceID: Int] = [:]
        var changed = false
        var pawnMoved = false
        for i in 0..<64 {
            if s.tiles[i].kind == .void, tiles[i].kind != .void { changed = true }
            guard old.board[i] != s.position.board[i] else { continue }
            if let piece = old.board[i] {
                left.append(piece)
                if piece.kind == .pawn { ranks[piece.id] = i / 8 }
            }
            if let piece = s.position.board[i] { arrived.append(piece) }
        }
        // Ids are unique, so pieces that only moved are the same list in another order.
        if left.count != arrived.count || !left.allSatisfy(arrived.contains) { changed = true }
        if !changed, !ranks.isEmpty {
            for i in 0..<64 {
                if let piece = s.position.board[i], let rank = ranks[piece.id], rank != i / 8 { pawnMoved = true }
            }
        }
        if changed { s.positionHistory = nil }
        s.position.halfmoveClock = changed || pawnMoved ? 0 : old.halfmoveClock + (endsTurn ? 1 : 0)
    }

    /// Adds the present position and returns how often it has occurred.
    func countPosition(_ s: inout MatchState) -> Int {
        let key = positionKey(s)
        s.positionHistory = (s.positionHistory ?? []) + [key]
        return s.positionHistory!.count { $0 == key }
    }

    /// A draft is resolved and mate and stalemate are tested: the new position is the first one.
    func resumeAfterDraft(_ s: inout MatchState) {
        guard !s.isOver else { return }
        if isInsufficientMaterial(s) {
            s.finish(winner: nil, reason: .insufficientMaterial)
        } else {
            _ = countPosition(&s)
        }
    }

    /// What a finished turn means for the match, in this order: mate and stalemate, counted checks,
    /// the automatic draws, then the draft.
    func settleStandard(mover: PlayerColor, testingRepetition: Bool = true, state s: inout MatchState) {
        checkStuck(&s)
        if s.isOver { return }
        for owner in [mover, mover.opponent] {
            for owned in s[player: owner].augments {
                catalog.behavior(owned.id)?.turnSettled(mover: mover, owner: owner, state: &s, engine: self)
                if s.isOver { return }
            }
        }
        // The position is added after the checks are counted, because the count is part of it.
        let occurrences = testingRepetition ? countPosition(&s) : 0
        if isInsufficientMaterial(s) {
            s.finish(winner: nil, reason: .insufficientMaterial)
        } else if occurrences >= 3 {
            s.finish(winner: nil, reason: .threefoldRepetition)
        } else if s.position.halfmoveClock >= 100 {
            s.finish(winner: nil, reason: .fiftyMoveRule)
        } else if let maxPlies = s.rules.maxPlies, s.turnsTaken >= maxPlies {
            s.finish(winner: nil, reason: .maxPlies)
        } else {
            _ = openDraftIfDue(&s)
        }
    }
}
