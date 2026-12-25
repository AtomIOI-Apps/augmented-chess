import ChessCore
import Foundation
import XCTest

@testable import AppCore

final class PrismaticBotTests: XCTestCase {
    private let cards = [Recombobulator.id, GlassCannon.id, ShatteredBoard.id, DoubleTime.id]

    /// A position with no drafts in which both players acquired `owned`.
    private func match(_ engine: ChessEngine, _ owned: [AugmentID], seed: UInt64, maxPlies: Int) throws -> MatchState {
        var rules = RuleConfig()
        rules.maxPlies = maxPlies
        var s = try engine.newMatch(MatchConfig(seed: MatchSeed(seed), rules: rules, draft: .none))
        for color in PlayerColor.allCases {
            for id in owned {
                s[player: color].augments.append(OwnedAugment(id: id, stage: 0))
                var rng = DeterministicRNG(
                    seed: MatchSeed(seed), purpose: .augmentAcquire, color.rawValue, 0, id.stableHash)
                engine.catalog.behavior(id)?.onAcquire(owner: color, state: &s, rng: &rng)
            }
        }
        return s
    }

    func testBotsAtEveryStrengthFinishLegalMatchesWithEachCard() throws {
        let engine = ChessEngine()
        for card in cards {
            for strength in 1...5 {
                let bot = BotPlayer(strength: strength, engine: engine)
                var s = try match(engine, [card], seed: UInt64(strength), maxPlies: 40)
                while !s.isOver {
                    let color = s.sideToMove
                    let action = try XCTUnwrap(bot.chooseAction(in: s, for: color))
                    XCTAssertTrue(engine.legalActions(s, for: color).contains(action))
                    try engine.apply(action, by: color, to: &s)
                    XCTAssertEqual(engine.invariantViolations(s), [], "\(card.rawValue) strength \(strength)")
                }
            }
        }
    }

    func testARegrowingShieldIsWorthSixtyAndAShieldUpIsNotCountedTwice() throws {
        let engine = ChessEngine()
        let bot = BotPlayer(strength: 3, engine: engine)
        var s = try engine.newMatch(
            MatchConfig(seed: MatchSeed(1), draft: .none, startFEN: "4k3/8/8/8/8/8/8/R3K3 w - - 0 1"))
        let rook = try XCTUnwrap(s.position[Square.named("a1")]).id
        let bare = bot.evaluate(s, perspective: .white)
        s.updateStatus(rook) { $0.tags[GlassCannon.regrowTag] = 4 }
        XCTAssertEqual(bot.evaluate(s, perspective: .white), bare + 60)
        XCTAssertEqual(bot.evaluate(s, perspective: .black), -(bare + 60))
        s.updateStatus(rook) { $0.shield = 1 }
        XCTAssertEqual(bot.evaluate(s, perspective: .white), bare + 140)
    }

    func testAPieceOnACrackedSquareCountsHalfButAKingDoesNot() throws {
        let engine = ChessEngine()
        let bot = BotPlayer(strength: 3, engine: engine)
        var s = try engine.newMatch(
            MatchConfig(seed: MatchSeed(1), draft: .none, startFEN: "4k3/8/8/8/8/8/8/R2K4 w - - 0 1"))
        s[player: .white].augments = [OwnedAugment(id: ShatteredBoard.id, stage: 0)]
        let bare = bot.evaluate(s, perspective: .white)
        /// Cracks `group` and returns what that takes off White's score.
        func lost(_ group: Int) -> Int {
            var t = s
            t.updateAugment(ShatteredBoard.id, owner: .white) { $0.counters[ShatteredBoard.crackKey] = group }
            return bare - bot.evaluate(t, perspective: .white)
        }
        // Group 1 holds the Rook on a1, group 4 the King on d1.
        XCTAssertGreaterThan(lost(1), 200)
        XCTAssertLessThan(lost(1), 300)
        XCTAssertEqual(lost(4), 0)
    }

    /// Release only (`BOT_BENCH=1`): whole matches with the cards against whole matches with none,
    /// and the same positions searched with the cards taken away.
    func testBotTimePerMoveWithAndWithoutThePrismaticCards() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BOT_BENCH"] == "1", "set BOT_BENCH=1 to measure")
        let engine = ChessEngine()
        for strength in [2, 3, 5] {
            let bot = BotPlayer(strength: strength, engine: engine)
            var baseline = Duration.zero
            var baselineMoves = 0
            for owned in [[], [Recombobulator.id], [GlassCannon.id], [ShatteredBoard.id], [DoubleTime.id]] {
                var with = Duration.zero
                var same = Duration.zero
                var count = 0
                for seed in UInt64(1)...6 {
                    // Pawns are taken off their squares so the Recombobulator has room for its bonus one.
                    var s = try match(engine, [], seed: seed, maxPlies: 60)
                    for _ in 0..<8 where !s.isOver {
                        let color = s.sideToMove
                        try engine.apply(try XCTUnwrap(bot.chooseAction(in: s, for: color)), by: color, to: &s)
                    }
                    for color in PlayerColor.allCases {
                        for id in owned {
                            s[player: color].augments.append(OwnedAugment(id: id, stage: 0))
                            var rng = DeterministicRNG(
                                seed: MatchSeed(seed), purpose: .augmentAcquire, color.rawValue, 0, id.stableHash)
                            engine.catalog.behavior(id)?.onAcquire(owner: color, state: &s, rng: &rng)
                        }
                    }
                    while !s.isOver {
                        var plain = s
                        for color in PlayerColor.allCases { plain[player: color].augments = [] }
                        plain.statuses = [:]
                        let color = s.sideToMove
                        var action: Action?
                        with += ContinuousClock().measure { action = bot.chooseAction(in: s, for: color) }
                        same += ContinuousClock().measure { _ = bot.chooseAction(in: plain, for: color) }
                        count += 1
                        try engine.apply(try XCTUnwrap(action), by: color, to: &s)
                    }
                }
                if owned.isEmpty {
                    baseline = with
                    baselineMoves = count
                    print("bench strength \(strength) no card: \(with / count), \(count) moves")
                } else {
                    let ratio = (with / count) / (baseline / baselineMoves)
                    print(
                        "bench strength \(strength) \(owned.map(\.rawValue)): \(with / count) with "
                            + "(ratio \(ratio) to matches with no card, \(with / same) to the same positions), "
                            + "\(count) moves")
                }
            }
        }
    }
}
