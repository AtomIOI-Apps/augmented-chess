// The three proof augments, end to end. Each is a definition (data) + a tiny behaviour.

/// Silver — Your pawns may capture 1 square straight forward (in addition to diagonals).
public struct ForwardMarch: AugmentBehavior {
    public static let id: AugmentID = "forwardMarch"
    public var definition = AugmentDefinition(
        id: ForwardMarch.id, name: "Forward March", tier: .silver, archetype: .pieceEvolution,
        summary: "Your pawns may capture 1 square straight forward (in addition to diagonals).",
        badgeIcon: "chevron.up")

    public init() {}

    public var modifiesGeometry: Bool { true }

    public func modifyMoves(piece: Piece, at square: Square, owner: PlayerColor, state: MatchState, moves: inout [Move]) {
        guard piece.kind == .pawn, piece.color == owner,
            let ahead = square.offset(0, owner.pawnDirection),
            let target = state.position[ahead], target.color != owner
        else { return }
        let origin = MoveOrigin.augment(Self.id)
        if ahead.rank == owner.promotionRank {
            for k in PieceKind.promotionChoices {
                moves.append(Move(from: square, to: ahead, promotion: k, motion: .step, origin: origin))
            }
        } else {
            moves.append(Move(from: square, to: ahead, motion: .step, origin: origin))
        }
    }

    public func pieceBadges(owner: PlayerColor, state: MatchState) -> [PieceBadge] {
        state.position.pieces(of: owner).filter { $0.piece.kind == .pawn }.map {
            PieceBadge(pieceID: $0.piece.id, source: Self.id, icon: definition.badgeIcon)
        }
    }
}

/// Gold — Your Queen permanently gains Knight movement in addition to standard Queen moves.
public struct KnightlyMajesty: AugmentBehavior {
    public static let id: AugmentID = "knightlyMajesty"
    public var definition = AugmentDefinition(
        id: KnightlyMajesty.id, name: "Knightly Majesty", tier: .gold, archetype: .pieceEvolution,
        summary: "Your Queen permanently gains Knight movement in addition to standard Queen moves.",
        badgeIcon: "horse.crest")

    public init() {}

    public var modifiesGeometry: Bool { true }

    public func modifyMoves(piece: Piece, at square: Square, owner: PlayerColor, state: MatchState, moves: inout [Move]) {
        // Applies to every Queen the owner has (including promoted ones).
        guard piece.kind == .queen, piece.color == owner else { return }
        for (df, dr) in ChessEngine.knightOffsets {
            guard let t = square.offset(df, dr) else { continue }
            if let p = state.position[t], p.color == owner { continue }
            moves.append(Move(from: square, to: t, motion: .jump, origin: .augment(Self.id)))
        }
    }

    public func pieceBadges(owner: PlayerColor, state: MatchState) -> [PieceBadge] {
        state.position.pieces(of: owner).filter { $0.piece.kind == .queen }.map {
            PieceBadge(pieceID: $0.piece.id, source: Self.id, icon: definition.badgeIcon)
        }
    }
}

/// Prismatic — Delivering N (default 6) real checks to the enemy King wins instantly.
/// A check = the owner ends a turn with at least one piece attacking the enemy King (augmented
/// geometry included). Counted once per turn; a double check counts once unless
/// `RuleConfig.sixfoldDoubleCheckCountsOnce` is false. Evaluated in the active player's
/// end-of-turn hooks (tier 4a).
public struct SixfoldCheck: AugmentBehavior {
    public static let id: AugmentID = "sixfoldCheck"
    public static let counterKey = "checks"
    public var definition = AugmentDefinition(
        id: SixfoldCheck.id, name: "Sixfold Check", tier: .prismatic, archetype: .alternateWinCondition,
        summary: "Delivering 6 total checks to the enemy King instantly wins the match.",
        badgeIcon: "pips", params: ["checksToWin": 6])

    public init() {}

    public var checksToWin: Int { max(1, definition.param("checksToWin", default: 6)) }

    /// Rules 1 and 2 count here, before the board changes at the end of the turn.
    public func endOfTurn(mover: PlayerColor, owner: PlayerColor, state: inout MatchState, engine: ChessEngine) {
        guard !state.rules.isStandard else { return }
        countCheck(mover: mover, owner: owner, state: &state, engine: engine)
    }

    /// Standard endings count the finished turn, after the mate test.
    public func turnSettled(mover: PlayerColor, owner: PlayerColor, state: inout MatchState, engine: ChessEngine) {
        countCheck(mover: mover, owner: owner, state: &state, engine: engine)
    }

    private func countCheck(mover: PlayerColor, owner: PlayerColor, state: inout MatchState, engine: ChessEngine) {
        guard mover == owner, let king = state.position.kingSquare(of: owner.opponent) else { return }
        let checkers = engine.attackers(of: king, by: owner, in: state).count
        guard checkers > 0 else { return }
        let gained = state.rules.sixfoldDoubleCheckCountsOnce ? 1 : checkers
        var total = 0
        state.updateAugment(Self.id, owner: owner) {
            $0.counters[Self.counterKey, default: 0] += gained
            total = $0.counter(Self.counterKey)
        }
        if total >= checksToWin { state.finish(winner: owner, reason: .augmentWin(Self.id)) }
    }

    public func hudCounter(owner: PlayerColor, state: MatchState) -> String? {
        let n = state.owned(Self.id, by: owner)?.counter(Self.counterKey) ?? 0
        return "\(min(n, checksToWin))/\(checksToWin)"
    }

    public func hudProgress(owner: PlayerColor, state: MatchState) -> HUDProgress? {
        let n = state.owned(Self.id, by: owner)?.counter(Self.counterKey) ?? 0
        return HUDProgress(value: min(n, checksToWin), goal: checksToWin)
    }

    public func pieceBadges(owner: PlayerColor, state: MatchState) -> [PieceBadge] {
        // Pip bar shown on the opponent's King.
        guard let k = state.position.kingSquare(of: owner.opponent), let king = state.position[k] else { return [] }
        return [PieceBadge(pieceID: king.id, source: Self.id, icon: definition.badgeIcon, text: hudCounter(owner: owner, state: state))]
    }
}
