// The evaluation bar and the move ratings of a review. The phone works them out while the review is
// open, away from the main thread, starting where the player is looking.

import ChessCore
import Foundation
import Observation

public enum MoveRating: String, CaseIterable, Sendable {
    case best, excellent, good, inaccuracy, mistake, blunder
    /// There was nothing else to play.
    case onlyMove

    public var title: String {
        switch self {
        case .best: "Best move"
        case .excellent: "Excellent"
        case .good: "Good"
        case .inaccuracy: "Inaccuracy"
        case .mistake: "Mistake"
        case .blunder: "Blunder"
        case .onlyMove: "Only move"
        }
    }

    /// Worth pointing out what would have been better.
    public var hasBetter: Bool { self == .inaccuracy || self == .mistake || self == .blunder }

    /// By the chance to win that the move gave away: a Pawn matters in an even game, not in one that is
    /// long decided. Scores are centipawns for the mover.
    static func of(best: Int, played: Int) -> MoveRating {
        guard played < best else { return .best }
        let lost = PositionScore.chance(best) - PositionScore.chance(played)
        return switch lost {
        case ..<0.005: .best
        case ..<0.03: .excellent
        case ..<0.08: .good
        case ..<0.14: .inaccuracy
        case ..<0.22: .mistake
        default: .blunder
        }
    }
}

/// Who is ahead, from White's side.
public enum PositionScore: Equatable, Sendable {
    case centipawns(Int)
    /// The winner and in how many turns of theirs.
    case mate(PlayerColor, Int)
    /// nil is a draw.
    case over(PlayerColor?)

    /// White's part of the bar, 0 to 1. While the game goes on both sides keep a sliver.
    public var whiteShare: Double {
        switch self {
        case .centipawns(let score): min(0.95, max(0.05, Self.chance(score)))
        case .mate(let winner, _): winner == .white ? 0.98 : 0.02
        case .over(let winner): winner.map { $0 == .white ? 1 : 0 } ?? 0.5
        }
    }

    public var leader: PlayerColor? {
        switch self {
        case .centipawns(let score): abs(score) < 5 ? nil : score > 0 ? .white : .black
        case .mate(let winner, _): winner
        case .over(let winner): winner
        }
    }

    /// The lead in Pawns, without a sign: the bar shows whose it is.
    public var text: String {
        switch self {
        case .centipawns(let score):
            let tenths = Int((Double(abs(score)) / 10).rounded())
            return "\(tenths / 10).\(tenths % 10)"
        case .mate(_, let turns): return "M\(turns)"
        case .over(let winner): return winner.map { $0 == .white ? "1–0" : "0–1" } ?? "½–½"
        }
    }

    public var spoken: String {
        func name(_ color: PlayerColor) -> String { color == .white ? "White" : "Black" }
        switch self {
        case .centipawns: return leader.map { "\(name($0)) is ahead by \(text)" } ?? "Even"
        case .mate(let winner, let turns): return "\(name(winner)) mates in \(turns)"
        case .over(let winner): return winner.map { "\(name($0)) won" } ?? "Draw"
        }
    }

    /// The chance to win that goes with a lead, 0 to 1.
    static func chance(_ centipawns: Int) -> Double { 1 / (1 + exp(-0.0037 * Double(centipawns))) }

    /// From a search's score for `color`.
    init(_ score: Int, for color: PlayerColor) {
        if MoveJudge.isMate(score) {
            let plies = MoveJudge.mate - abs(score)
            self = .mate(score > 0 ? color : color.opponent, max(1, (plies + 1) / 2))
        } else {
            self = .centipawns(color == .white ? score : -score)
        }
    }
}

@MainActor
@Observable
public final class ReviewAnalysis {
    public struct Mark: Equatable, Sendable {
        public let rating: MoveRating
        /// The better move, for a move that has one.
        public let better: MoveText?

        public var spoken: String { rating.title + (better.map { ". Better was \($0.spoken)" } ?? "") }
    }

    /// What one position adds: its own score and the rating of the move played from it.
    struct Finding: Sendable {
        var score: PositionScore?
        var mark: Mark?
    }

