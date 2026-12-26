// Every ruling from rule-gaps-v0.1.md is a single switch here. Defaults = proposed rulings.
// Settings marked "(augment)" are consumed by the augment that ruling is about; augments that
// are not implemented yet in ChessCore read them when they land.

/// Online play requires both phones and the referee to share this number. Raise it with every change
/// to how ChessCore behaves or to the augment list (adding, removing or reordering cards).
public let rulesVersion = 2

public enum ShieldBounceRule: String, Hashable, Sendable, Codable {
    /// Ruling 5 (default): sliders stop on the last empty square before the target; steppers and
    /// jumpers (knight, king, pawn, Knightly Majesty L-jump) return to their origin.
    case slidersStopBeforeTarget
    /// Every blocked attacker returns to its origin square.
    case alwaysOrigin
}

public struct RuleConfig: Hashable, Sendable, Codable {
    // MARK: Core rules

    /// Ruling 10. false (default) = pure King Capture: no move is illegal for leaving your King
    /// attacked. true = classic chess legality (used by perft and an optional checkmate room).
    public var enforceCheckLegality: Bool = false

    /// Draw once this many player-turns have been played. nil = unbounded. Fuzz/sim set it so
    /// random games always terminate. A multi-step turn (Double Time, Twin Step) counts as one.
    public var maxPlies: Int? = nil

    /// Ruling 14. true = a player with no legal action on their turn loses (also replaces
    /// stalemate when `enforceCheckLegality`). false = it is a draw (classic stalemate).
    public var stuckPlayerLoses: Bool = true

    /// Ruling 9 (core part). Only used when `enforceCheckLegality == false`: castling needs an empty
    /// path plus unmoved King and Rook, but may start in / pass through attacked squares.
    /// Set false to require classic "not out of, through or into check" even under King Capture.
    public var castlingIgnoresAttackedSquares: Bool = true

    /// §8 anti-frustration + card decision: no King capture during the first full turn after any
    /// draft (both players' first move) = 2 player-turns. 0 disables.
    public var antiFrustrationPlayerTurns: Int = 2

    /// Engine choice (not in rule-gaps): a Capture Shield on a King absorbs a capture like on any
    /// other piece. false = King captures ignore shields (win check outranks interception).
    public var shieldsProtectKing: Bool = true

    /// Ruling 5.
    public var shieldBounce: ShieldBounceRule = .slidersStopBeforeTarget

    /// Ruling 17: draft timer per player per stage (ms). Not user-configurable in the MVP UI.
    public var draftTimeLimitMs: Int = 25_000

    /// Ruling 17: clocks pause during drafts. (Draft actions never touch the clocks while true.)
    public var pauseClocksDuringDraft: Bool = true

    /// Ruling 16: slot auto-picked on draft timeout (0 = slot 1). Deterministic, seed-free.
    public var draftTimeoutPickSlot: Int = 0

    // MARK: Augment-specific rulings

    /// Ruling 3 (Shattered Board, augment): a King on a collapsing square is pushed to the nearest
    /// empty non-void square and never destroyed by the environment.
    public var environmentNeverDestroysKing: Bool = true

    /// Ruling 4 (Double Time, augment): no King capture on move 1 of a double turn
    /// (in addition to the post-draft ban, which always applies).
    public var doubleTimeFirstMoveCannotCaptureKing: Bool = true

    /// Ruling 6 (Recombobulator, augment): Knights/Bishops become Rooks, no Queens; bonus Pawn
    /// spawns on the nearest empty 2nd-rank square, else is lost.
    public var recombobulatorMinorsBecomeRooks: Bool = true

    /// Ruling 7 (Glass Cannon, augment): sacrifice whatever Knights remain (0 allowed); shields still granted.
    public var glassCannonAllowsFewerKnights: Bool = true

    /// Ruling 8 (Necromancer's Toll, augment): with a full back rank summon to the nearest empty
    /// 2nd-rank square, else bank the charge; counter resets after each resurrection.
    public var necromancerOverflowAndBank: Bool = true

    /// Ruling 9 (Quick Castling, augment): the augment's one extra castling works even if the King
    /// or Rook has already moved. False disables the extra castling.
    public var quickCastlingAllowsMovedPieces: Bool = true

    /// Ruling 11 (Double Time, augment): drafts happen after full turns 7/14 regardless; a double
    /// turn landing on a draft turn resolves after the draft.
    public var doubleTimeResolvesAfterDraft: Bool = true

    /// Ruling 12 (Ricochet Bishops, augment): bounce only off a/h files, never through a void or ghost.
    public var ricochetFilesOnlyAndBlockedByTiles: Bool = true

    /// Ruling 13 (Twin Step, augment): neither pawn step may capture the King.
    public var twinStepCannotCaptureKing: Bool = true

    /// Ruling 15 (Bounty Hunter, augment): bonus rerolls are free extra rerolls usable on any slot
    /// in a later stage. The engine's draft honours `PlayerState.bonusRerolls` either way.
    public var bountyRerollsAnySlot: Bool = true

