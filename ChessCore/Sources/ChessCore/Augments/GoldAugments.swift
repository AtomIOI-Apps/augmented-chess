// Gold cards: Phantom Cavalry (Ghosts behind Knights), Heir Apparent (early promotion),
// Necromancer's Toll (captured pieces return) and Vanguard Swap (two neighbours change places).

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

public struct NecromancersToll: AugmentBehavior {
    public static let id: AugmentID = "necromancersToll"
    /// Captures not yet paid for.
    public static let soulsKey = "souls"
    /// The turn a piece last returned on, plus one.
    private static let paidKey = "paidTurn"
    /// What can return, most valuable first.
    public static let returnable: [PieceKind] = [.rook, .bishop, .knight]
    public var definition = AugmentDefinition(
        id: NecromancersToll.id, name: "Necromancer's Toll", tier: .gold, archetype: .captureTrigger,
        summary: "After every 4 captures, your most valuable captured Rook, Bishop or Knight returns to your back rank.",
        badgeIcon: "arrow.uturn.backward.circle", params: ["captures": 4])

    public init() {}

    public var modifiesMoves: Bool { false }

    private var goal: Int { max(1, definition.param("captures", default: 4)) }

    private func souls(_ owner: PlayerColor, _ state: MatchState) -> Int {
        state.owned(Self.id, by: owner)?.counter(Self.soulsKey) ?? 0
    }

    public func afterStep(_ event: StepEvent, owner: PlayerColor, state: inout MatchState) {
        guard event.mover == owner, event.captured != nil else { return }
        state.updateAugment(Self.id, owner: owner) { $0.counters[Self.soulsKey, default: 0] += 1 }
    }

    /// Runs after all steps of the owner's turn and before the end-of-turn effects. While there is
    /// nothing to return or no room, the payment waits.
    public func afterAction(_ action: Action, mover: PlayerColor, owner: PlayerColor, state: inout MatchState) {
        let turn = state.turnsTaken + 1
        guard mover == owner, souls(owner, state) >= goal,
            state.owned(Self.id, by: owner)?.counter(Self.paidKey) != turn
        else { return }
        // The owner's fallen pieces are in the opponent's list of captures.
        let fallen = state[player: owner.opponent].captured
        for kind in Self.returnable {
            guard let index = fallen.lastIndex(where: { $0.kind == kind }),
                let square = returnSquare(kind, owner: owner, state: state)
            else { continue }
            state[player: owner.opponent].captured.remove(at: index)
            state.summon(kind, owner: owner, at: square, source: Self.id)
            // A returned Rook never castles.
            state.position.clearCastlingRights(touching: square)
            let goal = goal
            state.updateAugment(Self.id, owner: owner) {
                $0.counters[Self.soulsKey, default: 0] -= goal
                $0.counters[Self.paidKey] = turn
            }
            return
        }
    }

    /// An empty home square of the kind (lower file first), else the free back-rank square nearest
    /// the centre, else the same on the 2nd rank.
    private func returnSquare(_ kind: PieceKind, owner: PlayerColor, state: MatchState) -> Square? {
        let back = owner.homeRank
        func free(_ file: Int, _ rank: Int) -> Square? {
            let square = Square(file: file, rank: rank)!
            return state.position[square] == nil && !state.tiles[square.index].blocksMovement ? square : nil
        }
        let home: [Int] = switch kind {
        case .rook: [0, 7]
        case .knight: [1, 6]
        case .bishop: [2, 5]
        default: []
        }
        let centreOut = [3, 4, 2, 5, 1, 6, 0, 7]
        return home.lazy.compactMap { free($0, back) }.first
            ?? centreOut.lazy.compactMap { free($0, back) }.first
            ?? centreOut.lazy.compactMap { free($0, back + owner.pawnDirection) }.first
    }

    public func hudCounter(owner: PlayerColor, state: MatchState) -> String? {
        let n = souls(owner, state)
        return n >= goal ? "Waiting" : "\(n)/\(goal)"
    }

    public func hudProgress(owner: PlayerColor, state: MatchState) -> HUDProgress? {
        HUDProgress(value: min(souls(owner, state), goal), goal: goal)
    }
}

public struct VanguardSwap: AugmentBehavior {
    public static let id: AugmentID = "vanguardSwap"
    public var definition = AugmentDefinition(
        id: VanguardSwap.id, name: "Vanguard Swap", tier: .gold, archetype: .tempoEconomy,
        summary: "Every 4 turns, you can spend your turn swapping two of your pieces that stand side by side (not diagonally).",
        badgeIcon: "arrow.left.arrow.right", params: ["cooldown": 4])

    public init() {}

    public var modifiesMoves: Bool { false }

    /// Each pair once, lower square first, in square order (the neighbour to the right before the
    /// one above).
    public func abilities(owner: PlayerColor, state: MatchState, engine: ChessEngine) -> [AbilityActivation] {
        guard let owned = state.owned(Self.id, by: owner), owned.cooldown == 0 else { return [] }
        func mayStand(_ piece: Piece, on square: Square) -> Bool {
            piece.kind != .pawn || (square.rank != 0 && square.rank != 7)
        }
        var out: [AbilityActivation] = []
        for square in Square.all {
            guard let first = state.position[square], first.color == owner else { continue }
            for (df, dr) in [(1, 0), (0, 1)] {
                guard let other = square.offset(df, dr), let second = state.position[other],
                    second.color == owner, second.kind != first.kind,
                    mayStand(first, on: other), mayStand(second, on: square)
                else { continue }
                // With standard endings the engine judges the whole turn of every ability.
                if state.rules.enforceCheckLegality, !state.rules.isStandard {
                    var after = state
                    after.swapPieces(square, other, owner: owner, source: Self.id)
                    if engine.isInCheck(after, owner) { continue }
                }
                out.append(AbilityActivation(source: Self.id, squares: [square, other]))
            }
        }
        return out
    }

    public func resolveAbility(
        _ activation: AbilityActivation, owner: PlayerColor, state: inout MatchState, engine: ChessEngine
    ) {
        state.swapPieces(activation.squares[0], activation.squares[1], owner: owner, source: Self.id)
        // The end of this turn already takes one off.
        state.updateAugment(Self.id, owner: owner) { $0.cooldown = definition.param("cooldown", default: 4) }
    }

    public func hudCounter(owner: PlayerColor, state: MatchState) -> String? {
        let left = state.owned(Self.id, by: owner)?.cooldown ?? 0
        return left == 0 ? "Ready" : "\(left)"
    }
}
