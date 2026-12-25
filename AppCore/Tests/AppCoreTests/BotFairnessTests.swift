import ChessCore
import XCTest

@testable import AppCore

/// The bot must not foresee random events: it searches with another seed than the match's.
final class BotFairnessTests: XCTestCase {
    private let engine = ChessEngine()

    /// A match in which White's Shattered Board cracks at the end of the current turn.
    private func beforeTheCrack(seed: UInt64) throws -> MatchState {
        var s = try engine.newMatch(MatchConfig(seed: MatchSeed(seed), draft: .none))
        s[player: .white].augments = [OwnedAugment(id: ShatteredBoard.id, stage: 0)]
        s.updateAugment(ShatteredBoard.id, owner: .white) { $0.counters[ShatteredBoard.ticksKey] = 3 }
        return s
    }

    private func crackedGroup(_ state: MatchState) throws -> Int {
        var s = state
        let action = try XCTUnwrap(engine.legalActions(s, for: .white).first)
        try engine.apply(action, by: .white, to: &s)
        return try XCTUnwrap(s.owned(ShatteredBoard.id, by: .white)?.counter(ShatteredBoard.crackKey))
    }

    func testTheSearchCracksOtherSquaresThanTheMatch() throws {
        var differing = 0
        for seed in UInt64(1)...40 {
            let s = try beforeTheCrack(seed: seed)
            let blind = BotPlayer.searchState(for: s)
            XCTAssertNotEqual(blind.config.seed, s.config.seed)
            XCTAssertEqual(blind, BotPlayer.searchState(for: s))
            XCTAssertEqual(blind.position, s.position)
            XCTAssertEqual(blind.players, s.players)
            XCTAssertEqual(
                engine.legalActions(blind, for: .white), engine.legalActions(s, for: .white))
            let real = try crackedGroup(s)
            XCTAssertNotEqual(real, 0)
            if try crackedGroup(blind) != real { differing += 1 }
        }
        // Seven groups: two unrelated seeds agree about one time in seven.
        XCTAssertGreaterThan(differing, 20)
    }

    func testTheSameSeedStillGivesTheSameBotMatch() throws {
        let bot = BotPlayer(strength: 3, engine: engine)
        func play() throws -> [LogEntry] {
            var rules = RuleConfig()
            rules.maxPlies = 30
            var s = try engine.newMatch(MatchConfig(seed: MatchSeed(7), rules: rules, draft: .none))
            s[player: .white].augments = [OwnedAugment(id: ShatteredBoard.id, stage: 0)]
            while !s.isOver {
                let color = s.sideToMove
                try engine.apply(try XCTUnwrap(bot.chooseAction(in: s, for: color)), by: color, to: &s)
            }
            return s.log
        }
        XCTAssertEqual(try play(), try play())
    }
}
