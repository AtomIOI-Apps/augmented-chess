// Augment extension API (spec §4).
//
// Move generation pipeline, per mover:
//   1. Base geometry        — engine: classic pseudo-legal moves. Rays already stop at blocking
//                              tiles (void / ghost) because tier-2 movement overrides are universal.
//   2. Piece modifiers      — `modifyMoves` of the MOVER's augments (add/remove move vectors).
//   3. Board & tile filter  — engine masks landings on void/ghost and own pieces, de-duplicates
//                              classic vs augment moves (classic wins), then `filterMoves` of
//                              EVERY augment in play (both players).
//   4. Resolution/triggers  — engine resolves the step (King Capture → Capture Shield → capture),
//                              then `afterStep`, `afterAction`, `endOfTurn`, `environmentPhase`.
//
// Priority tiers (spec §4): 1 King Capture ends the match immediately (no further hooks run);
// 2 movement overrides (tiles); 3 capture interception (shields); 4 end-of-turn triggers in the
// order active player → defending player → environment; 5 all randomness from MatchSeed streams.
//
// Augments are data (`AugmentDefinition`: tier, text, numeric params, enabled flag) plus a
// stateless behaviour struct. Per-match state lives in `OwnedAugment` (counters, cooldown, uses).

public struct AugmentID: RawRepresentable, Hashable, Sendable, Codable, Comparable,
    ExpressibleByStringLiteral, CustomStringConvertible
{
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ raw: String) { self.rawValue = raw }
    public init(stringLiteral value: String) { self.rawValue = value }
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    public var description: String { rawValue }
    public var stableHash: UInt64 { ChessCore.stableHash(rawValue) }

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public enum AugmentArchetype: String, Hashable, Sendable, Codable {
    case pieceEvolution, boardControl, tempoEconomy, captureTrigger, riskReward, alternateWinCondition
}

/// Data-driven description of an augment. Tweak `params`/`enabled`/text without touching code.
public struct AugmentDefinition: Hashable, Sendable, Codable {
    public var id: AugmentID
    public var name: String
    public var tier: AugmentTier
    public var archetype: AugmentArchetype
    public var summary: String
    /// UI hint, e.g. "chevron.up" — the app maps it to an asset.
    public var badgeIcon: String
    /// Disabled augments are never offered in drafts.
    public var enabled: Bool
    /// Numeric tuning knobs (e.g. "checksToWin": 6).
    public var params: [String: Int]
    /// The card only pays off through a later draft; never offered in the last stage.
    public var requiresLaterDraft: Bool

    public init(
        id: AugmentID, name: String, tier: AugmentTier, archetype: AugmentArchetype, summary: String,
        badgeIcon: String = "", enabled: Bool = true, params: [String: Int] = [:], requiresLaterDraft: Bool = false
    ) {
        self.id = id
        self.name = name
        self.tier = tier
        self.archetype = archetype
        self.summary = summary
        self.badgeIcon = badgeIcon
        self.enabled = enabled
        self.params = params
        self.requiresLaterDraft = requiresLaterDraft
    }

    public func param(_ key: String, default value: Int) -> Int { params[key] ?? value }
}

/// Per-match state of an augment a player owns.
public struct OwnedAugment: Hashable, Sendable, Codable {
    public var id: AugmentID
    /// Draft stage index it was picked in.
    public var stage: Int
    public var counters: [String: Int] = [:]
    /// Turns until the ability is ready. The engine decrements it at the end of each of the
    /// owner's turns (before the owner's end-of-turn hooks).
    public var cooldown: Int = 0
    /// Remaining uses for limited abilities; nil = unlimited / not applicable.
    public var usesRemaining: Int? = nil

    public init(id: AugmentID, stage: Int) {
        self.id = id
        self.stage = stage
    }

    public func counter(_ key: String) -> Int { counters[key] ?? 0 }
}