    /// Design decision 2 (Sixfold Check): only real checks count and a double check counts once.
    /// false = each checking piece counts (double check = 2). "Threats" never count.
    public var sixfoldDoubleCheckCountsOnce: Bool = true

    // MARK: Standard endings (rules 3)

    /// true = no turn may leave the own King attacked, and the match ends by checkmate or stalemate;
    /// no King is ever captured. nil or absent = rules 1 and 2. Optional, so older matches decode
    /// and are written byte for byte as before. Read it through `isStandard`.
    public var standardEndings: Bool? = nil

    /// The one switch between rules 1/2 and standard endings.
    public var isStandard: Bool { standardEndings == true }

    /// Ruling with standard endings, kept in this one place: Quick Castling may start in check and
    /// cross attacked squares (it must land safe). false = the same limits as ordinary castling.
    var quickCastlingIgnoresCheck: Bool { true }

    public init() {}

    /// The rules that matches under rules number `number` are played with; nil if this build cannot
    /// play that number.
    public static func forRules(_ number: Int) -> RuleConfig? {
        switch number {
        case 1, 2:
            return RuleConfig()
        case 3:
            var r = RuleConfig()
            r.standardEndings = true
            r.enforceCheckLegality = true
            r.stuckPlayerLoses = false
            r.castlingIgnoresAttackedSquares = false
            r.antiFrustrationPlayerTurns = 0
            r.shieldsProtectKing = false
            return r
        default:
            return nil
        }
    }

    /// The rules new matches use.
    public static var current: RuleConfig { forRules(rulesVersion) ?? RuleConfig() }

    /// Classic chess (perft, checkmate custom room): check legality on, no anti-frustration.
    public static var classic: RuleConfig {
        var r = RuleConfig()
        r.enforceCheckLegality = true
        r.stuckPlayerLoses = false
        r.antiFrustrationPlayerTurns = 0
        return r
    }
}

/// 5+3 rapid by default. Pure data: the host reports elapsed milliseconds with each action.
public struct ClockConfig: Hashable, Sendable, Codable {
    public var initialMs: Int
    public var incrementMs: Int
    public init(initialMs: Int = 300_000, incrementMs: Int = 3_000) {
        self.initialMs = initialMs
        self.incrementMs = incrementMs
    }
    public static let rapid5plus3 = ClockConfig()
}

public enum AugmentTier: Int, Hashable, Sendable, Codable, CaseIterable, Comparable, CustomStringConvertible {
    case silver = 0, gold, prismatic
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    public var description: String {
        switch self {
        case .silver: "Silver"
        case .gold: "Gold"
        case .prismatic: "Prismatic"
        }
    }
}

/// A lobby tier distribution: one tier per draft stage, mirrored for both players.
public struct TierPattern: Hashable, Sendable, Codable {
    public var tiers: [AugmentTier]
    public var weight: Int
    public init(_ tiers: [AugmentTier], weight: Int) {
        self.tiers = tiers
        self.weight = weight
    }
}

public struct DraftConfig: Hashable, Sendable, Codable {
    /// Drafts open after this many *full* turns (0 = before move 1). Spec: 0, 7, 14.
    public var stagesAfterFullTurns: [Int] = [0, 7, 14]
    public var offersPerStage: Int = 3
    public var rerollsPerSlot: Int = 1
    /// Weighted lobby patterns; one is rolled from the seed at match start.
    public var tierPatterns: [TierPattern] = DraftConfig.defaultPatterns

    public init() {}

    public static let defaultPatterns: [TierPattern] = [
        TierPattern([.silver, .silver, .gold], weight: 20),
        TierPattern([.silver, .gold, .gold], weight: 30),
        TierPattern([.silver, .gold, .prismatic], weight: 15),
        TierPattern([.gold, .gold, .prismatic], weight: 20),
        TierPattern([.gold, .prismatic, .prismatic], weight: 10),
        TierPattern([.prismatic, .prismatic, .prismatic], weight: 5),
    ]

    /// No drafts at all (perft, classic tests).
    public static var none: DraftConfig {
        var d = DraftConfig()
        d.stagesAfterFullTurns = []
        return d
    }
}

public struct MatchConfig: Hashable, Sendable, Codable {
    public var seed: MatchSeed
    public var rules: RuleConfig
    public var clock: ClockConfig?
    public var draft: DraftConfig
    /// nil = standard start position.
    public var startFEN: String?
    /// Augments that may be offered, in this order before seeding. nil = every enabled augment in the catalog.
    public var augmentPool: [AugmentID]?

    public init(
        seed: MatchSeed = MatchSeed(0), rules: RuleConfig = RuleConfig(), clock: ClockConfig? = .rapid5plus3,
        draft: DraftConfig = DraftConfig(), startFEN: String? = nil, augmentPool: [AugmentID]? = nil
    ) {
        self.seed = seed
        self.rules = rules
        self.clock = clock
        self.draft = draft
        self.startFEN = startFEN
        self.augmentPool = augmentPool
    }

    /// Classic chess from a FEN: check legality, no drafts, no clock.
    public static func classic(fen: String = Position.startFEN) -> MatchConfig {
        MatchConfig(rules: .classic, clock: nil, draft: .none, startFEN: fen)
    }
}
