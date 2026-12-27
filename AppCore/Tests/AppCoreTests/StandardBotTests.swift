import ChessCore
import Foundation
import XCTest

@testable import AppCore

/// The bots under rules 3: check, checkmate, stalemate and automatic draws.
final class StandardBotTests: XCTestCase {
    private let engine = ChessEngine()
    private let backRankFEN = "6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1"

    private func start(_ fen: String, seed: UInt64 = 1, rules: Int = 3) throws -> MatchState {
        var config = makeConfig(makeSetup(), fen: fen, rules: rules)
        config.seed = MatchSeed(seed)
        return try engine.newMatch(config)
    }

    // MARK: - Whole matches

    /// One match of a bot against itself with drafted cards. Throws at the first illegal action.
    private static func selfPlay(strength: Int, seed: UInt64, maxPlies: Int) throws -> MatchState {
        let engine = ChessEngine()
        let bot = BotPlayer(strength: strength, engine: engine)
        var config = makeConfig(makeSetup(style: .silverRush), drafts: true, maxPlies: maxPlies, rules: 3)
        config.seed = MatchSeed(seed)
        var state = try engine.newMatch(config)
        while !state.isOver {
            let color = try XCTUnwrap(engine.actors(state).first)
            let action = try XCTUnwrap(bot.chooseAction(in: state, for: color), "\(strength) seed \(seed)")
            XCTAssertTrue(engine.legalActions(state, for: color).contains(action), "\(strength) seed \(seed) \(action)")
            try engine.apply(action, by: color, to: &state)
            for c in PlayerColor.allCases { XCTAssertNotNil(state.position.kingSquare(of: c)) }
        }
        return state
    }

    /// Debug builds are slow, so the deeper strengths get fewer turns. BOT_FULL=1 plays 400 for all.
    func testEveryStrengthPlaysWholeMatches() async throws {
        let full = ProcessInfo.processInfo.environment["BOT_FULL"] == "1"
        var reasons: [String: Int] = [:]
        try await withThrowingTaskGroup(of: MatchState.self) { group in
            for (strength, plies) in [(1, 300), (2, 300), (3, 100), (4, 60), (5, 40)] {
                for seed in UInt64(1)...6 {
                    group.addTask {
                        try Self.selfPlay(strength: strength, seed: seed, maxPlies: full ? 400 : plies)
                    }
                }
            }
            for try await state in group {
                reasons["\(try XCTUnwrap(state.outcome?.reason))", default: 0] += 1
                XCTAssertNotEqual(state.outcome?.reason, .kingCaptured)
            }
        }
        print("rules 3 bots: \(reasons.sorted { $0.key < $1.key })")
        XCTAssertGreaterThan(reasons["checkmate"] ?? 0, 0)
    }

    /// The search that judges only what it looks at chooses like the one that lists legal actions and
    /// has the engine check each again.
    func testTheQuickSearchChoosesLikeThePlainOne() async throws {
        let games: UInt64 = ProcessInfo.processInfo.environment["BOT_FULL"] == "1" ? 60 : 8
        let compared = try await withThrowingTaskGroup(of: Int.self) { group in
            for seed in 1...games {
                group.addTask {
                    let engine = ChessEngine()
                    let mover = BotPlayer(strength: 1, engine: engine)
                    var config = makeConfig(makeSetup(style: .silverRush), drafts: true, maxPlies: 90, rules: 3)
                    config.seed = MatchSeed(100 + seed)
                    var state = try engine.newMatch(config)
                    var count = 0
                    while !state.isOver {
                        let color = try XCTUnwrap(engine.actors(state).first)
                        if state.phase == .play, (state.turnsTaken + Int(seed)) % 13 == 0 {
                            for strength in 2...5 {
                                let quick = BotPlayer(strength: strength, engine: engine)
                                var plain = quick
                                plain.searchesThePlainWay = true
                                XCTAssertEqual(quick.chooseAction(in: state, for: color), plain.chooseAction(in: state, for: color),
                                               "strength \(strength) seed \(seed) turn \(state.turnsTaken)")
                                count += 1
                            }
                        }
                        try engine.apply(try XCTUnwrap(mover.chooseAction(in: state, for: color)), by: color, to: &state)
                    }
                    return count
                }
            }
            return try await group.reduce(0, +)
        }
        XCTAssertGreaterThan(compared, 100)
    }

    // MARK: - Mate, stalemate, check

    func testBotsMateInOne() throws {
        let mate = Action.move(Move(from: .named("a1"), to: .named("a8"), motion: .slide))
        for strength in 2...5 {
            for seed in UInt64(1)...5 {
                let state = try start(backRankFEN, seed: seed)
                XCTAssertEqual(BotPlayer(strength: strength, engine: engine).chooseAction(in: state, for: .white), mate,
                               "strength \(strength) seed \(seed)")
            }
        }
    }