/// Lets an augment give its owner a multi-step turn (Double Time, Twin Step). The engine
/// enumerates every legal sequence as one `Action.multiMove`.
public struct MultiMoveGrant: Hashable, Sendable {
    public var source: AugmentID
    public var steps: Int
    /// Only these piece kinds may move (nil = any).
    public var pieceKinds: Set<PieceKind>?
    /// Each step must move a different piece.
    public var distinctPieces: Bool
    /// Per step: may this step capture the enemy King? (Rulings 4 and 13.) The post-draft
    /// anti-frustration ban applies on top.
    public var kingCaptureAllowed: [Bool]
    /// If true the owner MUST take the multi-step turn (single moves are not offered unless no
    /// complete sequence exists).
    public var mandatory: Bool

    public init(
        source: AugmentID, steps: Int = 2, pieceKinds: Set<PieceKind>? = nil, distinctPieces: Bool = false,
        kingCaptureAllowed: [Bool]? = nil, mandatory: Bool = false
    ) {
        precondition(steps >= 1)
        self.source = source
        self.steps = steps
        self.pieceKinds = pieceKinds
        self.distinctPieces = distinctPieces
        self.kingCaptureAllowed = kingCaptureAllowed ?? Array(repeating: true, count: steps)
        self.mandatory = mandatory
    }
}

/// What happened in one resolved step. Passed to `afterStep` hooks and recorded for the UI.
public struct StepEvent: Hashable, Sendable, Codable {
    public var mover: PlayerColor
    public var move: Move
    public var pieceID: PieceID
    public var pieceKind: PieceKind
    /// Captured piece (nil if none or if a shield absorbed the capture).
    public var captured: Piece?
    public var capturedOn: Square?
    /// A Capture Shield absorbed the capture (tier 3). `shieldedPiece` is the defender.
    public var shieldAbsorbed: Bool = false
    public var shieldedPiece: PieceID?
    /// Where the moving piece ended up (target, or bounce square).
    public var landedOn: Square

    public init(mover: PlayerColor, move: Move, pieceID: PieceID, pieceKind: PieceKind,
                captured: Piece? = nil, capturedOn: Square? = nil,
                shieldAbsorbed: Bool = false, shieldedPiece: PieceID? = nil, landedOn: Square) {
        self.mover = mover
        self.move = move
        self.pieceID = pieceID
        self.pieceKind = pieceKind
        self.captured = captured
        self.capturedOn = capturedOn
        self.shieldAbsorbed = shieldAbsorbed
        self.shieldedPiece = shieldedPiece
        self.landedOn = landedOn
    }
}

public protocol AugmentBehavior: Sendable {
    var definition: AugmentDefinition { get set }

    /// True if `modifyMoves` can add capturing moves. Attack detection (check legality, Sixfold
    /// Check, "King capturable" warnings) then runs the full pipeline for this owner.
    var modifiesGeometry: Bool { get }

    /// False for augments with no `modifyMoves`, so move generation keeps its no-augment fast path.
    var modifiesMoves: Bool { get }

    /// Piece kinds that cannot capture or check the owner's King.
    var kingImmuneTo: Set<PieceKind> { get }

    /// Called once, after both drafts reveal (White's augment first).
    func onAcquire(owner: PlayerColor, state: inout MatchState, rng: inout DeterministicRNG)

    /// Pipeline stage 2: add/remove moves for one of the owner's pieces.
    /// Use `ChessEngine.ray(...)` helpers so new slides respect blocking tiles.
    func modifyMoves(piece: Piece, at square: Square, owner: PlayerColor, state: MatchState, moves: inout [Move])

    /// Pipeline stage 3: filter `mover`'s candidate moves. Called for every augment in play.
    func filterMoves(mover: PlayerColor, owner: PlayerColor, state: MatchState, moves: inout [Move])

    /// Multi-step turns offered to the owner right now.
    func multiMoveGrants(owner: PlayerColor, state: MatchState) -> [MultiMoveGrant]

