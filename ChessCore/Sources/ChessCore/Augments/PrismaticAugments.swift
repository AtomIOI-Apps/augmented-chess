// Prismatic cards: Recombobulator (Knights and Bishops are rebuilt), Glass Cannon (Knights are
// traded for shields that grow back), Shattered Board (edge squares crack, then fall away) and
// Double Time (every 5th turn may be two moves).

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

/// Every few full turns, four mirrored edge squares fall away for good, after a crack warning.
/// If both players own it there is one schedule, kept by the earlier pick, or White's if picked together.
public struct ShatteredBoard: AugmentBehavior {
    public static let id: AugmentID = "shatteredBoard"
    /// Counter: turn ends since the pick or the last collapse.
    public static let ticksKey = "ticks"
    /// Counter: the cracked group, 1 to 7; 0 for none.
    public static let crackKey = "crack"
    /// Counter: bit mask of the groups that have fallen (bit 0 is group 1).
    public static let fallenKey = "fallen"
    public var definition = AugmentDefinition(
        id: ShatteredBoard.id, name: "Shattered Board", tier: .prismatic, archetype: .boardControl,
        summary: "Every 3 full turns, 4 mirrored edge squares fall away, three times in total. Cracks show them one full turn early.",
        badgeIcon: "square.split.diagonal.2x2", params: ["turns": 3, "warning": 1, "collapses": 3])

    public init() {}

    /// Voids already block through the tiles, so move generation keeps its fast path.
    public var modifiesMoves: Bool { false }

    /// The 28 edge squares as 7 groups, mirrored left-right and top-bottom. Groups 1 to 4 are on the
    /// back ranks (a/h, b/g, c/f, d/e files), groups 5 to 7 on the side files (ranks 2/7, 3/6, 4/5).
    public static func squares(inGroup group: Int) -> [Square] { groups[group - 1] }

    /// Built once: the bot asks for a cracked group in every position it weighs.
    private static let groups: [[Square]] = (1...7).map { group in
        let (file, rank) = group <= 4 ? (group - 1, 0) : (0, group - 4)
        return [(file, rank), (7 - file, rank), (file, 7 - rank), (7 - file, 7 - rank)]
            .map { Square(file: $0.0, rank: $0.1)! }
    }

    /// Whose copy keeps the schedule.
    private static func actingOwner(_ state: MatchState) -> PlayerColor? {
        let white = state.owned(id, by: .white)
        let black = state.owned(id, by: .black)
        if let white, let black { return black.stage < white.stage ? .black : .white }
        return white != nil ? .white : black != nil ? .black : nil
    }

    private var fallTick: Int { 2 * max(1, definition.param("turns", default: 3)) }

    /// One call for each turn end, whoever moved.
    public func environmentPhase(mover: PlayerColor, owner: PlayerColor, state: inout MatchState, engine: ChessEngine) {
        guard Self.actingOwner(state) == owner, let card = state.owned(Self.id, by: owner) else { return }
        var fallen = card.counter(Self.fallenKey)
        let collapses = definition.param("collapses", default: 3)
        guard fallen.nonzeroBitCount < collapses else { return }
        var ticks = card.counter(Self.ticksKey) + 1
        var crack = card.counter(Self.crackKey)
        if crack == 0, ticks >= fallTick - 2 * definition.param("warning", default: 1) {
            var rng = state.eventRNG(for: Self.id, owner: owner)
            if let group = rng.pick((1...7).filter({ fallen & (1 << ($0 - 1)) == 0 })) {
                crack = group
                for square in Self.squares(inGroup: group) {
                    state.report(.tileCracked, owner: owner, source: Self.id, square: square)
                }
            }
        }
        if crack != 0, ticks >= fallTick {
            collapse(Self.squares(inGroup: crack), mover: mover, owner: owner, state: &state, engine: engine)
            fallen |= 1 << (crack - 1)
            crack = 0
            ticks = 0
        }
        // Runs for every turn the bot searches, mostly to count: write only what changed.
        let changedCrack = crack != card.counter(Self.crackKey) || fallen != card.counter(Self.fallenKey)
        state.updateAugment(Self.id, owner: owner) {
            $0.counters[Self.ticksKey] = ticks
            if changedCrack {
                $0.counters[Self.crackKey] = crack
                $0.counters[Self.fallenKey] = fallen
            }
        }
    }

    private func collapse(
        _ squares: [Square], mover: PlayerColor, owner: PlayerColor, state: inout MatchState, engine: ChessEngine
    ) {
        // Shields don't help, and nothing counts as a capture.
        for square in squares {
            guard let piece = state.position[square], piece.kind != .king else { continue }
            state.destroy(at: square, owner: owner, source: Self.id)
        }
        for square in squares {
            state.placeTile(TileState(.void, source: Self.id), at: square, owner: owner)
        }
        var pushed = false
        for color in PlayerColor.allCases {
            guard let from = state.position.kingSquare(of: color), squares.contains(from),
                let to = state.rules.isStandard
                    ? Self.safeRefuge(from: from, color: color, falling: squares, mover: mover, state: state, engine: engine)
                    : Self.refuge(from: from, state: state)
            else { continue }
            state.displaceKing(from: from, to: to, owner: owner, source: Self.id)
            pushed = true
        }
        if let target = state.position.enPassant, squares.contains(target) { state.position.enPassant = nil }
        // This turn end already lowers the ban by one; 2 covers the next player's turn. With standard
        // endings no King can be taken, so there is nothing to ban.
        if pushed, !state.rules.isStandard { state.kingCaptureBanTurns = max(state.kingCaptureBanTurns, 2) }
    }

