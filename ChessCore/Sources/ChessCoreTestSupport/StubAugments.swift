// TEST-ONLY augments. They exist to exercise engine plumbing (draft pool sizes, multi-step
// turns, abilities + cooldowns, shields, tiles, seeded acquisition) — they are NOT the real
// Set-1 augments and must never ship in the app catalog.

import ChessCore

/// No-op filler so a tier has enough augments for full drafts (3 offers + 3 rerolls).
public struct StubAugment: AugmentBehavior {
    public var definition: AugmentDefinition
    public init(_ id: String, tier: AugmentTier) {
        definition = AugmentDefinition(
            id: AugmentID(id), name: "Stub \(id)", tier: tier, archetype: .riskReward, summary: "Test filler (no effect).")
    }
}

/// Test multi-step turn: once per match, move two different pawns in one turn; neither step may
/// capture the King (mirrors ruling 13 via `RuleConfig.twinStepCannotCaptureKing`).
public struct StubPawnPair: AugmentBehavior {
    public static let id: AugmentID = "test.pawnPair"
    public var definition = AugmentDefinition(
        id: StubPawnPair.id, name: "Test Pawn Pair", tier: .silver, archetype: .tempoEconomy,
        summary: "TEST: once per match move two different pawns in one turn.")
    public init() {}

    public func onAcquire(owner: PlayerColor, state: inout MatchState, rng: inout DeterministicRNG) {
        state.updateAugment(Self.id, owner: owner) { $0.usesRemaining = 1 }
    }

    public func multiMoveGrants(owner: PlayerColor, state: MatchState) -> [MultiMoveGrant] {
        guard (state.owned(Self.id, by: owner)?.usesRemaining ?? 0) > 0 else { return [] }
        let kc = !state.rules.twinStepCannotCaptureKing
        return [MultiMoveGrant(source: Self.id, steps: 2, pieceKinds: [.pawn], distinctPieces: true, kingCaptureAllowed: [kc, kc])]
    }

    public func afterAction(_ action: Action, mover: PlayerColor, owner: PlayerColor, state: inout MatchState) {
        guard mover == owner, case .multiMove(let mm) = action, mm.source == Self.id else { return }
        state.updateAugment(Self.id, owner: owner) { $0.usesRemaining = max(0, ($0.usesRemaining ?? 0) - 1) }
    }

    public func hudCounter(owner: PlayerColor, state: MatchState) -> String? {
        "\(state.owned(Self.id, by: owner)?.usesRemaining ?? 0) use"
    }
}

/// Test ability with cooldown: spend the turn to swap two orthogonally adjacent friendly
/// non-King, non-Rook pieces (pawns never land on a back rank).
public struct StubAdjacentSwap: AugmentBehavior {
    public static let id: AugmentID = "test.adjacentSwap"
    public var definition = AugmentDefinition(
        id: StubAdjacentSwap.id, name: "Test Adjacent Swap", tier: .gold, archetype: .tempoEconomy,
        summary: "TEST: swap two adjacent friendly pieces; cooldown.", params: ["cooldown": 4])
    public init() {}

    public func abilities(owner: PlayerColor, state: MatchState, engine: ChessEngine) -> [AbilityActivation] {
        guard let owned = state.owned(Self.id, by: owner), owned.cooldown == 0 else { return [] }
        func ok(_ p: Piece, landing: Square) -> Bool {
            if p.kind == .king || p.kind == .rook { return false }
            if p.kind == .pawn, landing.rank == 0 || landing.rank == 7 { return false }
            return true
        }
        var out: [AbilityActivation] = []
        for (sq, p) in state.position.pieces(of: owner) {
            for (df, dr) in [(1, 0), (0, 1)] {
                guard let n = sq.offset(df, dr), let q = state.position[n], q.color == owner else { continue }
                if ok(p, landing: n), ok(q, landing: sq), p.kind != q.kind {
                    out.append(AbilityActivation(source: Self.id, squares: [sq, n]))
                }
            }
        }
        return out
    }

