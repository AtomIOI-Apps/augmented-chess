import Foundation
import XCTest
import ChessCore
@testable import AppCore

/// Seeded matches between roster bots: the long ladder run (off by default) and its fast check.
final class BotLadderTests: XCTestCase {
    /// Positions where no King is attacked, so the choice comes from the search and its noise.
    private static let quietFENs = [
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        "r1bqkb1r/pppp1ppp/2n2n2/4p3/2B1P3/3P1N2/PPP2PPP/RNBQK2R w KQkq - 0 1",
        "r2q1rk1/ppp2ppp/2npbn2/4p3/4P3/2NPBN2/PPP2PPP/R2Q1RK1 w - - 0 1",
        "4r1k1/pp3ppp/2p5/8/8/2P5/PP3PPP/4R1K1 w - - 0 1",
    ]

    /// One word per seed: the move chosen in each of the quiet positions.
    private func quietChoices(_ bot: BotPlayer, seeds: Int = 6) throws -> [String] {
        try (1...UInt64(seeds)).map { seed in
            try Self.quietFENs.map { fen in
                var config = makeConfig(makeSetup(), fen: fen)
                config.seed = MatchSeed(seed)
                let state = try bot.engine.newMatch(config)
                guard case .move(let move) = bot.chooseAction(in: state, for: .white) else { return "?" }
                return "\(move.from)\(move.to)"
            }.joined(separator: " ")
        }
    }

    /// The choices of the five strengths in matches with the older endings. A rule or evaluation change
    /// can move them: record them again (BOT_RECORD=1) from a build that has only that change.
    func testOlderMatchesArePlayedAsBefore() throws {
        let recorded: [Int: [String]] = [
            1: ["b2b4 b1c3 d1d2 e1e8", "d2d3 c4f7 e3a7 e1e8", "c2c4 f3e5 f3e5 e1e8",
                "g1h3 f3e5 f3e5 e1e8", "d2d4 f3e5 f3e5 e1e8", "h2h4 f3e5 f3e5 e1e8"],
            2: ["h2h4 c4f7 f3e5 e1e8", "g2g3 f3e5 f3e5 e1e8", "g1f3 f3e5 f3e5 e1e8"],
            3: ["g1f3 c4f7 b2b4 e1e8", "g1f3 c4f7 d3d4 e1e8"],
            4: ["b1c3 c4f7 e3g5 e1e8"],
            5: ["b1c3 c4f7 e3g5 e1e8"],
        ]
        for (strength, choices) in recorded {
            XCTAssertEqual(try quietChoices(BotPlayer(strength: strength), seeds: choices.count), choices,
                           "strength \(strength)")
        }
        for bot in BotRoster.all where bot.rating >= 900 {
            XCTAssertEqual([bot.skill.overlooksCapture, bot.skill.overlooksWin, bot.skill.aimlessMove], [0, 0, 0],
                           "\(bot.name) has no beginner settings")
        }
    }

    // MARK: - Beginners

    private var beginners: [BotProfile] { BotRoster.all.filter { $0.rating < 900 } }

    /// How often in 100 seeds the bot plays a move to `target`.
    private func hits(_ bot: BotProfile, fen: String, target: Square) throws -> Int {
        let player = BotPlayer(profile: bot)
        return try (UInt64(1)...100).filter { seed in
            var config = makeConfig(makeSetup(), fen: fen)
            config.seed = MatchSeed(seed)
            let action = player.chooseAction(in: try player.engine.newMatch(config), for: .white)
            guard case .move(let move) = action else { return false }
            return move.to == target
        }.count
    }

    func testBeginnersMissLessAsTheRatingRises() throws {
        XCTAssertEqual(beginners.map(\.id), ["pip", "nell", "otto"])
        let theo = try XCTUnwrap(BotRoster.bot(id: "theo"))
        let queen = try (beginners + [theo]).map {
            try hits($0, fen: "4k3/8/8/3q4/8/8/8/3RK3 w - - 0 1", target: .named("d5"))
        }
        let win = try (beginners + [theo]).map { try hits($0, fen: kingCaptureFEN, target: .named("e8")) }
        for taken in [queen, win] {
            XCTAssertEqual(taken, taken.sorted(), "\(taken)")
            XCTAssertEqual(Set(taken).count, 4, "\(taken)")
            XCTAssertGreaterThan(taken[0], 0, "even Pip sees it at times")
            XCTAssertLessThan(taken[2], 90, "even Otto misses it at times")
            XCTAssertEqual(taken[3], 100)
        }
    }

