import ChessCore
import XCTest

@testable import AppCore

final class DoubleTimeBotTests: XCTestCase {
    /// Neither move takes the King, so a pair wins outright only through Sixfold Check.
    func testTheBotWinsWithTheSixthCheckOfADoubleTurn() throws {
        let engine = ChessEngine()
        // No single move gives check. The Knight does in two, such as c3-b5-d6.
        var s = try engine.newMatch(
            MatchConfig(seed: MatchSeed(3), draft: .none, startFEN: "4k3/8/8/8/8/2N5/8/4K3 w - - 0 1"))
        s[player: .white].augments = [
            OwnedAugment(id: DoubleTime.id, stage: 0), OwnedAugment(id: SixfoldCheck.id, stage: 0),
        ]
        s.updateAugment(DoubleTime.id, owner: .white) { $0.counters[DoubleTime.turnsKey] = 4 }
        s.updateAugment(SixfoldCheck.id, owner: .white) { $0.counters[SixfoldCheck.counterKey] = 5 }
        for strength in 1...5 {
            let bot = BotPlayer(strength: strength, engine: engine)
            let action = try XCTUnwrap(bot.chooseAction(in: s, for: .white))
            let after = try engine.applying(action, by: .white, elapsedMs: 0, to: s)
            XCTAssertEqual(after.outcome?.winner, .white, "strength \(strength): \(action)")
            XCTAssertEqual(after.outcome?.reason, .augmentWin(SixfoldCheck.id), "strength \(strength)")
        }
    }
}