    public func resolveAbility(_ a: AbilityActivation, owner: PlayerColor, state: inout MatchState, engine: ChessEngine) {
        let (x, y) = (a.squares[0], a.squares[1])
        state.swapPieces(x, y, owner: owner, source: Self.id)
        state.updateAugment(Self.id, owner: owner) { $0.cooldown = definition.param("cooldown", default: 4) }
    }
}

/// Test status + seeded acquisition: on acquire, one random own pawn gains a Capture Shield.
public struct StubShieldBearer: AugmentBehavior {
    public static let id: AugmentID = "test.shieldBearer"
    public var definition = AugmentDefinition(
        id: StubShieldBearer.id, name: "Test Shield Bearer", tier: .silver, archetype: .riskReward,
        summary: "TEST: a random pawn gains a 1-hit Capture Shield.")
    public init() {}

    public func onAcquire(owner: PlayerColor, state: inout MatchState, rng: inout DeterministicRNG) {
        let pawns = state.position.pieces(of: owner).filter { $0.piece.kind == .pawn }
        guard let pick = rng.pick(pawns) else { return }
        state.grantShield(pick.square, owner: owner, source: Self.id)
    }
}

/// Test tiles: whenever the owner's Knight leaves a square, it becomes a Ghost for 1 full turn.
public struct StubGhostTrail: AugmentBehavior {
    public static let id: AugmentID = "test.ghostTrail"
    public var definition = AugmentDefinition(
        id: StubGhostTrail.id, name: "Test Ghost Trail", tier: .gold, archetype: .boardControl,
        summary: "TEST: knights leave a 1-turn ghost on their departure square.")
    public init() {}

    public func afterStep(_ event: StepEvent, owner: PlayerColor, state: inout MatchState) {
        guard event.mover == owner, event.pieceKind == .knight, event.landedOn != event.move.from,
            state.position[event.move.from] == nil
        else { return }
        state.placeTile(
            TileState(.ghost, owner: owner, source: Self.id, expiresAtTurn: state.turnsTaken + 2),
            at: event.move.from, owner: owner)
    }
}

/// Test environment phase: every 3rd turn of the owner, a random empty non-corner edge square
/// collapses into a Void for 4 player-turns.
public struct StubVoidCollapse: AugmentBehavior {
    public static let id: AugmentID = "test.voidCollapse"
    public var definition = AugmentDefinition(
        id: StubVoidCollapse.id, name: "Test Void Collapse", tier: .prismatic, archetype: .boardControl,
        summary: "TEST: edge squares periodically collapse into temporary voids.")
    public init() {}

    public func environmentPhase(mover: PlayerColor, owner: PlayerColor, state: inout MatchState, engine: ChessEngine) {
        guard mover == owner, (state.turnsTaken / 2) % 3 == 2 else { return }
        let ep = state.position.enPassant
        let candidates = Square.all.filter {
            $0.isEdge && !$0.isCorner && state.position[$0] == nil && state.tiles[$0.index].kind == .normal && $0 != ep
        }
        var rng = state.eventRNG(for: Self.id, owner: owner)
        guard let sq = rng.pick(candidates) else { return }
        state.placeTile(TileState(.void, source: Self.id, expiresAtTurn: state.turnsTaken + 4), at: sq, owner: owner)
    }
}

public enum TestAugments {
    /// `perTier` no-op fillers per tier, ids "stub.<tier>.<n>".
    public static func fillers(perTier: Int) -> [any AugmentBehavior] {
        AugmentTier.allCases.flatMap { tier in
            (1...max(1, perTier)).map { StubAugment("stub.\(tier.description.lowercased()).\($0)", tier: tier) as any AugmentBehavior }
        }
    }

    public static let probes: [any AugmentBehavior] = [
        StubPawnPair(), StubAdjacentSwap(), StubShieldBearer(), StubGhostTrail(), StubVoidCollapse(),
    ]

    /// Standard catalog + probes + fillers (fuzzing).
    public static func fuzzCatalog(fillersPerTier: Int = 3) -> AugmentCatalog {
        AugmentCatalog.standard.adding(probes + fillers(perTier: fillersPerTier))
    }
}
