import ChessCore
import Foundation
import XCTest

@testable import AppCore

final class CavalryHeirBotTests: XCTestCase {
    private let cards = [PhantomCavalry.id, HeirApparent.id]
    private let newer = [NecromancersToll.id, VanguardSwap.id]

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
        for card in cards + newer {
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

    func testAReadySwapDoesNotHideAWinningCapture() throws {
        let engine = ChessEngine()
        var s = try engine.newMatch(
            MatchConfig(seed: MatchSeed(3), draft: .none, startFEN: "7k/8/8/3q4/8/2N5/8/1NB3K1 w - - 0 1"))
        s[player: .white].augments = [OwnedAugment(id: VanguardSwap.id, stage: 0)]
        for strength in 3...5 {
            let action = BotPlayer(strength: strength, engine: engine).chooseAction(in: s, for: .white)
            guard case .move(let move) = action else { return XCTFail("strength \(strength): \(action as Any)") }
            XCTAssertEqual(move.to, Square.named("d5"), "strength \(strength)")
        }
    }

    func testAPositionWithOnlySwapsStillGetsAnAction() throws {
        let engine = ChessEngine()
        // White's King and Pawns cannot move; only the two back-rank neighbours can change places.
        var s = try engine.newMatch(
            MatchConfig(seed: MatchSeed(3), draft: .none, startFEN: "7k/8/8/8/6p1/5pPp/5P1P/6BK w - - 0 1"))
        s.placeTile(TileState(.void), at: Square.named("g2"), owner: .white)
        s[player: .white].augments = [OwnedAugment(id: VanguardSwap.id, stage: 0)]
        let legal = engine.legalActions(s, for: .white)
        XCTAssertTrue(legal.allSatisfy { if case .ability = $0 { true } else { false } }, "\(legal)")
        XCTAssertFalse(legal.isEmpty)
        for strength in 1...5 {
            let action = try XCTUnwrap(BotPlayer(strength: strength, engine: engine).chooseAction(in: s, for: .white))
            XCTAssertTrue(legal.contains(action), "strength \(strength)")
        }
    }

    /// Release only (`BOT_BENCH=1`): the same positions searched with the cards, with no card, and
    /// with one ordinary card (Sidestep) instead, which is what a real match is like after a draft.
    func testBotTimePerMoveWithAndWithoutTheCards() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BOT_BENCH"] == "1", "set BOT_BENCH=1 to measure")
        let engine = ChessEngine()
        for strength in [2, 3, 5] {
            let bot = BotPlayer(strength: strength, engine: engine)
            for owned in [[PhantomCavalry.id], [HeirApparent.id], cards, [NecromancersToll.id], [VanguardSwap.id], newer] {
                var with = Duration.zero
                var without = Duration.zero
                var ordinary = Duration.zero
                var count = 0
                for seed in UInt64(1)...6 {
                    // The line is the one the bot plays with the cards.
                    var s = try match(engine, owned, seed: seed, maxPlies: 60)
                    while !s.isOver {
                        var plain = s
                        for color in PlayerColor.allCases { plain[player: color].augments = [] }
                        plain.statuses = [:]
                        var usual = plain
                        for color in PlayerColor.allCases {
                            usual[player: color].augments = [OwnedAugment(id: Sidestep.id, stage: 0)]
                        }
                        let color = s.sideToMove
                        var action: Action?
                        with += ContinuousClock().measure { action = bot.chooseAction(in: s, for: color) }
                        without += ContinuousClock().measure { _ = bot.chooseAction(in: plain, for: color) }
                        ordinary += ContinuousClock().measure { _ = bot.chooseAction(in: usual, for: color) }
                        count += 1
                        try engine.apply(try XCTUnwrap(action), by: color, to: &s)
                    }
                }
                print(
                    "bench strength \(strength) \(owned.map(\.rawValue)): \(with / count) with, "
                        + "\(without / count) without (ratio \(with / without)), "
                        + "\(ordinary / count) with sidestep (ratio \(with / ordinary)), \(count) moves")
            }
        }
    }
}