    func testBeginnersOverlookMoreThanTheyMoveAtRandom() {
        for bot in beginners {
            XCTAssertGreaterThan(bot.skill.overlooksCapture, 4 * bot.skill.aimlessMove, bot.name)
        }
    }

    /// Beginner mistakes never leave the King to be taken, so they don't depend on King capture.
    func testBeginnersAlwaysAnswerACheck() throws {
        for bot in beginners {
            let player = BotPlayer(profile: bot)
            for seed in UInt64(1)...60 {
                var config = makeConfig(makeSetup(), fen: "4r1k1/8/8/8/8/3P4/3B1P2/R3K2R w - - 0 1")
                config.seed = MatchSeed(seed)
                let state = try player.engine.newMatch(config)
                XCTAssertTrue(player.engine.isInCheck(state, .white))
                let action = try XCTUnwrap(player.chooseAction(in: state, for: .white))
                let next = try player.engine.applying(action, by: .white, to: state)
                XCTAssertFalse(player.engine.isInCheck(next, .white), "\(bot.name) seed \(seed)")
            }
        }
    }

    /// The fast form of `testLadder`: wide gaps, few games, with cards.
    func testTheoBeatsPipAndLosesToMarcus() async throws {
        let theo = BotPlayer(profile: try XCTUnwrap(BotRoster.bot(id: "theo")))
        let marcus = BotPlayer(profile: try XCTUnwrap(BotRoster.bot(id: "marcus")))
        for (high, low) in [(theo, BotPlayer(profile: BotRoster.lowest)), (marcus, theo)] {
            let score = try await Self.match(high, low, seeds: 1...8, drafts: true, maxPlies: 160, rules: 3)
            XCTAssertGreaterThan(score.wins, score.losses + 2, "\(score)")
        }
    }

    // MARK: - Matches

    struct Score: Sendable {
        var wins = 0, draws = 0, losses = 0, plies = 0
        /// Per side: turns that left a piece to be taken, and turns that let such a piece go.
        var turns = [0, 0], hung = [0, 0], missed = [0, 0]
        var games: Int { wins + draws + losses }
        var percent: Double { 100 * (Double(wins) + Double(draws) / 2) / Double(max(1, games)) }

        static func + (a: Score, b: Score) -> Score {
            Score(wins: a.wins + b.wins, draws: a.draws + b.draws, losses: a.losses + b.losses,
                  plies: a.plies + b.plies, turns: zip(a.turns, b.turns).map(+),
                  hung: zip(a.hung, b.hung).map(+), missed: zip(a.missed, b.missed).map(+))
        }
    }

    /// Pieces of `color` (Knight or better) the other side could take for a gain.
    private static func loose(_ state: MatchState, _ color: PlayerColor, _ engine: ChessEngine) -> Int {
        let values: [PieceKind: Int] = [.pawn: 1, .knight: 3, .bishop: 3, .rook: 5, .queen: 9, .king: 100]
        return state.position.pieces(of: color).filter { item in
            guard let value = values[item.piece.kind], value >= 3, value < 100 else { return false }
            let attackers = engine.attackers(of: item.square, by: color.opponent, in: state)
            guard let cheapest = attackers.compactMap({ state.position[$0].flatMap { values[$0.kind] } }).min()
            else { return false }
            return cheapest < value || engine.attackers(of: item.square, by: color, in: state).isEmpty
        }.count
    }

    /// One seeded match; `a` has White on odd seeds.
    private static func play(_ a: BotPlayer, _ b: BotPlayer, seed: UInt64, drafts: Bool, maxPlies: Int,
                             blunders: Bool, rules: Int) throws -> Score {
        let engine = a.engine
        let white = seed % 2 == 1
        var config = makeConfig(makeSetup(style: .silverRush), drafts: drafts, maxPlies: maxPlies, rules: rules)
        config.seed = MatchSeed(seed)
        var state = try engine.newMatch(config)
        var score = Score()
        while !state.isOver {
            guard let color = engine.actors(state).first else { break }
            let isA = (color == .white) == white
            guard let action = (isA ? a : b).chooseAction(in: state, for: color) else { break }
            let playing = state.phase == .play
            let before = blunders && playing ? loose(state, color.opponent, engine) : 0
            let captured = state[player: color].captured.count
            try engine.apply(action, by: color, to: &state)
            guard blunders, playing else { continue }
            let side = isA ? 0 : 1
            score.turns[side] += 1
            if loose(state, color, engine) > 0 { score.hung[side] += 1 }
            if before > 0, state[player: color].captured.count == captured { score.missed[side] += 1 }
        }
        score.plies = state.turnsTaken
        switch state.outcome?.winner {
        case nil: score.draws = 1
        case let winner?: if (winner == .white) == white { score.wins = 1 } else { score.losses = 1 }
        }
        return score
    }