    /// Ability activations available to the owner right now (cooldowns/uses are the augment's job).
    func abilities(owner: PlayerColor, state: MatchState, engine: ChessEngine) -> [AbilityActivation]

    /// Resolve an activation returned by `abilities`.
    func resolveAbility(_ activation: AbilityActivation, owner: PlayerColor, state: inout MatchState, engine: ChessEngine)

    /// After each resolved step that did not end the match. Mover's augments run first.
    func afterStep(_ event: StepEvent, owner: PlayerColor, state: inout MatchState)

    /// After a whole action (all steps), before end-of-turn. Mover's augments run first.
    func afterAction(_ action: Action, mover: PlayerColor, owner: PlayerColor, state: inout MatchState)

    /// Tier 4a/4b end-of-turn hooks: active player's augments, then the defender's.
    func endOfTurn(mover: PlayerColor, owner: PlayerColor, state: inout MatchState, engine: ChessEngine)

    /// Tier 4c neutral environment events (e.g. Shattered Board collapse), after all player hooks.
    func environmentPhase(mover: PlayerColor, owner: PlayerColor, state: inout MatchState, engine: ChessEngine)

    /// Standard endings only: the turn is complete, the other player is to move and is neither mated
    /// nor stalemated. For counting finished turns; the board must stay as it is.
    func turnSettled(mover: PlayerColor, owner: PlayerColor, state: inout MatchState, engine: ChessEngine)

    /// UI: squares that show a crack, because they are about to fall.
    func crackedSquares(owner: PlayerColor, state: MatchState) -> [Square]

    /// UI: badges stamped on pieces (any colour).
    func pieceBadges(owner: PlayerColor, state: MatchState) -> [PieceBadge]

    /// UI: counter text on the augment pill (e.g. "3/6").
    func hudCounter(owner: PlayerColor, state: MatchState) -> String?
    /// The counter as numbers, for cards that fill up towards a goal.
    func hudProgress(owner: PlayerColor, state: MatchState) -> HUDProgress?
}

extension AugmentBehavior {
    public var id: AugmentID { definition.id }
    public var modifiesGeometry: Bool { false }
    public var modifiesMoves: Bool { true }
    public var kingImmuneTo: Set<PieceKind> { [] }
    public func onAcquire(owner: PlayerColor, state: inout MatchState, rng: inout DeterministicRNG) {}
    public func modifyMoves(piece: Piece, at square: Square, owner: PlayerColor, state: MatchState, moves: inout [Move]) {}
    public func filterMoves(mover: PlayerColor, owner: PlayerColor, state: MatchState, moves: inout [Move]) {}
    public func multiMoveGrants(owner: PlayerColor, state: MatchState) -> [MultiMoveGrant] { [] }
    public func abilities(owner: PlayerColor, state: MatchState, engine: ChessEngine) -> [AbilityActivation] { [] }
    public func resolveAbility(_ activation: AbilityActivation, owner: PlayerColor, state: inout MatchState, engine: ChessEngine) {}
    public func afterStep(_ event: StepEvent, owner: PlayerColor, state: inout MatchState) {}
    public func afterAction(_ action: Action, mover: PlayerColor, owner: PlayerColor, state: inout MatchState) {}
    public func endOfTurn(mover: PlayerColor, owner: PlayerColor, state: inout MatchState, engine: ChessEngine) {}
    public func environmentPhase(mover: PlayerColor, owner: PlayerColor, state: inout MatchState, engine: ChessEngine) {}
    public func turnSettled(mover: PlayerColor, owner: PlayerColor, state: inout MatchState, engine: ChessEngine) {}
    public func crackedSquares(owner: PlayerColor, state: MatchState) -> [Square] { [] }
    public func pieceBadges(owner: PlayerColor, state: MatchState) -> [PieceBadge] { [] }
    public func hudCounter(owner: PlayerColor, state: MatchState) -> String? { nil }
    public func hudProgress(owner: PlayerColor, state: MatchState) -> HUDProgress? { nil }
}