    /// The nearest free square that is `allowed`: distance, then inner before edge, then straight
    /// before any other direction, then square number.
    private static func refuge(
        from: Square, state: MatchState, where allowed: (Square) -> Bool = { _ in true }
    ) -> Square? {
        func rank(_ to: Square) -> (Int, Int, Int, Int) {
            let files = abs(to.file - from.file)
            let ranks = abs(to.rank - from.rank)
            return (max(files, ranks), to.isEdge ? 1 : 0, files == 0 || ranks == 0 ? 0 : 1, to.index)
        }
        return Square.all
            .filter { state.position[$0] == nil && !state.tiles[$0.index].blocksMovement }
            .sorted { rank($0) < rank($1) }
            .first(where: allowed)
    }

    /// Standard endings: the nearest free square where this King is not attacked once the turn is
    /// over; if there is none, the nearest free square. An enemy King that is still on a falling
    /// square is left out, because it finds its own square afterwards.
    private static func safeRefuge(
        from: Square, color: PlayerColor, falling: [Square], mover: PlayerColor, state: MatchState, engine: ChessEngine
    ) -> Square? {
        var probe = state
        engine.passTurn(from: mover, state: &probe)
        let king = probe.position[from]
        probe.position[from] = nil
        if let other = probe.position.kingSquare(of: color.opponent), falling.contains(other) {
            probe.position[other] = nil
        }
        let safe = refuge(from: from, state: state) { square in
            var placed = probe
            placed.position[square] = king
            return !engine.isInCheck(placed, color)
        }
        return safe ?? refuge(from: from, state: state)
    }

    public func crackedSquares(owner: PlayerColor, state: MatchState) -> [Square] {
        // Only the copy that keeps the schedule ever has a crack.
        guard let group = state.owned(Self.id, by: owner)?.counter(Self.crackKey), group != 0 else { return [] }
        return Self.squares(inGroup: group)
    }

    /// Full turns until the next fall, "Cracking" during the warning, nothing after the last one.
    public func hudCounter(owner: PlayerColor, state: MatchState) -> String? {
        guard state.owned(Self.id, by: owner) != nil, let acting = Self.actingOwner(state),
            let card = state.owned(Self.id, by: acting),
            card.counter(Self.fallenKey).nonzeroBitCount < definition.param("collapses", default: 3)
        else { return nil }
        if card.counter(Self.crackKey) != 0 { return "Cracking" }
        return "\((fallTick - card.counter(Self.ticksKey) + 1) / 2)"
    }
}

/// Prismatic — Every 5th turn of the owner, counted from the pick, may be two moves. The same piece
/// may move twice. Neither move takes the King: a rule holds back the first and a param, off by
/// default, the second. A single move on such a turn still may. A double move that is not used is lost.
public struct DoubleTime: AugmentBehavior {
    public static let id: AugmentID = "doubleTime"
    /// The owner's turns finished since the pick.
    public static let turnsKey = "turns"
    public var definition = AugmentDefinition(
        id: DoubleTime.id, name: "Double Time", tier: .prismatic, archetype: .tempoEconomy,
        summary: "Every 5th turn of yours, you may move twice.",
        badgeIcon: "forward.fill", params: ["every": 5, "secondMoveMayCaptureKing": 0])

    public init() {}

    /// Only adds a longer turn, so move generation keeps its fast path.
    public var modifiesMoves: Bool { false }

    private var every: Int { max(1, definition.param("every", default: 5)) }

    /// The owner's turns since the last double turn, the current one not counted.
    private func waited(_ owner: PlayerColor, _ state: MatchState) -> Int? {
        state.owned(Self.id, by: owner).map { $0.counter(Self.turnsKey) % every }
    }

    public func multiMoveGrants(owner: PlayerColor, state: MatchState) -> [MultiMoveGrant] {
        guard waited(owner, state) == every - 1 else { return [] }
        return [
            MultiMoveGrant(
                source: Self.id, steps: 2,
                kingCaptureAllowed: [
                    !state.rules.doubleTimeFirstMoveCannotCaptureKing,
                    definition.param("secondMoveMayCaptureKing", default: 0) != 0,
                ])
        ]
    }

    /// Every turn counts, whatever was played. An ability that leaves the turn open is not one.
    public func afterAction(_ action: Action, mover: PlayerColor, owner: PlayerColor, state: inout MatchState) {
        guard mover == owner else { return }
        if case .ability(let ability) = action, !ability.endsTurn { return }
        state.updateAugment(Self.id, owner: owner) { $0.counters[Self.turnsKey, default: 0] += 1 }
    }

    public func hudCounter(owner: PlayerColor, state: MatchState) -> String? {
        waited(owner, state).map { $0 == every - 1 ? "Move twice" : "\($0)/\(every)" }
    }

    public func hudProgress(owner: PlayerColor, state: MatchState) -> HUDProgress? {
        waited(owner, state).map { HUDProgress(value: $0, goal: every) }
    }
}
