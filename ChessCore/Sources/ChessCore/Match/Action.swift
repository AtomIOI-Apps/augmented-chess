// Uniform action space. The UI and the bot both pick from `ChessEngine.legalActions(state, for:)`.

public struct MultiMove: Hashable, Sendable, Codable, CustomStringConvertible {
    /// Augment granting the multi-step turn (Double Time, Twin Step…).
    public var source: AugmentID
    public var steps: [Move]
    public init(source: AugmentID, steps: [Move]) {
        self.source = source
        self.steps = steps
    }
    public var description: String { "\(source.rawValue){" + steps.map(\.description).joined(separator: ",") + "}" }
}

public struct AbilityActivation: Hashable, Sendable, Codable, CustomStringConvertible {
    public var source: AugmentID
    /// Target squares (meaning is up to the augment, e.g. the two squares of a Vanguard Swap).
    public var squares: [Square]
    /// Spending the activation ends the turn (default) or the player acts again.
    public var endsTurn: Bool
    public init(source: AugmentID, squares: [Square] = [], endsTurn: Bool = true) {
        self.source = source
        self.squares = squares
        self.endsTurn = endsTurn
    }
    public var description: String { "\(source.rawValue)(" + squares.map(\.name).joined(separator: ",") + ")" }
}

public enum Action: Hashable, Sendable, Codable, CustomStringConvertible {
    /// A normal one-step turn.
    case move(Move)
    /// Several steps in one turn (double turn, Twin Step).
    case multiMove(MultiMove)
    /// Manual augment ability (Vanguard Swap, Twin Step activation…).
    case ability(AbilityActivation)
    /// Draft: reroll one offer slot.
    case draftReroll(slot: Int)
    /// Draft: lock in one offer slot (hidden until both players lock).
    case draftPick(slot: Int)

    public var isDraftAction: Bool {
        switch self {
        case .draftPick, .draftReroll: true
        default: false
        }
    }

    /// Steps this action moves pieces with (empty for abilities/draft).
    public var steps: [Move] {
        switch self {
        case .move(let m): [m]
        case .multiMove(let mm): mm.steps
        default: []
        }
    }

    public var description: String {
        switch self {
        case .move(let m): m.description
        case .multiMove(let mm): mm.description
        case .ability(let a): a.description
        case .draftReroll(let s): "reroll(\(s + 1))"
        case .draftPick(let s): "pick(\(s + 1))"
        }
    }
}

public enum ActionError: Error, Hashable, Sendable {
    case gameOver
    case notYourTurn
    case wrongPhase
    case illegal(Action)
    case badConfig(String)
    /// A logged timeout had no effect on replay (log doesn't match the config/catalog).
    case invalidTimeout(PlayerColor)
}