    static func match(_ a: BotPlayer, _ b: BotPlayer, seeds: ClosedRange<UInt64>, drafts: Bool,
                              maxPlies: Int, blunders: Bool = false, rules: Int = 2) async throws -> Score {
        try await withThrowingTaskGroup(of: Score.self) { group in
            for seed in seeds {
                group.addTask {
                    try play(a, b, seed: seed, drafts: drafts, maxPlies: maxPlies, blunders: blunders, rules: rules)
                }
            }
            return try await group.reduce(Score(), +)
        }
    }

    func testRecordChoices() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["BOT_RECORD"] == "1", "set BOT_RECORD=1 to print every bot's choices")
        let engine = ChessEngine()
        for strength in 1...5 {
            print("quiet \(strength): \(try quietChoices(BotPlayer(strength: strength, engine: engine)))")
        }
        for id in ["theo", "isla", "bram", "elena", "marcus", "sora", "vivienne", "warden"] {
            let profile = try XCTUnwrap(BotRoster.bot(id: id))
            let bot = BotPlayer(profile: profile, engine: engine)
            var hash: UInt64 = 0xCBF2_9CE4_8422_2325
            var count = 0
            for seed in UInt64(1)...4 {
                var config = makeConfig(makeSetup(style: .silverRush), drafts: true, maxPlies: 60)
                config.seed = MatchSeed(seed)
                var state = try engine.newMatch(config)
                while !state.isOver {
                    let color = try XCTUnwrap(engine.actors(state).first)
                    let action = try XCTUnwrap(bot.chooseAction(in: state, for: color))
                    for byte in "\(action)".utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01B3 }
                    count += 1
                    try engine.apply(action, by: color, to: &state)
                }
            }
            print("digest \(id): \(String(hash, radix: 16)) over \(count) actions")
        }
    }

    /// The long calibration run. BOT_LADDER is the number of games per pair, BOT_LADDER_OUT the file
    /// that gets one line per pair as it ends. BOT_LADDER_RULES=2 plays with the older endings, and
    /// BOT_LADDER_CARDS=1 leaves out the matches without cards.
    func testLadder() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let games = env["BOT_LADDER"].flatMap(UInt64.init), games > 0 else {
            throw XCTSkip("set BOT_LADDER=200 to measure")
        }
        let first = env["BOT_LADDER_SEED"].flatMap(UInt64.init) ?? 1
        let rules = env["BOT_LADDER_RULES"].flatMap(Int.init) ?? 3
        let engine = ChessEngine()
        let ladder = BotRoster.all
        for drafts in env["BOT_LADDER_CARDS"] == "1" ? [true] : [true, false] {
            for (low, high) in zip(ladder, ladder.dropFirst()) {
                let seeds = first...(first + games - 1)
                let s = try await Self.match(BotPlayer(profile: high, engine: engine), BotPlayer(profile: low, engine: engine),
                                             seeds: seeds, drafts: drafts, maxPlies: 400, blunders: true, rules: rules)
                func rate(_ counts: [Int]) -> String {
                    zip(counts, s.turns).map { String(format: "%.0f%%", 100 * Double($0) / Double(max(1, $1))) }
                        .joined(separator: "/")
                }
                let line = "\(high.name) v \(low.name) \(drafts ? "cards" : "plain") rules \(rules) seeds \(seeds): "
                    + "+\(s.wins) =\(s.draws) -\(s.losses) score \(String(format: "%.1f", s.percent))% "
                    + "plies \(s.plies / s.games) loose piece left \(rate(s.hung)) capture missed \(rate(s.missed))\n"
                print(line, terminator: "")
                if let path = env["BOT_LADDER_OUT"] {
                    let old = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
                    try (old + line).write(toFile: path, atomically: true, encoding: .utf8)
                }
            }
        }
    }
}
