import ChessCore
import Foundation
import XCTest

@testable import AppCore

final class DoubleTimeBotTests: XCTestCase {
    private func engine(secondMayTakeKing: Bool) -> ChessEngine {
        var card = DoubleTime()
        card.definition.params["secondMoveMayCaptureKing"] = secondMayTakeKing ? 1 : 0
        return ChessEngine(catalog: AugmentCatalog([card]))
    }

    func testTheBotWinsWithTheSecondMoveOnlyWhenTheCardAllowsIt() throws {
        for allowed in [true, false] {
            let engine = engine(secondMayTakeKing: allowed)
            var s = try engine.newMatch(
                MatchConfig(seed: MatchSeed(3), draft: .none, startFEN: "4k3/8/8/8/8/8/8/R3K3 w - - 0 1"))
            s[player: .white].augments = [OwnedAugment(id: DoubleTime.id, stage: 0)]
            s.updateAugment(DoubleTime.id, owner: .white) { $0.counters[DoubleTime.turnsKey] = 4 }
            for strength in 1...5 {
                let bot = BotPlayer(strength: strength, engine: engine)
                let action = try XCTUnwrap(bot.chooseAction(in: s, for: .white))
                let after = try engine.applying(action, by: .white, elapsedMs: 0, to: s)
                XCTAssertEqual(after.outcome?.winner == .white, allowed, "strength \(strength): \(action)")
            }
        }
    }

    /// Release only (`MEASURE=1`): matches at strength 3 with the card on one side, colours swapped.
    /// `MEASURE_MATCHES` is the number per colour, `MEASURE_ONLY` picks one of the three runs.
    func testMeasureSecondMoveKingCaptures() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["MEASURE"] == "1", "set MEASURE=1 to measure")
        let perColour = environment["MEASURE_MATCHES"].flatMap(Int.init) ?? 100
        /// Would offer the capture, whatever the match itself allows.
        let permissive = engine(secondMayTakeKing: true)
        for (name, allowed, hasCard) in [("param 1", true, true), ("param 0", false, true), ("no card", true, false)]
        where environment["MEASURE_ONLY"].map({ $0 == name }) ?? true {
            let engine = engine(secondMayTakeKing: allowed)
            let bot = BotPlayer(strength: 3, engine: engine)
            var matches = 0
            var doubleTurns = 0
            var used = 0
            var singlePossible = 0
            var secondOnly = 0
            var endedBySecond = 0
            var wins = 0
            var draws = 0
            var plies = 0
            for colour in PlayerColor.allCases {
                for game in 0..<perColour {
                    var s = try engine.newMatch(MatchConfig(seed: MatchSeed(9_000 + UInt64(game)), draft: .none))
                    if hasCard { s[player: colour].augments = [OwnedAugment(id: DoubleTime.id, stage: 0)] }
                    while !s.isOver {
                        let mover = s.sideToMove
                        var isDouble = false
                        if mover == colour, !engine.optionalMultiMoves(s, for: mover, limit: 1).isEmpty {
                            isDouble = true
                            doubleTurns += 1
                            let king = s.position.kingSquare(of: mover.opponent)
                            if engine.legalMoves(s, for: mover).contains(where: { $0.to == king }) {
                                singlePossible += 1
                            } else if permissive.optionalMultiMoves(s, for: mover).contains(where: {
                                $0.steps.last?.to == king
                                    && (try? permissive.applying(.multiMove($0), by: mover, elapsedMs: 0, to: s))?
                                        .outcome?.winner == mover
                            }) {
                                secondOnly += 1
                            }
                        }
                        let action = try XCTUnwrap(bot.chooseAction(in: s, for: mover))
                        try engine.apply(action, by: mover, to: &s)
                        plies += 1
                        if isDouble, case .multiMove = action {
                            used += 1
                            if s.outcome?.reason == .kingCaptured, s.lastEvents.count == 2 { endedBySecond += 1 }
                        }
                    }
                    matches += 1
                    if s.outcome?.winner == colour { wins += 1 }
                    if s.outcome?.winner == nil { draws += 1 }
                    if matches % 20 == 0 || matches == 2 * perColour {
                        print(
                            "measure \(name): \(matches) matches, \(doubleTurns) double turns (\(used) used), "
                                + "King capture by one move \(singlePossible), only by the second \(secondOnly), "
                                + "ended by the second move \(endedBySecond), holder won \(wins), drew \(draws), "
                                + "lost \(matches - wins - draws), \(plies) plies")
                        fflush(nil)
                    }
                }
            }
        }
    }
}
