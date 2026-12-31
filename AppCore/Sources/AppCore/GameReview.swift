// Stepping through a finished game. `ReviewGame` is the game played again from its log, built away
// from the main thread; `GameReview` is where the player is in it and what the board gets.

import ChessCore
import Foundation
import Observation

public struct ReviewGame: Sendable {
    public struct Step: Identifiable, Sendable {
        public enum Kind: Equatable, Sendable {
            case start, move
            /// Two moves in one turn.
            case pair
            case ability
            /// Both cards of a finished draft.
            case draft
            case end
        }

        public let id: Int
        public let kind: Kind
        /// The full turn it belongs to, from 1. A pair counts as one turn.
        public let number: Int
        /// Who played it; nil for the start, a draft and the end.
        public let mover: PlayerColor?
        public let text: MoveText
        let givesCheck: Bool
        /// What was played; nil for the start, a draft and the end.
        var action: Action? = nil
        /// The state after the step, without its log: `ReviewGame.state(at:)` has that.
        let bare: MatchState
        let logCount: Int
    }

    public let record: MatchRecord
    public let setup: MatchSetup
    /// Never empty.
    public let steps: [Step]
    /// The log could not be played to its end: the steps stop there.
    public let isCut: Bool
    let engine: ChessEngine
    private let log: [LogEntry]

    /// Reads and replays a game away from the main thread.
    public static func load(_ file: GameArchive.File, record: MatchRecord) async -> Result<ReviewGame, ReviewProblem> {
        await Task.detached(priority: .userInitiated) {
            do throws(ReviewProblem) {
                return .success(try ReviewGame(file.read(), record: record))
            } catch {
                return .failure(error)
            }
        }.value
    }

    init(_ game: ArchivedGame, record: MatchRecord) throws(ReviewProblem) {
        guard let catalog = AugmentCatalog.forRules(game.rulesNumber), var setup = game.setup.setup else { throw .unknownRules }
        setup.isRemote = game.online == true
        let engine = ChessEngine(catalog: catalog)
        guard var state = try? engine.newMatch(game.config) else { throw .unreadable }

        let isSamePhone = setup.opponentKind == .samePhone
        let me = setup.humanColor
        let names = PlayerColor.allCases.map { color in
            color == me ? (isSamePhone ? setup.playerName : "You") : setup.opponentName
        }
        var steps: [Step] = []
        func add(_ kind: Step.Kind, number: Int, mover: PlayerColor? = nil, text: MoveText, givesCheck: Bool = false,
                 action: Action? = nil) {
            var bare = state
            bare.log = []
            steps.append(Step(id: steps.count, kind: kind, number: number, mover: mover, text: text,
                              givesCheck: givesCheck, action: action, bare: bare, logCount: state.log.count))
        }
        add(.start, number: 1, text: MoveText(text: "Start", spoken: "Start"))

        var isCut = false
        for entry in game.log {
            let before = state
            var played: (color: PlayerColor, action: Action)?
            switch entry {
            case .action(let color, let action, let ms):
                guard (try? engine.apply(action, by: color, elapsedMs: ms, to: &state)) != nil else {
                    isCut = true
                    break
                }
                // A flag fall is logged with the action that was never played.
                if !action.isDraftAction, state.outcome?.reason.isFlagFall != true { played = (color, action) }
            case .timeout(let color):
                isCut = !engine.timeout(color, state: &state)
            }
            if isCut {
                state = before
                break
            }
            let number = before.fullTurnsCompleted + 1
            if let (color, action) = played {
                let kind: Step.Kind = if case .ability = action { .ability } else { state.lastEvents.count > 1 ? .pair : .move }
                add(kind, number: number, mover: color,
                    text: MoveNotation.turn(action, by: color, before: before, after: state,
                                            isMate: state.outcome?.reason == .checkmate && [.checkmate, .sixfoldCheck].contains(record.endReason),
                                            engine: engine),
                    givesCheck: state.outcome == nil && engine.isInCheck(state, color.opponent),
                    action: action)
            } else if state.draftHistory.count > before.draftHistory.count, let draft = state.draftHistory.last {
                add(.draft, number: number,
                    text: MoveNotation.draft(draft, names: names, first: isSamePhone ? .white : me, engine: engine))
            }
        }
        if !isCut { add(.end, number: state.fullTurnsCompleted + 1, text: MoveNotation.end(record)) }

        self.record = record
        self.setup = setup
        self.steps = steps
        self.isCut = isCut
        self.engine = engine
        log = game.log
    }

