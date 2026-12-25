// Prismatic cards: Recombobulator (Knights and Bishops are rebuilt) and Glass Cannon (Knights are
// traded for shields that grow back).

public struct Recombobulator: AugmentBehavior {
    public static let id: AugmentID = "recombobulator"
    public var definition = AugmentDefinition(
        id: Recombobulator.id, name: "Recombobulator", tier: .prismatic, archetype: .riskReward,
        summary: "Each of your Knights and Bishops becomes a Rook, or with luck a Queen (at most one), and you gain a pawn.",
        badgeIcon: "arrow.triangle.2.circlepath", params: ["queenOneIn": 6, "maxQueens": 1])

    public init() {}

    /// Only changes the board once, so move generation keeps its fast path.
    public var modifiesMoves: Bool { false }

    /// Each Knight and Bishop rolls once, in square order, also after the last Queen is given out.
    public func onAcquire(owner: PlayerColor, state: inout MatchState, rng: inout DeterministicRNG) {
        let odds = max(1, definition.param("queenOneIn", default: 6))
        var queensLeft = definition.param("maxQueens", default: 1)
        for square in Square.all {
            guard let piece = state.position[square], piece.color == owner,
                piece.kind == .knight || piece.kind == .bishop
            else { continue }
            let queen = rng.nextInt(below: odds) == 0 && queensLeft > 0
            if queen { queensLeft -= 1 }
            state.transform(at: square, to: queen ? .queen : .rook, owner: owner, source: Self.id)
            // A new Rook never brings a castling right with it.
            state.position.clearCastlingRights(touching: square)
        }
        if let target = state.reinforcementSquare(for: owner) {
            state.summon(.pawn, owner: owner, at: target, source: Self.id)
        }
    }
}

public struct GlassCannon: AugmentBehavior {
    public static let id: AugmentID = "glassCannon"
    /// Status tag of the Rooks and Bishops that were on the board at the pick.
    public static let glassTag = "glass"
    /// Status tag: the owner's turns left until a broken shield is back.
    public static let regrowTag = "regrow"
    public var definition = AugmentDefinition(
        id: GlassCannon.id, name: "Glass Cannon", tier: .prismatic, archetype: .riskReward,
        summary: "Lose your Knights. Each of your Rooks and Bishops gains a shield that grows back after 6 of your turns.",
        badgeIcon: "shield.lefthalf.filled", params: ["regrowTurns": 6])

    public init() {}

    /// Only changes pieces and shields, so move generation keeps its fast path.
    public var modifiesMoves: Bool { false }

    public func onAcquire(owner: PlayerColor, state: inout MatchState, rng: inout DeterministicRNG) {
        for square in Square.all {
            guard let piece = state.position[square], piece.color == owner, piece.kind == .knight else { continue }
            state.destroy(at: square, owner: owner, source: Self.id)
        }
        for square in Square.all {
            guard let piece = state.position[square], piece.color == owner,
                piece.kind == .rook || piece.kind == .bishop
            else { continue }
            state.updateStatus(piece.id) { $0.tags[Self.glassTag] = 1 }
            if state.status(of: piece.id).shield == 0 {
                state.grantShield(square, owner: owner, source: Self.id)
            }
        }
    }

    /// Only the other side's captures break the owner's shields. A second break starts the count anew.
    public func afterStep(_ event: StepEvent, owner: PlayerColor, state: inout MatchState) {
        guard event.mover != owner, event.shieldAbsorbed, let id = event.shieldedPiece else { return }
        let status = state.status(of: id)
        guard status.tags[Self.glassTag] != nil, status.shield == 0 else { return }
        let turns = definition.param("regrowTurns", default: 6)
        state.updateStatus(id) { $0.tags[Self.regrowTag] = turns }
    }

    /// Counts down on the owner's turns. A shield from elsewhere (Sanctuary) stops the count.
    public func endOfTurn(mover: PlayerColor, owner: PlayerColor, state: inout MatchState, engine: ChessEngine) {
        // Runs for every turn the bot searches: stop unless a shield is coming back.
        guard mover == owner, state.statuses.values.contains(where: { $0.tags[Self.regrowTag] != nil })
        else { return }
        for i in 0..<64 {
            guard let piece = state.position.board[i], piece.color == owner,
                let status = state.statuses[piece.id], let left = status.tags[Self.regrowTag]
            else { continue }
            if status.shield > 0 {
                state.updateStatus(piece.id) { $0.tags[Self.regrowTag] = nil }
            } else if left > 1 {
                state.updateStatus(piece.id) { $0.tags[Self.regrowTag] = left - 1 }
            } else {
                state.updateStatus(piece.id) { $0.tags[Self.regrowTag] = nil }
                state.grantShield(Square(index: i), regrown: true, owner: owner, source: Self.id)
            }
        }
    }

    /// Turns left on each broken shield.
    public func pieceBadges(owner: PlayerColor, state: MatchState) -> [PieceBadge] {
        Square.all.compactMap { sq in
            guard let p = state.position[sq], p.color == owner else { return nil }
            let status = state.status(of: p.id)
            guard status.shield == 0, let left = status.tags[Self.regrowTag] else { return nil }
            return PieceBadge(pieceID: p.id, source: Self.id, icon: definition.badgeIcon, text: "\(left)")
        }
    }

    /// Shields up among the glass pieces still on the board, e.g. "3/4".
    public func hudCounter(owner: PlayerColor, state: MatchState) -> String? {
        var up = 0
        var total = 0
        for case let piece? in state.position.board where piece.color == owner {
            let status = state.status(of: piece.id)
            guard status.tags[Self.glassTag] != nil else { continue }
            total += 1
            if status.shield > 0 { up += 1 }
        }
        return total > 0 ? "\(up)/\(total)" : nil
    }
}
