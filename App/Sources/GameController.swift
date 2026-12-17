import ChessCore
import Observation

/// Shell game controller: local pass-and-play over ChessCore (King Capture rules, augment
/// drafts, no clock). Imports only ChessCore + Observation so it also builds on Linux.
/// The full AppCore view models replace this later.
@MainActor
@Observable
final class GameController {
    let engine: ChessEngine
    private(set) var state: MatchState
    private(set) var selected: Square?
    private(set) var hints: [MoveHint] = []
    private(set) var errorText: String?

    init(seed: UInt64, engine: ChessEngine = ChessEngine()) {
        self.engine = engine
        self.state = Self.makeState(engine: engine, seed: seed)
    }

    static func makeConfig(seed: UInt64) -> MatchConfig {
        MatchConfig(seed: MatchSeed(seed), clock: nil)
    }

    private static func makeState(engine: ChessEngine, seed: UInt64) -> MatchState {
        if let s = try? engine.newMatch(makeConfig(seed: seed)) { return s }
        // A fixed, valid config can't fail; classic chess is the last-resort fallback.
        return try! engine.newMatch(.classic())
    }

    // MARK: Read model

    var projection: MatchProjection { engine.projection(state, viewer: drafter ?? .white) }

    /// During a draft, the next player (White first) who still has to pick. Pass-and-play.
    var drafter: PlayerColor? {
        engine.actors(state).first { c in
            engine.projection(state, viewer: c).draft.map { !$0.locked } ?? false
        }
    }

    func draft(for color: PlayerColor) -> DraftView? { engine.projection(state, viewer: color).draft }

    var statusText: String {
        let p = projection
        switch p.phase {
        case .draft:
            return drafter.map { "\(Self.name($0)) picks an augment" } ?? "Drafting…"
        case .over:
            return Self.outcomeText(p.outcome)
        case .play:
            let side = Self.name(p.sideToMove)
            if p.players.first(where: { $0.color == p.sideToMove })?.kingCapturable == true {
                return "\(side) to move. Your King can be captured!"
            }
            return "\(side) to move"
        }
    }

    // MARK: Actions

    func newGame(seed: UInt64) {
        state = Self.makeState(engine: engine, seed: seed)
        clearSelection()
        errorText = nil
    }

    func tap(_ sq: Square) {
        guard projection.phase == .play else { return }
        if selected != nil, let hint = Self.preferredHint(hints.filter { $0.to == sq }) {
            perform(hint.action, by: state.sideToMove)
            clearSelection()
            return
        }
        if let piece = state.position[sq], piece.color == state.sideToMove, sq != selected {
            selected = sq
            hints = engine.moveHints(state, from: sq)
        } else {
            clearSelection()
        }
    }

    func draftPick(slot: Int) {
        guard let c = drafter else { return }
        perform(.draftPick(slot: slot), by: c)
    }

    func draftReroll(slot: Int) {
        guard let c = drafter else { return }
        perform(.draftReroll(slot: slot), by: c)
    }

    private func perform(_ action: Action, by color: PlayerColor) {
        do {
            try engine.apply(action, by: color, to: &state)
            errorText = nil
        } catch {
            errorText = "Move rejected: \(error)"
        }
    }

    private func clearSelection() {
        selected = nil
        hints = []
    }

    // MARK: Helpers

    /// Several hints can share a target square (promotions); the shell auto-queens.
    static func preferredHint(_ hints: [MoveHint]) -> MoveHint? {
        hints.first { $0.promotion == .queen } ?? hints.first { $0.promotion == nil } ?? hints.first
    }

    static func name(_ c: PlayerColor) -> String { c == .white ? "White" : "Black" }

    static func outcomeText(_ o: MatchOutcome?) -> String {
        guard let o else { return "Game over" }
        let who = o.winner.map { "\(name($0)) wins" } ?? "Draw"
        let why: String
        switch o.reason {
        case .kingCaptured: why = "King captured"
        case .checkmate: why = "checkmate"
        case .stalemate: why = "stalemate"
        case .noLegalAction: why = "no legal move"
        case .timeout: why = "time"
        case .maxPlies: why = "move limit"
        case .augmentWin(let id): why = "augment \(id.rawValue)"
        }
        return "\(who) (\(why))"
    }
}
