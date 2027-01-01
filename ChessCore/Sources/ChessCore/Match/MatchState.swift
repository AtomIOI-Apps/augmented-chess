// Full match state: a plain value. Copy it freely (bots search on copies); mutate it only via
// `ChessEngine.apply` unless you are an augment hook or a test setting up a position.

public enum TileKind: String, Hashable, Sendable, Codable {
    case normal
    /// Impassable: blocks rays and landings; never holds a piece.
    case void
    /// Phantom obstacle: blocks rays and landings, cannot be captured.
    case ghost
    /// Marked square; no movement effect (augments react to it).
    case sanctuary
}

public struct TileState: Hashable, Sendable, Codable {
    public var kind: TileKind
    public var owner: PlayerColor?
    public var source: AugmentID?
    /// Reverts to `.normal` once `turnsTaken >= expiresAtTurn` (checked at end of each turn).
    public var expiresAtTurn: Int?

    public init(_ kind: TileKind = .normal, owner: PlayerColor? = nil, source: AugmentID? = nil, expiresAtTurn: Int? = nil) {
        self.kind = kind
        self.owner = owner
        self.source = source
        self.expiresAtTurn = expiresAtTurn
    }

    public static let normal = TileState()
    public var blocksMovement: Bool { kind == .void || kind == .ghost }
}

public struct PieceStatus: Hashable, Sendable, Codable {
    /// Capture Shield charges: each absorbs one capture.
    public var shield: Int = 0
    /// Heir Apparent marker.
    public var isHeir: Bool = false
    /// Free-form status counters for augments (e.g. "shieldRegen": 6).
    public var tags: [String: Int] = [:]

    public init(shield: Int = 0, isHeir: Bool = false, tags: [String: Int] = [:]) {
        self.shield = shield
        self.isHeir = isHeir
        self.tags = tags
    }

    public var isEmpty: Bool { shield == 0 && !isHeir && tags.isEmpty }
}

public struct PlayerState: Hashable, Sendable, Codable {
    public var augments: [OwnedAugment] = []
    /// Free extra rerolls usable on any slot in a later draft (ruling 15).
    public var bonusRerolls: Int = 0
    /// Remaining clock time; nil when the match is untimed.
    public var clockMs: Int?
    /// Enemy pieces this player has captured, in order.
    public var captured: [Piece] = []

    public init(clockMs: Int?) { self.clockMs = clockMs }

    public func owns(_ id: AugmentID) -> Bool { augments.contains { $0.id == id } }
    public func augment(_ id: AugmentID) -> OwnedAugment? { augments.first { $0.id == id } }
}

public struct DraftSlot: Hashable, Sendable, Codable {
    public var current: AugmentID
    public var rerollsUsed: Int = 0
    public init(current: AugmentID) { self.current = current }
}

public struct PlayerDraft: Hashable, Sendable, Codable {
    public var offers: [DraftSlot]
    /// Pre-shuffled unseen candidates; rerolls draw from the front. Never re-offers a seen augment.
    public var deck: [AugmentID]
    public var seen: [AugmentID]
    /// Hidden until both players lock (simultaneous blind pick).
    public var pick: AugmentID?
    public var locked: Bool
    public var elapsedMs: Int = 0
    public var timedOut: Bool = false
}

public struct DraftState: Hashable, Sendable, Codable {
    public var stage: Int
    public var tier: AugmentTier
    /// Indexed by PlayerColor.rawValue.
    public var players: [PlayerDraft]

    public subscript(_ c: PlayerColor) -> PlayerDraft {
        get { players[c.rawValue] }
        set { players[c.rawValue] = newValue }
    }
}

public struct DraftRecord: Hashable, Sendable, Codable {
    public var stage: Int
    public var tier: AugmentTier
    /// Indexed by PlayerColor.rawValue; nil = nothing picked (empty tier).
    public var picks: [AugmentID?]
    public var afterTurns: Int
}

public enum OutcomeReason: Hashable, Sendable, Codable {
    case kingCaptured
    case checkmate
    case stalemate
    /// Ruling 14: the player to move had no legal action.
    case noLegalAction
    case timeout
    case maxPlies
    case augmentWin(AugmentID)
    // Automatic draws with standard endings (rules 3).
    /// The same position for the third time.
    case threefoldRepetition
    /// 100 player turns without a capture, a Pawn move or a change of pieces.
    case fiftyMoveRule
    /// Neither side can mate any more.
    case insufficientMaterial
    /// Time ran out, but the opponent could not have mated.
    case timeoutInsufficientMaterial

