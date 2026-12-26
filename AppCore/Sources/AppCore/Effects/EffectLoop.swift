import ChessCore
import Foundation

/// Everything a card can show, one part after the other and around again, like a looping video.
public struct EffectLoop: Equatable, Sendable {
    public struct Part: Equatable, Sendable, Identifiable {
        public let moment: EffectMoment
        public let title: String
        public let length: Double
        public var id: String { moment.name }
    }

    /// The last frame of every part stands this long.
    public static let rest: Double = 0.6
    /// The lasting look has no end of its own.
    public static let ownedLength: Double = 1.5

    public let card: AugmentID
    public let parts: [Part]

    /// Nil for a card without effects.
    public init?(_ card: AugmentID) {
        guard let effects = EffectRegistry.cards[card] else { return nil }
        self.init(effects)
    }

    init(_ effects: CardEffects) {
        card = effects.id
        var moments = Array(effects.clips.keys)
        if effects.owned != nil, effects.clips[.owned] == nil { moments.append(.owned) }
        parts = moments.sorted { Self.order($0) < Self.order($1) }.map { moment in
            Part(moment: moment, title: Self.title(moment, of: effects.id),
                 length: effects.clips[moment].map { Double($0.length) } ?? Self.ownedLength)
        }
    }

    /// One time around, or one time through the held part.
    public func duration(holding held: EffectMoment? = nil) -> Double {
        shown(held).reduce(0) { $0 + $1.length + Self.rest }
    }

    /// What is on screen at `clock`: the part and its second. A moment this card does not have holds nothing.
    public func position(at clock: Double, holding held: EffectMoment? = nil) -> (part: Part, second: Float)? {
        let shown = shown(held), around = duration(holding: held)
        guard var last = shown.last else { return nil }
        var left = max(0, clock).truncatingRemainder(dividingBy: around)
        for part in shown {
            last = part
            if left < part.length + Self.rest { break }
            left -= part.length + Self.rest
        }
        return (last, Float(min(left, last.length)))
    }

    private func shown(_ held: EffectMoment?) -> [Part] {
        guard let held, let part = parts.first(where: { $0.moment == held }) else { return parts }
        return [part]
    }

    // MARK: Order and words

    /// The extras in the order they happen in a match, with their titles. A new extra needs a line here.
    private static let extras: [(name: String, title: String)] = [
        ("waiting", "Waiting for room"),
        ("late", "Late arrival"),
        ("warning", "Squares crack"),
        ("turn", "Second move"),
        ("second", "Second move after a preview"),
        ("turnEcho", "Second move again"),
        ("break", "Shield breaks"),
        ("growing", "Glass grows back"),
        ("regrown", "Glass restored"),
        ("sixth", "Sixth check"),
        ("expire", "Ghost fades"),
        ("lost", "Heir lost"),
    ]
    /// For an extra without a line above; a test keeps it off every card.
    static let unnamed = "Another moment"

    private static func order(_ moment: EffectMoment) -> (Int, String) {
        switch moment {
        case .pick: (0, "")
        case .owned: (1, "")
        case .use: (2, "")
        case .extra(let name): (3 + (extras.firstIndex { $0.name == name } ?? extras.count), name)
        case .echo: (4 + extras.count, "")
        }
    }

    private static func title(_ moment: EffectMoment, of card: AugmentID) -> String {
        switch moment {
        case .pick: return "Selected"
        case .owned: return "In play"
        case .use: return "Used"
        case .echo: return "Used again"
        case .extra(let name):
            if card == TwinStepEffects.id, name == "second" { return "Second step" }
            return extras.first { $0.name == name }?.title ?? unnamed
        }
    }
}

/// What a board that only shows a card's loop should do now.
public struct EffectLoopState: Equatable, Sendable {
    public var card: AugmentID
    /// Repeats this part alone; nil goes through all of them.
    public var held: EffectMoment?
    public var isRunning: Bool

    public init(card: AugmentID, held: EffectMoment? = nil, isRunning: Bool = true) {
        (self.card, self.held, self.isRunning) = (card, held, isRunning)
    }
}
