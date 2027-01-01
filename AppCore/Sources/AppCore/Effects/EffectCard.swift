import ChessCore

/// The moments a card can show.
public enum EffectMoment: Hashable, Sendable {
    /// The card was just picked, and both picks are open.
    case pick
    /// The lasting look while the card is in play.
    case owned
    /// The card did its work.
    case use
    /// The short form of `use`, for repeats and for Calm.
    case echo
    /// Anything else, by the page's id ("break", "late", "waiting", "sixth").
    case extra(String)

    public init(name: String) {
        switch name {
        case "pick": self = .pick
        case "owned": self = .owned
        case "use": self = .use
        case "echo": self = .echo
        default: self = .extra(name)
        }
    }
    /// The short form of a use, or of a later part of it.
    var short: EffectMoment {
        switch self {
        case .use: .echo
        case .extra(let name): .extra(name + "Echo")
        default: self
        }
    }
    public var name: String {
        switch self {
        case .pick: "pick"
        case .owned: "owned"
        case .use: "use"
        case .echo: "echo"
        case .extra(let name): name
        }
    }
}

/// Something that happened and may be shown. Derived by `EffectTracker`, never by a clip.
public struct EffectCue: Equatable, Sendable {
    public var card: AugmentID
    public var moment: EffectMoment
    public var owner: PlayerColor
    /// Index of the move it belongs to; nil for drafts.
    public var step: Int?
    /// The piece it is about, with its way. For "break" this is the attacker.
    public var piece: PieceID?
    public var from: Square?
    public var to: Square?
    /// The other piece: captured, protected, or the king in check. `otherAt` is its square.
    public var other: PieceID?
    public var otherAt: Square?
    /// Squares of the effect (new Sanctuaries, the square a shield held, the other Pawn of a Twin Step).
    public var squares: [Square]
    /// Counter after it happened (captures, checks). Twin Step: 1 or 2 of 2.
    public var progress: HUDProgress?
    /// Recombobulator: what the pieces were, in the order in which they are shown.
    public var changes: [EffectChange] = []
    /// Double Time: the first move of this turn.
    public var first: EffectFirstStep?
    /// Shattered Board: what stood on the squares that fall.
    public var falls: [EffectFall] = []
    /// Glass Cannon: the Knights that were given up. They have left the board.
    public var gone: [EffectChange] = []
    /// Glass Cannon: the pieces this is about, when there are several.
    public var guarded: [PieceID] = []
    /// A pick whose look is one for both players (Shattered Board): the other's look waits for this clip too.
    public var isForBoth = false

    /// A Flank Guard jump that a shield throws back: its clip flies over the friend instead of straight on.
    public var isJump = false

    /// The opening clip of a card, or what stands in for it.
    public var isPick: Bool { step == nil && (moment == .pick || moment == .extra("waiting")) }

    public init(_ card: AugmentID, _ moment: EffectMoment, owner: PlayerColor, step: Int? = nil, piece: PieceID? = nil,
                from: Square? = nil, to: Square? = nil, other: PieceID? = nil, otherAt: Square? = nil,
                squares: [Square] = [], progress: HUDProgress? = nil) {
        (self.card, self.moment, self.owner, self.step, self.piece) = (card, moment, owner, step, piece)
        (self.from, self.to, self.other, self.otherAt, self.squares, self.progress) = (from, to, other, otherAt, squares, progress)
    }
}

/// One moment of a card. `pose` draws everything for the time `t` and moves pieces on the stage;
/// it must be a pure function of its arguments.
public struct EffectClip: Sendable {
    public typealias Pose = @Sendable (inout EffectCanvas, inout EffectStage, EffectCue, Float) -> Void
    public let length: Float
    /// Set it when the clip carries the moving piece itself (a vault, a ricochet): the second the
    /// piece touches down. Sound, haptic and capture fire then, and the usual hop is left out.
    /// Without it the clip starts when the usual hop has landed.
    public let lands: Float?
    /// A carried promotion: the second the new piece may take the Pawn's place. Nil leaves it to the board's own spin.
    public let turns: Float?
    public let pose: Pose

    public init(length: Float, lands: Float? = nil, turns: Float? = nil, pose: @escaping Pose) {
        (self.length, self.lands, self.turns, self.pose) = (length, lands, turns, pose)
    }
}

/// The lasting look of a card in play. `stage.owner` holds it; pieces stand where they are right now.
public struct EffectOwnedLook: Sendable {
    public typealias Draw = @Sendable (inout EffectCanvas, EffectStage, Float) -> Void
    /// It moves by itself, so the board redraws it all the time. Leave false for looks that stand still.
    public let animated: Bool
    public let draw: Draw
    public init(animated: Bool = false, draw: @escaping Draw) { (self.animated, self.draw) = (animated, draw) }
}

/// The demo board of a card: the gallery, frozen moments and tests all use it.
public struct EffectDemo: Sendable {
    public let fen: String
    public let cue: @Sendable (EffectMoment) -> EffectCue
    /// What already lies on the board (tiles, counters).
    public let facts: @Sendable (EffectMoment, inout EffectFacts) -> Void
    /// Gallery pictures: moment and second.
    public let stills: [(EffectMoment, Float)]

    public init(fen: String, stills: [(EffectMoment, Float)], cue: @escaping @Sendable (EffectMoment) -> EffectCue,
                facts: @escaping @Sendable (EffectMoment, inout EffectFacts) -> Void = { _, _ in }) {
        (self.fen, self.stills, self.cue, self.facts) = (fen, stills, cue, facts)
    }
}

/// Everything one card shows.
public struct CardEffects: Sendable {
    public typealias Still = @Sendable (inout EffectCanvas, inout EffectStage, EffectCue, Float) -> Void
    public let id: AugmentID
    public let owned: EffectOwnedLook?
    public let clips: [EffectMoment: EffectClip]
    /// A broken shield whose attacker jumped (`EffectCue.isJump`); always full.
    public let jumped: EffectClip?
    /// Reduce Motion: a still picture over the finished move, at the given strength 0...1.
    public let still: Still?
    /// The projection is always ahead of the board. Puts back what the looks still show until the clip of this cue starts.
    public let before: (@Sendable (inout EffectFacts, EffectCue) -> Void)?
    public let demo: EffectDemo

    public init(id: AugmentID, owned: EffectOwnedLook? = nil, clips: [EffectMoment: EffectClip], jumped: EffectClip? = nil, still: Still? = nil,
                before: (@Sendable (inout EffectFacts, EffectCue) -> Void)? = nil, demo: EffectDemo) {
        (self.id, self.owned, self.clips, self.jumped, self.still, self.before, self.demo) = (id, owned, clips, jumped, still, before, demo)
    }

    /// The clip for a moment; Calm prefers the short form of `use`.
    public func clip(_ moment: EffectMoment, calm: Bool = false) -> EffectClip? {
        calm ? clips[moment.short] ?? clips[moment] : clips[moment]
    }
    public func clip(for cue: EffectCue, calm: Bool = false) -> EffectClip? {
        if cue.isJump, let jumped { return jumped }
        return clip(cue.moment, calm: calm)
    }
}