    func testABotThatIsAheadAvoidsStalemate() throws {
        let state = try start("7k/8/6K1/8/8/8/8/5Q2 w - - 0 1")
        let draw = Action.move(Move(from: .named("f1"), to: .named("f7"), motion: .slide))
        XCTAssertEqual(try engine.applying(draw, by: .white, to: state).outcome?.reason, .stalemate)
        for strength in 3...5 {
            for salt in UInt64(0)..<5 {
                let bot = BotPlayer(strength: strength, engine: engine)
                XCTAssertNotEqual(bot.chooseAction(in: state, for: .white, salt: salt), draw, "strength \(strength)")
            }
        }
    }

    /// Kings go to and fro until the next King move makes the position occur for the third time.
    private func beforeTheThirdOccurrence(_ fen: String, _ moves: [(String, String)]) throws -> (MatchState, Action) {
        var state = try start(fen)
        for (from, to) in moves + moves.dropLast() {
            let action = try XCTUnwrap(engine.resolveMove(state, from: .named(from), to: .named(to)))
            try engine.apply(action, by: state.sideToMove, to: &state)
        }
        let last = try XCTUnwrap(moves.last)
        let repeats = try XCTUnwrap(engine.resolveMove(state, from: .named(last.0), to: .named(last.1)))
        let drawn = try engine.applying(repeats, by: state.sideToMove, to: state)
        XCTAssertEqual(drawn.outcome?.reason, .threefoldRepetition)
        return (state, repeats)
    }

    func testABotThatIsAheadAvoidsAThirdOccurrence() throws {
        let (state, draw) = try beforeTheThirdOccurrence(
            "6k1/5pp1/7p/8/8/8/5PPP/3Q2K1 b - - 0 1", [("g8", "h8"), ("g1", "h1"), ("h8", "g8"), ("h1", "g1")])
        for strength in 3...5 {
            for salt in UInt64(0)..<5 {
                let bot = BotPlayer(strength: strength, engine: engine)
                XCTAssertNotEqual(bot.chooseAction(in: state, for: .white, salt: salt), draw, "strength \(strength)")
            }
        }
    }

    func testABotThatIsBehindTakesAThirdOccurrence() throws {
        let (state, draw) = try beforeTheThirdOccurrence(
            "6k1/5pp1/7p/8/8/8/5PPP/3Q2K1 w - - 0 1", [("g1", "h1"), ("g8", "h8"), ("h1", "g1"), ("h8", "g8")])
        XCTAssertEqual(BotPlayer(strength: 5, engine: engine).chooseAction(in: state, for: .black), draw)
    }

    func testEveryStrengthAnswersACheck() throws {
        for fen in ["4r1k1/8/8/8/8/3P4/3B1P2/R3K2R w - - 0 1", "4k3/8/8/8/7b/8/3PP1P1/3QKB2 w - - 0 1"] {
            for strength in 1...5 {
                for seed in UInt64(1)...6 {
                    let state = try start(fen, seed: seed)
                    XCTAssertTrue(engine.isInCheck(state, .white))
                    let action = try XCTUnwrap(BotPlayer(strength: strength, engine: engine).chooseAction(in: state, for: .white))
                    let next = try engine.applying(action, by: .white, to: state)
                    XCTAssertFalse(engine.isInCheck(next, .white), "strength \(strength) seed \(seed)")
                }
            }
        }
    }

    func testSameStateAndSaltGiveTheSameAction() throws {
        let state = try start("r1bqkb1r/pppp1ppp/2n2n2/4p3/2B1P3/3P1N2/PPP2PPP/RNBQK2R w KQkq - 0 1")
        for strength in 1...5 {
            for salt in UInt64(0)..<3 {
                let choices = (0..<2).map { _ in
                    BotPlayer(strength: strength, engine: ChessEngine()).chooseAction(in: state, for: .white, salt: salt)
                }
                XCTAssertNotNil(choices[0])
                XCTAssertEqual(choices[0], choices[1], "strength \(strength) salt \(salt)")
            }
        }
    }

    /// A King that can be taken is worth nothing extra, and a check a little.
    func testScoresHaveNoKingCaptureTerms() throws {
        let bot = BotPlayer(strength: 3, engine: engine)
        let quiet = try start("4k3/8/8/8/8/8/3R4/4K3 b - - 0 1")
        let check = try start("4k3/8/8/8/8/8/4R3/3K4 b - - 0 1")
        XCTAssertLessThan(abs(bot.evaluate(check, perspective: .white) - bot.evaluate(quiet, perspective: .white)), 200)
        XCTAssertEqual(bot.evaluate(check, perspective: .white), -bot.evaluate(check, perspective: .black))
    }

    // MARK: - Beginners

    private var beginners: [BotProfile] { BotRoster.all.filter { $0.rating < 900 } }