    /// A clock ended the match. If a move was sent with it, that move was not played.
    public var isFlagFall: Bool { self == .timeout || self == .timeoutInsufficientMaterial }
}

public struct MatchOutcome: Hashable, Sendable, Codable {
    /// nil = draw.
    public var winner: PlayerColor?
    public var reason: OutcomeReason
    public init(winner: PlayerColor?, reason: OutcomeReason) {
        self.winner = winner
        self.reason = reason
    }
}

public enum MatchPhase: Hashable, Sendable, Codable {
    case draft(DraftState)
    case play
    case over(MatchOutcome)
}

public enum LogEntry: Hashable, Sendable, Codable {
    case action(PlayerColor, Action, elapsedMs: Int)
    case timeout(PlayerColor)
}

public struct MatchState: Hashable, Sendable, Codable {
    public var config: MatchConfig
    public var position: Position
    public var tiles: [TileState]
    public var statuses: [PieceID: PieceStatus]
    /// Indexed by PlayerColor.rawValue; use `self[player: .white]`.
    public var players: [PlayerState]
    public var phase: MatchPhase
    /// Rolled at match start: the mirrored tier for each draft stage.
    public var tierPattern: [AugmentTier]
    /// Index into `config.draft.stagesAfterFullTurns` of the next draft to open.
    public var nextStageIndex: Int
    public var draftHistory: [DraftRecord]
    /// Player-turns completed (a multi-step turn counts once). Full turns = turnsTaken / 2.
    public var turnsTaken: Int
    /// Player-turns left during which nobody may capture a King (post-draft anti-frustration).
    public var kingCaptureBanTurns: Int
    /// Steps of the most recent action (UI last-move highlight, shield bounce feedback).
    public var lastEvents: [StepEvent]
    /// Storage of `lastEffects`. Optional, and nil rather than empty, so that saved rooms without
    /// the field still decode and equal states stay equal.
    var effects: [GameEffect]? = nil
    /// Keys of the positions since the last change that cannot be undone, the present one last; for
    /// the draw by repetition. nil under rules 1 and 2, and until the next position is added.
    var positionHistory: [UInt64]? = nil
    /// Ordered log; `ChessEngine.replay(config:log:)` rebuilds the identical state from it.
    public var log: [LogEntry]

    public subscript(player c: PlayerColor) -> PlayerState {
        get { players[c.rawValue] }
        set { players[c.rawValue] = newValue }
    }

    public var fullTurnsCompleted: Int { turnsTaken / 2 }
    public var sideToMove: PlayerColor { position.sideToMove }
    public var rules: RuleConfig { config.rules }

    public var isOver: Bool {
        if case .over = phase { return true }
        return false
    }

    public var outcome: MatchOutcome? {
        if case .over(let o) = phase { return o }
        return nil
    }

    public var draft: DraftState? {
        if case .draft(let d) = phase { return d }
        return nil
    }

    public func tile(_ sq: Square) -> TileState { tiles[sq.index] }
    public func status(of id: PieceID) -> PieceStatus { statuses[id] ?? PieceStatus() }

    /// Ends the match unless it is already over (first result wins — priority tier 1).
    public mutating func finish(winner: PlayerColor?, reason: OutcomeReason) {
        guard !isOver else { return }
        phase = .over(MatchOutcome(winner: winner, reason: reason))
    }

    public mutating func updateStatus(_ id: PieceID, _ body: (inout PieceStatus) -> Void) {
        var s = statuses[id] ?? PieceStatus()
        body(&s)
        statuses[id] = s.isEmpty ? nil : s
    }

    public func owned(_ id: AugmentID, by c: PlayerColor) -> OwnedAugment? { self[player: c].augment(id) }

    public mutating func updateAugment(_ id: AugmentID, owner c: PlayerColor, _ body: (inout OwnedAugment) -> Void) {
        guard let i = players[c.rawValue].augments.firstIndex(where: { $0.id == id }) else { return }
        body(&players[c.rawValue].augments[i])
    }

    /// Deterministic stream for an in-play random event of augment `id` this turn.
    public func eventRNG(for id: AugmentID, owner: PlayerColor, salt: Int = 0) -> DeterministicRNG {
        DeterministicRNG(seed: config.seed, purpose: .augmentEvent, turnsTaken * 2 + owner.rawValue, salt, id.stableHash)
    }
}