/// Registry of augment behaviours. The engine holds one; replays must use the same catalog.
public struct AugmentCatalog: Sendable {
    public private(set) var ids: [AugmentID]
    private var table: [AugmentID: any AugmentBehavior]

    public init(_ behaviors: [any AugmentBehavior]) {
        ids = []
        table = [:]
        for b in behaviors {
            precondition(table[b.id] == nil, "duplicate augment id \(b.id)")
            ids.append(b.id)
            table[b.id] = b
        }
    }

    public func behavior(_ id: AugmentID) -> (any AugmentBehavior)? { table[id] }
    public func definition(_ id: AugmentID) -> AugmentDefinition? { table[id]?.definition }
    public var definitions: [AugmentDefinition] { ids.compactMap { table[$0]?.definition } }

    public func adding(_ more: [any AugmentBehavior]) -> AugmentCatalog {
        AugmentCatalog(ids.compactMap { table[$0] } + more)
    }

    /// Data tweak without code changes, e.g. `.updating("sixfoldCheck") { $0.params["checksToWin"] = 4 }`.
    public func updating(_ id: AugmentID, _ body: (inout AugmentDefinition) -> Void) -> AugmentCatalog {
        var copy = self
        guard var b = copy.table[id] else { return self }
        var def = b.definition
        body(&def)
        precondition(def.id == id, "updating must not change the id")
        b.definition = def
        copy.table[id] = b
        return copy
    }

    public func disabling(_ disabled: [AugmentID]) -> AugmentCatalog {
        var c = self
        for id in disabled { c = c.updating(id) { $0.enabled = false } }
        return c
    }

    /// The card list matches under rules number `number` are played and replayed with; nil if this
    /// build cannot play that number. Each list is spelled out and never edited once phones have it:
    /// a new card gets a new number. Draft offers depend on the order.
    public static func forRules(_ number: Int) -> AugmentCatalog? {
        switch number {
        case 1:
            AugmentCatalog([
                ForwardMarch(), FlankGuard(), Sidestep(), Crossover(),
                BountyHunter(), SanctuaryTiles(), QuickCastling(), Reinforcements(),
                TwinStep(),
                KnightlyMajesty(), RicochetBishops(),
                SixfoldCheck(), AscendedMonarch(),
            ])
        case 2:
            AugmentCatalog([
                ForwardMarch(), FlankGuard(), Sidestep(), Crossover(),
                BountyHunter(), SanctuaryTiles(), QuickCastling(), Reinforcements(),
                TwinStep(),
                KnightlyMajesty(), RicochetBishops(),
                SixfoldCheck(), AscendedMonarch(),
                PhantomCavalry(), HeirApparent(), NecromancersToll(), VanguardSwap(),
                Recombobulator(), GlassCannon(), ShatteredBoard(), DoubleTime(),
            ])
        case 3:
            AugmentCatalog([
                ForwardMarch(), FlankGuard(), Sidestep(), Crossover(),
                BountyHunter(), SanctuaryTiles(), QuickCastling(), Reinforcements(),
                TwinStep(),
                KnightlyMajesty(), RicochetBishops(),
                SixfoldCheck(), AscendedMonarch(),
                PhantomCavalry(), HeirApparent(), NecromancersToll(), VanguardSwap(),
                Recombobulator(), GlassCannon(), ShatteredBoard(), DoubleTime(),
            ])
        default:
            nil
        }
    }

    /// The shipping set implemented so far.
    public static let standard = AugmentCatalog([
        ForwardMarch(), FlankGuard(), Sidestep(), Crossover(),
        BountyHunter(), SanctuaryTiles(), QuickCastling(), Reinforcements(),
        TwinStep(),
        KnightlyMajesty(), RicochetBishops(),
        SixfoldCheck(), AscendedMonarch(),
        PhantomCavalry(), HeirApparent(), NecromancersToll(), VanguardSwap(),
        Recombobulator(), GlassCannon(), ShatteredBoard(), DoubleTime(),
    ])
}