    @ObservationIgnored public let game: ReviewGame
    /// The step the player looks at: its neighbourhood comes first.
    @ObservationIgnored public var focus: Int
    public private(set) var scores: [Int: PositionScore] = [:]
    public private(set) var marks: [Int: Mark] = [:]
    public private(set) var isDone = false

    @ObservationIgnored var judge: MoveJudge
    @ObservationIgnored private var open: Set<Int>
    @ObservationIgnored private var workers: [Task<Void, Never>] = []

    public init(_ game: ReviewGame, focus: Int) {
        self.game = game
        judge = MoveJudge(engine: game.engine)
        self.focus = focus
        open = Set(game.steps.indices)
    }

    /// The last few games, so a review that is opened again has its ratings at once.
    private static var recent: [ReviewAnalysis] = []

    public static func of(_ game: ReviewGame, focus: Int) -> ReviewAnalysis {
        let known = recent.firstIndex { $0.game.record.id == game.record.id && $0.game.steps.count == game.steps.count }
        let analysis = known.map { recent.remove(at: $0) } ?? ReviewAnalysis(game, focus: focus)
        analysis.focus = focus
        recent = Array((recent + [analysis]).suffix(4))
        return analysis
    }

    /// The bar of a step. Until its own score is there it stays where the last known one was.
    public func score(at index: Int) -> PositionScore? {
        scores[index] ?? (0..<max(0, index)).reversed().lazy.compactMap { self.scores[$0] }.first
    }

    /// Goes on where it stopped. Two at a time, so the board stays smooth.
    public func start(workers count: Int = 2) {
        guard workers.isEmpty, !open.isEmpty else { return }
        let game = game, judge = judge
        workers = (0..<count).map { _ in
            Task.detached(priority: .medium) { [weak self] in
                while let index = await self?.take() {
                    let finding = Self.find(index, in: game, judge: judge)
                    await self?.add(finding, at: index)
                }
            }
        }
    }

    public func stop() {
        workers.forEach { $0.cancel() }
        workers = []
    }

    /// The bar of the shown step first, then the rating of its move, then the next one, then the rest.
    private func take() -> Int? {
        guard !Task.isCancelled,
              let next = [focus, focus - 1, focus + 1].first(where: open.contains) ?? open.min() else { return nil }
        open.remove(next)
        return next
    }

    private func add(_ finding: Finding, at index: Int) {
        scores[index] = finding.score
        if let mark = finding.mark { marks[index + 1] = mark }
        isDone = open.isEmpty && scores.count == game.steps.count
    }

    nonisolated static func find(_ index: Int, in game: ReviewGame, judge: MoveJudge) -> Finding {
        let step = game.steps[index]
        if step.kind == .end { return Finding(score: .over(game.record.winner)) }
        let state = game.state(at: index)
        if let outcome = state.outcome { return Finding(score: .over(outcome.winner)) }
        let next = game.steps.indices.contains(index + 1) ? game.steps[index + 1] : nil
        guard let verdict = judge.judge(state, played: next?.action) else { return Finding() }
        var finding = Finding(score: PositionScore(verdict.score, for: state.sideToMove))
        if let played = verdict.played, let action = next?.action {
            let rating: MoveRating = verdict.isForced ? .onlyMove
                : verdict.best == action ? .best : .of(best: verdict.score, played: played)
            finding.mark = Mark(rating: rating, better: rating.hasBetter ? verdict.best.flatMap { text($0, in: state, of: game) } : nil)
        }
        return finding
    }

    private nonisolated static func text(_ action: Action, in state: MatchState, of game: ReviewGame) -> MoveText? {
        let mover = state.sideToMove
        guard let after = try? game.engine.applying(action, by: mover, elapsedMs: 0, to: state) else { return nil }
        return MoveNotation.turn(action, by: mover, before: state, after: after,
                                 isMate: after.outcome?.reason == .checkmate, engine: game.engine)
    }
}

extension MatchRecord {
    /// nil is a draw.
    var winner: PlayerColor? {
        result == .draw ? nil : playedWhite == (result == .win) ? .white : .black
    }
}
