// Gold cards: Phantom Cavalry (Ghosts behind Knights) and Heir Apparent (early promotion).

public struct PhantomCavalry: AugmentBehavior {
    public static let id: AugmentID = "phantomCavalry"
    public var definition = AugmentDefinition(
        id: PhantomCavalry.id, name: "Phantom Cavalry", tier: .gold, archetype: .boardControl,
        summary: "When your Knight leaves a square, a Ghost blocks that square until your opponent's next turn is over.",
        badgeIcon: "ghost")

    public init() {}

    /// Only places tiles, so move generation keeps its fast path.
    public var modifiesMoves: Bool { false }

    /// Only a `.normal` square gets a Ghost, so a Sanctuary stays. A bounce back to the same
    /// square leaves none.
    public func afterStep(_ event: StepEvent, owner: PlayerColor, state: inout MatchState) {
        let from = event.move.from
        guard event.mover == owner, event.pieceKind == .knight, event.landedOn != from,
            state.position[from] == nil, state.tiles[from.index].kind == .normal
        else { return }
        // `turnsTaken` rises once per turn end: this turn's and the opponent's next.
        state.placeTile(
            TileState(.ghost, owner: owner, source: Self.id, expiresAtTurn: state.turnsTaken + 2),
            at: from, owner: owner)
    }
}

public struct HeirApparent: AugmentBehavior {
    public static let id: AugmentID = "heirApparent"
    public var definition = AugmentDefinition(
        id: HeirApparent.id, name: "Heir Apparent", tier: .gold, archetype: .pieceEvolution,
        summary: "Two of your pawns, chosen at random, become Heirs. An Heir promotes as soon as it moves onto the 6th rank (3rd for Black).",
        badgeIcon: "crown", params: ["heirs": 2, "promotionRank": 6])

    public init() {}

    /// Only rewrites moves in `filterMoves`, which runs for every owned card.
    public var modifiesMoves: Bool { false }

    /// True if `square` is on or beyond the promotion rank, counted from `color`'s own side.
    private func promotes(on square: Square, color: PlayerColor) -> Bool {
        let rank = color == .white ? square.rank : 7 - square.rank
        return rank >= definition.param("promotionRank", default: 6) - 1
    }

    /// Pawns below the promotion rank are chosen first.
    public func onAcquire(owner: PlayerColor, state: inout MatchState, rng: inout DeterministicRNG) {
        let pawns = Square.all.filter { state.position[$0].map { $0.color == owner && $0.kind == .pawn } == true }
        var early = pawns.filter { !promotes(on: $0, color: owner) }
        var late = pawns.filter { promotes(on: $0, color: owner) }
        for _ in 0..<definition.param("heirs", default: 2) {
            let square: Square
            if let pick = rng.pick(early) {
                early.removeAll { $0 == pick }
                square = pick
            } else if let pick = rng.pick(late) {
                late.removeAll { $0 == pick }
                square = pick
            } else {
                return
            }
            state.markHeir(square, owner: owner, source: Self.id)
        }
    }

    /// Moves are rewritten here, after duplicates are gone, so moves added by other cards count
    /// whatever order the cards were picked in.
    public func filterMoves(mover: PlayerColor, owner: PlayerColor, state: MatchState, moves: inout [Move]) {
        guard mover == owner else { return }
        // This runs for every move list the bot builds: find the Heirs once and stop if none is left.
        var heirs: UInt64 = 0
        for i in 0..<64 {
            if let p = state.position.board[i], p.color == owner, p.kind == .pawn, state.status(of: p.id).isHeir {
                heirs |= 1 << i
            }
        }
        guard heirs != 0 else { return }
        let first = definition.param("promotionRank", default: 6) - 1
        func isEarlyPromotion(_ m: Move) -> Bool {
            heirs & (1 << m.from.index) != 0 && m.promotion == nil
                && (owner == .white ? m.to.rank : 7 - m.to.rank) >= first
        }
        guard moves.contains(where: isEarlyPromotion) else { return }
        moves = moves.flatMap { m -> [Move] in
            guard isEarlyPromotion(m) else { return [m] }
            return PieceKind.promotionChoices.map { kind in
                var promoted = m
                promoted.promotion = kind
                promoted.origin = .augment(Self.id)
                return promoted
            }
        }
    }

    public func pieceBadges(owner: PlayerColor, state: MatchState) -> [PieceBadge] {
        Square.all.compactMap { sq in
            guard let p = state.position[sq], p.color == owner, p.kind == .pawn, state.status(of: p.id).isHeir
            else { return nil }
            return PieceBadge(pieceID: p.id, source: Self.id, icon: definition.badgeIcon)
        }
    }
}
