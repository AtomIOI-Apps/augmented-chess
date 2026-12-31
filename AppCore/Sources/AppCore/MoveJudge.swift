// How good a position is and how good a move was, for the review of a finished game. It asks the search
// of the bots, without their mistakes. Games from before checkmate ended a match (rules 1 and 2), which
// that search doesn't know, get a small search of their own.

import ChessCore

public struct MoveJudge: Sendable {
    /// What the search found in one position. Scores are centipawns for the side to move.
    struct Verdict: Sendable, Equatable {
        /// With best play.
        var score: Int
        var best: Action?
        /// After the action that was really played, searched exactly as deep.
        var played: Int?
        /// There was nothing else to play.
        var isForced = false
        var depth: Int
    }

    /// A mate is worth this, less one for each turn it takes.
    static let mate = 100_000
    static func isMate(_ score: Int) -> Bool { abs(score) > mate - 1_000 }

    let engine: ChessEngine
    /// Turns looked at before only captures count.
    var maxDepth = 4
    /// Positions looked at. A search that runs out keeps its last finished depth, so the answer never
    /// depends on how fast the phone is.
    var nodeLimit = 12_000
    /// The same for the bots' search, which is far quicker.
    var botNodes = 150_000
    /// Below the bots' own limit, at which they don't look ahead when there is only one thing to play.
    private static let botDepth = 24
    private let scorer: BotPlayer

    init(engine: ChessEngine) {
        self.engine = engine
        scorer = BotPlayer(strength: 5, engine: engine)
    }

    /// nil if the match is over.
    func judge(_ state: MatchState, played: Action? = nil) -> Verdict? {
        let state = Self.searchState(for: state)
        guard state.outcome == nil else { return nil }
        return askBots(state, played: played) ?? judgeAlone(state, played: played)
    }

    private func askBots(_ state: MatchState, played: Action?) -> Verdict? {
        let search = BotSearch(engine: engine)
        guard let answer = search.answer(in: state, limit: .init(depth: Self.botDepth, nodes: botNodes, seconds: 6)),
              let best = answer.choices.first else { return nil }
        var verdict = Verdict(score: Self.fromBots(best.score), best: best.action, isForced: answer.choices.count == 1,
                              depth: answer.depth)
        guard let played else { return verdict }
        if played == best.action {
            verdict.played = verdict.score
        } else {
            // As deep as the best move was looked at, or the two could not be compared.
            guard let score = search.score(of: played, in: state,
                                           limit: .init(depth: max(1, answer.depth), nodes: botNodes * 2, seconds: 6))
            else { return nil }
            verdict.played = Self.fromBots(score)
            verdict.isForced = false
        }
        return verdict
    }

    /// The bots' search has its own number for a mate.
    static func fromBots(_ score: Int) -> Int {
        guard abs(score) > BotSearch.surelyWon else { return score }
        return score > 0 ? score - BotSearch.mate + mate : score + BotSearch.mate - mate
    }

    func judgeAlone(_ state: MatchState, played: Action? = nil) -> Verdict? {
        let color = state.sideToMove
        var root = ordered(actions(state), in: state).compactMap { action in
            next(action, in: state).map { (action: action, state: $0) }
        }
        guard !root.isEmpty else { return nil }
        let isForced = root.count == 1 && (played == nil || played == root[0].action)
        if let played {
            if let index = root.firstIndex(where: { $0.action == played }) {
                root.insert(root.remove(at: index), at: 0)
            } else if let after = next(played, in: state) {
                // An optional double turn is not on the list.
                root.insert((played, after), at: 0)
            }
        }

        var search = Search(judge: self)
        var found: Verdict?
        for depth in 1...maxDepth {
            var scores: [Int] = []
            var best = -Int.max, bestIndex = 0
            for (index, item) in root.enumerated() {
                // The first move is the played one: a full window gives its exact worth.
                let score = search.value(of: item.state, for: color, depth: depth - 1, ply: 1, alpha: best, beta: Int.max)
                if search.isOut { break }
                scores.append(score)
                if score > best { (best, bestIndex) = (score, index) }
            }
            if search.isOut, found != nil { break }
            guard !scores.isEmpty else { break }
            found = Verdict(score: best, best: root[bestIndex].action, played: played == nil ? nil : scores[0],
                            isForced: isForced, depth: depth)
            if search.isOut || Self.isMate(best) { break }
            // The best so far comes early next time, right behind the played move.
            let front = played == nil ? 0 : 1
            if bestIndex > front { root.insert(root.remove(at: bestIndex), at: front) }
        }
        return found
    }

