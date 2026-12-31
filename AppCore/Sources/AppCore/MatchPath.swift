// A match as a path from left to right: the turns played, the augments drafted on the way, and what
// is still ahead.

import ChessCore

public enum PathProgress: Equatable, Sendable {
    case done, current, ahead
}

/// One section of the path.
public struct PathStop: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A full turn with what each player did in it.
        case turn(number: Int, white: [LiveMove], black: [LiveMove])
        /// Both players draft. `picks` once they have, White's first; `turnsLeft` until they do.
        case draft(tier: AugmentTier?, picks: [AugmentID], turnsLeft: Int)
    }

    public let id: String
    public let kind: Kind
    public let progress: PathProgress
}

public struct MatchPath: Equatable, Sendable {
    /// Turns drawn after the last draft, so the path visibly goes on.
    static let trail = 4
    /// Turns drawn after the running one when no draft is left: enough for the whole width of a phone.
    static let openTrail = 20

    public let stops: [PathStop]
    /// The section to keep in view at the right end: the next draft, or a little ahead of the match.
    public let lookout: String?

    /// `stages`: the full turns after which a draft opens. `drafted`: the cards of those that are over, White's first.
    init(moves: [LiveMove], completed: Int, stages: [Int], tiers: [AugmentTier], drafted: [[AugmentID]], isDrafting: Bool, isFinished: Bool) {
        let current = completed + 1
        let played = Dictionary(grouping: moves.filter { !$0.isDraft }, by: \.number)
        let last = isFinished ? max(completed, played.keys.max() ?? 0)
            : drafted.count < stages.count ? max(current, stages.max() ?? 0) + Self.trail : current + Self.openTrail
        var stops: [PathStop] = [], lookout: String?

        func addDrafts(after turn: Int) {
            for (stage, after) in stages.enumerated() where after == turn {
                let isDone = stage < drafted.count, isOpen = !isDone && isDrafting && stage == drafted.count
                if isFinished, !isDone { continue }
                let tier = tiers.isEmpty ? nil : tiers[min(stage, tiers.count - 1)]
                let stop = PathStop(id: "draft-\(stage)", kind: .draft(tier: tier, picks: isDone ? drafted[stage] : [], turnsLeft: max(0, after - completed)),
                                    progress: isDone ? .done : isOpen ? .current : .ahead)
                stops.append(stop)
                if !isDone, lookout == nil { lookout = stop.id }
            }
        }

        addDrafts(after: 0)
        for number in stride(from: 1, through: last, by: 1) {
            let turn = played[number] ?? []
            let progress: PathProgress = number < current || isFinished ? .done : number == current && !isDrafting ? .current : .ahead
            stops.append(PathStop(id: "turn-\(number)", kind: .turn(number: number, white: turn.filter { $0.mover == .white },
                                                                  black: turn.filter { $0.mover == .black }), progress: progress))
            addDrafts(after: number)
        }
        self.stops = stops
        self.lookout = lookout ?? (isFinished ? stops.last?.id : "turn-\(current + 2)")
    }
}

extension MatchController {
    public var path: MatchPath {
        MatchPath(moves: moves, completed: state.fullTurnsCompleted, stages: state.config.draft.stagesAfterFullTurns,
                  tiers: state.tierPattern,
                  drafted: state.draftHistory.map { draft in [PlayerColor.white, .black].compactMap { draft.picks[$0.rawValue] } },
                  isDrafting: state.draft != nil, isFinished: isFinished)
    }
}

/// What the path says at a draft.
public enum PathCopy {
    /// On the sign at the draft: only its kind.
    public static func sign(_ tier: AugmentTier?) -> String { tier?.description.capitalized ?? "Augment" }

    /// In full, for VoiceOver.
    public static func title(_ tier: AugmentTier?) -> String {
        [tier?.description.capitalized, "Augment"].compactMap { $0 }.joined(separator: " ")
    }

    public static func countdown(_ turns: Int) -> String {
        turns == 0 ? "now" : turns == 1 ? "after this turn" : "in \(turns) turns"
    }

    public static func spoken(_ tier: AugmentTier?, _ turns: Int) -> String {
        "\(title(tier)) \(countdown(turns))"
    }
}
