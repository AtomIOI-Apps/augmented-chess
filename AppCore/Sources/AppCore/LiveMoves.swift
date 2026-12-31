// The moves of a running match, one line for each, written as the match goes on.

import ChessCore

/// One turn of a running match, or a finished draft.
public struct LiveMove: Identifiable, Equatable, Sendable {
    /// Its place in the match's log, so it never changes.
    public let id: Int
    /// The full turn it belongs to, from 1.
    public let number: Int
    /// Who played it; nil for a draft.
    public let mover: PlayerColor?
    public let text: MoveText

    public var isDraft: Bool { mover == nil }
}

/// One line of the full list: a turn of both players, or a draft.
public struct LiveMoveRow: Identifiable, Equatable, Sendable {
    public let id: Int
    public let number: Int
    public var white: LiveMove?
    public var black: LiveMove?
    public var draft: LiveMove?

    public static func rows(_ moves: [LiveMove]) -> [LiveMoveRow] {
        var rows: [LiveMoveRow] = []
        for move in moves {
            if move.mover == .black, let last = rows.last, last.draft == nil, last.black == nil, last.number == move.number {
                rows[rows.count - 1].black = move
            } else {
                rows.append(LiveMoveRow(id: move.id, number: move.number, white: move.mover == .white ? move : nil,
                                        black: move.mover == .black ? move : nil, draft: move.isDraft ? move : nil))
            }
        }
        return rows
    }
}

struct LiveMoves {
    private(set) var list: [LiveMove] = []
    /// Entries of the log that are already in the list.
    private var read = 0

    /// Follows the match from one state to the next. Anything but one more entry (a match that was
    /// saved, a rejoin) is played again from its log.
    mutating func follow(from old: MatchState, to new: MatchState, names: [String], first: PlayerColor, engine: ChessEngine) {
        guard new.log.count != read || new.log.last != old.log.last else { return }
        if new.log.count == read + 1, old.log.count == read {
            add(from: old, to: new, names: names, first: first, engine: engine)
        } else {
            replay(new, names: names, first: first, engine: engine)
        }
        read = new.log.count
    }

    private mutating func replay(_ match: MatchState, names: [String], first: PlayerColor, engine: ChessEngine) {
        list = []
        guard var state = try? engine.newMatch(match.config) else { return }
        for entry in match.log {
            let before = state
            switch entry {
            case .action(let color, let action, let ms):
                // The rest cannot be shown; what follows live is added again.
                guard (try? engine.apply(action, by: color, elapsedMs: ms, to: &state)) != nil else { return }
            case .timeout(let color):
                guard engine.timeout(color, state: &state) else { return }
            }
            add(from: before, to: state, names: names, first: first, engine: engine)
        }
    }

    private mutating func add(from old: MatchState, to new: MatchState, names: [String], first: PlayerColor, engine: ChessEngine) {
        let id = new.log.count - 1, number = old.fullTurnsCompleted + 1
        // A flag fall is logged with the action that was never played.
        if case .action(let color, let action, _)? = new.log.last, !action.isDraftAction,
           new.outcome?.reason.isFlagFall != true {
            list.append(LiveMove(id: id, number: number, mover: color, text: MoveNotation.turn(
                action, by: color, before: old, after: new, isMate: new.outcome?.reason == .checkmate, engine: engine)))
        } else if new.draftHistory.count > old.draftHistory.count, let draft = new.draftHistory.last {
            var text = MoveNotation.draft(draft, names: names, first: first, engine: engine)
            text.cards = [first, first.opponent].compactMap { draft.picks[$0.rawValue] }
            list.append(LiveMove(id: id, number: number, mover: nil, text: text))
        }
    }
}

extension MatchController {
    /// Everything played so far, oldest first.
    public var moves: [LiveMove] { liveMoves.list }

    /// Turns until both players draft again, the running one included; nil when no draft is left or one is open.
    public var turnsUntilDraft: Int? {
        guard !isFinished, state.draft == nil, let next = nextDraftFullTurn else { return nil }
        let left = next - state.fullTurnsCompleted
        return left > 0 ? left : nil
    }

    func noteMoves(from old: MatchState) {
        // Most changes of the state are not moves.
        guard old.log.count != state.log.count || old.log.last != state.log.last else { return }
        let names = PlayerColor.allCases.map(playerName(for:))
        liveMoves.follow(from: old, to: state, names: names, first: isPassAndPlay ? .white : setup.humanColor, engine: engine)
    }
}

/// How the match says when the next augments come.
public enum AugmentCountdown {
    public static func short(_ turns: Int) -> String { turns == 1 ? "Augments next" : "Augments in \(turns)" }
    /// Behind "Turn 5" in the top bar of a short phone.
    public static func inBar(_ turns: Int) -> String { turns == 1 ? "Draft next" : "Draft in \(turns)" }
    public static func spoken(_ turns: Int) -> String {
        turns == 1 ? "New augments after this turn" : "New augments in \(turns) turns"
    }
}