    /// Without drafts, which would end the search early, and with another seed: nobody could have
    /// known where the next cracks appear.
    static func searchState(for state: MatchState) -> MatchState {
        var out = BotPlayer.searchState(for: state)
        out.log = []
        out.config.draft.stagesAfterFullTurns = []
        if out.draft != nil { out.phase = .play }
        return out
    }

    // MARK: - Moves

    fileprivate func actions(_ state: MatchState) -> [Action] {
        state.rules.isStandard
            ? engine.candidateActions(state, for: state.sideToMove)
            : engine.legalActions(state, for: state.sideToMove, includingOptionalMultiMoves: false)
    }

    fileprivate func next(_ action: Action, in state: MatchState, testingRepetition: Bool = true) -> MatchState? {
        state.rules.isStandard
            ? engine.resultOfCandidate(action, by: state.sideToMove, in: state, testingRepetition: testingRepetition)
            : try? engine.applying(action, by: state.sideToMove, elapsedMs: 0, to: state)
    }

    fileprivate func score(_ state: MatchState, for color: PlayerColor, ply: Int) -> Int {
        if let outcome = state.outcome {
            return outcome.winner.map { $0 == color ? Self.mate - ply : ply - Self.mate } ?? 0
        }
        return scorer.evaluate(state, perspective: color)
    }

    /// Promising moves first. Each is rated once.
    fileprivate func ordered(_ actions: [Action], in state: MatchState) -> [Action] {
        actions.map { (action: $0, worth: worth($0, in: state)) }
            .enumerated()
            .sorted { ($0.element.worth, $1.offset) > ($1.element.worth, $0.offset) }
            .map(\.element.action)
    }

    /// What it takes, less a little for the piece that takes. 0 for a quiet move.
    fileprivate func worth(_ action: Action, in state: MatchState) -> Int {
        let steps: [Move] = switch action {
        case .move(let move): [move]
        case .multiMove(let turn): turn.steps
        case .ability, .draftPick, .draftReroll: []
        }
        return steps.reduce(0) { sum, step in
            var worth = sum + Self.value(step.promotion)
            // A quick castle goes to the square of its own Rook.
            if step.flag == .enPassant {
                worth += 90
            } else if step.flag != .quickCastle, let taken = state.position[step.to], taken.color != state.sideToMove {
                worth += Self.value(taken.kind) * 10 - Self.value(state.position[step.from]?.kind)
            }
            return worth
        }
    }

    private static func value(_ kind: PieceKind?) -> Int {
        switch kind {
        case nil: 0
        case .pawn: 10
        case .knight, .bishop: 32
        case .rook: 50
        case .queen: 90
        case .king: 100
        }
    }
}

private struct Search {
    let judge: MoveJudge
    var nodes = 0
    var isOut: Bool { nodes > judge.nodeLimit }

    init(judge: MoveJudge) { self.judge = judge }

    /// The worth of `state` for `color`, who may or may not be the side to move.
    mutating func value(of state: MatchState, for color: PlayerColor, depth: Int, ply: Int, alpha: Int, beta: Int) -> Int {
        guard state.outcome == nil else { return judge.score(state, for: color, ply: ply) }
        return state.sideToMove == color
            ? best(state, depth: depth, ply: ply, alpha: alpha, beta: beta)
            : -best(state, depth: depth, ply: ply, alpha: -beta, beta: -alpha)
    }

    /// For the side to move.
    private mutating func best(_ state: MatchState, depth: Int, ply: Int, alpha: Int, beta: Int) -> Int {
        nodes += 1
        let color = state.sideToMove
        let quiet = depth <= 0
        var alpha = alpha, best = -Int.max
        if quiet {
            // Whoever does not like the captures may leave them.
            best = judge.score(state, for: color, ply: ply)
            if best >= beta || depth <= -4 { return best }
            alpha = max(alpha, best)
        }
        var actions = judge.actions(state)
        if quiet { actions.removeAll { judge.worth($0, in: state) <= 0 } }
        for action in judge.ordered(actions, in: state) {
            guard !isOut else { break }
            guard let next = judge.next(action, in: state, testingRepetition: !quiet) else { continue }
            let score = value(of: next, for: color, depth: depth - 1, ply: ply + 1, alpha: alpha, beta: beta)
            best = max(best, score)
            alpha = max(alpha, score)
            if alpha >= beta { break }
        }
        return best == -Int.max ? judge.score(state, for: color, ply: ply) : best
    }
}