    /// The match as it was after a step, as the engine had it.
    func state(at index: Int) -> MatchState {
        var state = steps[index].bare
        state.log = Array(log.prefix(steps[index].logCount))
        return state
    }

    /// Whose cards and side come first: the player's own, White on a shared phone.
    public var viewer: PlayerColor { setup.opponentKind == .samePhone ? .white : setup.humanColor }

    public func playerName(for color: PlayerColor) -> String {
        color == setup.humanColor ? setup.playerName : setup.opponentName
    }
}

@MainActor
@Observable
public final class GameReview {
    public typealias Wait = @MainActor (_ milliseconds: Int, _ then: @escaping @MainActor () -> Void) -> Void

    static let stepMs = 1_400
    /// Pairs and drafts have more to show.
    static let longStepMs = 2_400

    @ObservationIgnored public let game: ReviewGame
    /// New for every review, so a board never takes it for the match it showed before.
    @ObservationIgnored public let matchID = UUID()
    public private(set) var index: Int
    /// What the board animates. Its sequence never falls: a board that sees it fall deals the pieces
    /// in again. One more is a move to play, two more a position to take as it is.
    public private(set) var batch: MoveAnimationBatch
    /// The last command jumped: the board sets the position without animation.
    public private(set) var setsPosition = true
    /// The side at the bottom of the board.
    public private(set) var bottom: PlayerColor
    public private(set) var isPlaying = false

    @ObservationIgnored private let wait: Wait
    @ObservationIgnored private var playing = 0
    @ObservationIgnored private var projections: [Int: MatchProjection] = [:]

    /// Opens on the last position, or on `step`.
    public init(_ game: ReviewGame, at step: Int? = nil, wait: @escaping Wait = OnlineSession.sleep) {
        self.game = game
        self.wait = wait
        index = min(max(0, step ?? .max), game.steps.count - 1)
        bottom = game.viewer
        batch = MoveAnimationBatch(sequence: 0, events: [], mover: nil)
    }

    public var step: ReviewGame.Step { game.steps[index] }
    public var isAtStart: Bool { index == 0 }
    public var isAtEnd: Bool { index == game.steps.count - 1 }

    /// The board of the current step. Its `draft` is set while a draft is open: the effects need
    /// that, but a review never shows the draft panel.
    public var projection: MatchProjection {
        if let known = projections[index] { return known }
        var state = game.state(at: index)
        // Records from before the sixth check won over mate keep the board they ended with.
        if game.record.endReason == .sixfoldCheck { state = game.engine.countingSixthCheck(state) }
        let made = game.engine.boardProjection(state, viewer: game.viewer)
        projections[index] = made
        return made
    }

    // MARK: - Commands

    public func first() { go(to: 0) }
    public func last() { go(to: game.steps.count - 1) }
    public func back() { go(to: index - 1) }

    public func forward() {
        stop()
        advance()
    }

    /// A tap in the list. Always a jump, also to the next step.
    public func go(to target: Int) {
        stop()
        jump(to: target)
    }

    public func flip() {
        stop()
        bottom = bottom.opponent
    }

    /// Plays on from here; from the end it starts over.
    public func togglePlay() {
        if isPlaying { return stop() }
        guard game.steps.count > 1 else { return }
        isPlaying = true
        if isAtEnd { jump(to: 0) } else { advance() }
        playOn()
    }

    /// Also for leaving the screen or the app.
    public func stop() {
        playing += 1
        if isPlaying { isPlaying = false }
    }

    private func playOn() {
        guard !isAtEnd else { return stop() }
        playing += 1
        let turn = playing
        wait(step.kind == .pair || step.kind == .draft ? Self.longStepMs : Self.stepMs) { [weak self] in
            guard let self, self.isPlaying, self.playing == turn else { return }
            self.advance()
            self.playOn()
        }
    }

    private func advance() {
        guard !isAtEnd else { return }
        index += 1
        setsPosition = false
        switch step.kind {
        case .move, .pair, .ability:
            // An ability moves pieces without a step: its state has no events.
            batch = MoveAnimationBatch(sequence: batch.sequence + 1, events: step.bare.lastEvents, mover: step.mover,
                                       givesCheck: step.givesCheck)
        case .start, .draft, .end:
            break
        }
    }

    private func jump(to target: Int) {
        guard target != index, game.steps.indices.contains(target) else { return }
        index = target
        setsPosition = true
        batch = MoveAnimationBatch(sequence: batch.sequence + 2, events: [], mover: nil)
    }
}