    func testBeginnersMissAMateLessAsTheRatingRises() throws {
        let theo = try XCTUnwrap(BotRoster.bot(id: "theo"))
        let found = try (beginners + [theo]).map { bot in
            let player = BotPlayer(profile: bot, engine: engine)
            return try (UInt64(1)...100).filter { seed in
                let state = try start(backRankFEN, seed: seed)
                let action = try XCTUnwrap(player.chooseAction(in: state, for: .white))
                return try engine.applying(action, by: .white, to: state).outcome?.reason == .checkmate
            }.count
        }
        print("mate in one found by \((beginners + [theo]).map(\.name)): \(found)")
        XCTAssertEqual(found, found.sorted(), "\(found)")
        XCTAssertEqual(Set(found).count, 4, "\(found)")
        XCTAssertGreaterThan(found[0], 0, "even Pip sees it at times")
        XCTAssertLessThan(found[2], 90, "even Otto misses it at times")
    }

    func testBeginnersAlwaysAnswerACheck() throws {
        for bot in beginners {
            let player = BotPlayer(profile: bot, engine: engine)
            for seed in UInt64(1)...60 {
                let state = try start("4r1k1/8/8/8/8/3P4/3B1P2/R3K2R w - - 0 1", seed: seed)
                let action = try XCTUnwrap(player.chooseAction(in: state, for: .white))
                XCTAssertTrue(engine.legalActions(state, for: .white).contains(action), "\(bot.name) seed \(seed)")
                let next = try engine.applying(action, by: .white, to: state)
                XCTAssertFalse(engine.isInCheck(next, .white), "\(bot.name) seed \(seed)")
            }
        }
    }

    // MARK: - Time

    /// 60 positions from seeded rules 2 matches, half with drafted cards, in which the side that is
    /// not to move is not attacked and the side to move is neither mated nor stalemated.
    private func benchPositions() throws -> [(old: MatchState, new: MatchState)] {
        let bot = BotPlayer(strength: 3, engine: engine)
        var out: [(old: MatchState, new: MatchState)] = []
        for drafts in [false, true] {
            var seed: UInt64 = 0
            let goal = out.count + 30
            while out.count < goal {
                seed += 1
                var config = makeConfig(makeSetup(), drafts: drafts, maxPlies: 80)
                config.seed = MatchSeed(seed)
                var state = try engine.newMatch(config)
                while !state.isOver, out.count < goal {
                    let color = try XCTUnwrap(engine.actors(state).first)
                    if state.phase == .play, state.turnsTaken % 13 == 6, state.kingCaptureBanTurns == 0,
                        !engine.isInCheck(state, color.opponent)
                    {
                        var old = state
                        old.config.rules.maxPlies = nil
                        var new = old
                        new.config.rules = try XCTUnwrap(RuleConfig.forRules(3))
                        if !engine.legalActions(new, for: color).isEmpty { out.append((old, new)) }
                    }
                    try engine.apply(try XCTUnwrap(bot.chooseAction(in: state, for: color)), by: color, to: &state)
                }
            }
        }
        return out
    }

    /// Release only (`BOT_BENCH=1`): the same positions under rules 2 and rules 3, best of three each.
    func testBotTimePerMoveRules2AndRules3() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BOT_BENCH"] == "1", "set BOT_BENCH=1 to measure")
        let positions = try benchPositions()
        func text(_ ms: Double) -> String { String(format: "%.2f", ms) }
        for strength in 1...5 {
            let bot = BotPlayer(strength: strength, engine: engine)
            var times: [[Double]] = [[], []]
            for pair in positions {
                var best = [Double.infinity, .infinity]
                for _ in 0..<3 {
                    for (i, state) in [pair.old, pair.new].enumerated() {
                        let time = ContinuousClock().measure { _ = bot.chooseAction(in: state, for: state.sideToMove) }
                        best[i] = min(best[i], time / .milliseconds(1))
                    }
                }
                for i in 0..<2 { times[i].append(best[i]) }
            }
            for (name, range) in [("all", 0..<60), ("no card", 0..<30), ("cards", 30..<60)] {
                let parts = times.map { Array($0[range]) }
                let average = parts.map { $0.reduce(0, +) / Double($0.count) }
                let median = parts.map { $0.sorted()[$0.count / 2] }
                print("bench strength \(strength) \(name): average \(text(average[0])) -> \(text(average[1])) ms "
                    + "(x\(text(average[1] / average[0]))), median \(text(median[0])) -> \(text(median[1])) ms "
                    + "(x\(text(median[1] / median[0]))), slowest \(text(parts[0].max()!)) -> \(text(parts[1].max()!)) ms")
            }
            // The positions that cost most, for the profile.
            for i in (0..<60).sorted(by: { times[1][$0] > times[1][$1] }).prefix(3) {
                let state = positions[i].new
                let cards = PlayerColor.allCases.map { state[player: $0].augments.map(\.id.rawValue) }
                print("  slow \(text(times[0][i])) -> \(text(times[1][i])) ms: \(state.position.fen) \(cards)")
            }
        }
    }
}
