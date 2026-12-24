// Drafts, action counters and clocks.

import ChessCore
import XCTest

@testable import MatchLink

final class DraftTests: XCTestCase {
    func testPicksAtTheSameMomentInEitherOrder() {
        var whiteFirst = Table()
        whiteFirst.act(.draftPick(slot: 0), by: .white)
        whiteFirst.act(.draftPick(slot: 1), by: .black)
        var blackFirst = Table()
        blackFirst.act(.draftPick(slot: 1), by: .black)
        blackFirst.act(.draftPick(slot: 0), by: .white)

        whiteFirst.assertReplicasMatch()
        blackFirst.assertReplicasMatch()
        XCTAssertNil(whiteFirst.state.draft)
        XCTAssertEqual(whiteFirst.state.players, blackFirst.state.players)
        XCTAssertEqual(whiteFirst.state.position, blackFirst.state.position)
        XCTAssertNotEqual(whiteFirst.state.log, blackFirst.state.log)
    }

    func testRerollThenPickShareOneTimer() {
        var table = Table()
        let opened = table.now
        let offer = table.state.draft![.white].offers[0].current
        table.now = opened + 10_000
        table.act(.draftReroll(slot: 0), by: .white)
        XCTAssertNotEqual(table.state.draft![.white].offers[0].current, offer)
        XCTAssertEqual(table.state.draft![.white].elapsedMs, 10_000)
        // Black's timer runs from the opening, White's from the reroll with 15 s left.
        XCTAssertEqual(table.room.nextDeadline, opened + 25_001)

        table.act(.draftPick(slot: 0), by: .black)
        XCTAssertEqual(table.room.nextDeadline, opened + 25_001)
        table.now = opened + 25_000
        XCTAssertNil(refusal(table.act(.draftPick(slot: 0), by: .white)))
        XCTAssertNil(table.state.draft)
        XCTAssertFalse(table.state.log.contains(.timeout(.white)))
        table.assertReplicasMatch()
    }

    func testExpiryForOnePlayer() {
        var table = Table()
        let opened = table.now
        table.now = opened + 1_000
        table.act(.draftPick(slot: 0), by: .white)
        table.advance(to: opened + 25_000)
        XCTAssertNotNil(table.state.draft)
        table.now = opened + 25_001
        // Too late: the timeout takes effect first.
        XCTAssertEqual(refusal(table.act(.draftPick(slot: 1), by: .black)), .wrongPhase)
        XCTAssertNil(table.state.draft)
        XCTAssertEqual(table.state.log.last, .timeout(.black))
        table.assertReplicasMatch()
        // The turn clock starts when the draft ends.
        XCTAssertEqual(table.room.nextDeadline, opened + 25_001 + 60_000)
    }

    func testExpiryForBothHoweverLateTheHostCalls() {
        var table = Table()
        let opened = table.now
        table.advance(to: opened + 40_000)
        XCTAssertEqual(table.state.log, [.timeout(.white), .timeout(.black)])
        XCTAssertNil(table.state.draft)
        XCTAssertEqual(table.room.nextDeadline, opened + 25_001 + 60_000)
        XCTAssertEqual(table.state[player: .white].clockMs, 60_000)
        table.assertReplicasMatch()
    }
}

final class CounterTests: XCTestCase {
    func testRepeatedCounterIsSilent() {
        var table = Table()
        table.pickBoth()
        let message = table.message(table.quietMove(.white), by: .white)
        table.send(message, from: table.seat(.white))
        let log = table.state.log
        XCTAssertEqual(table.send(message, from: table.seat(.white)), [])
        XCTAssertEqual(table.state.log, log)
        table.assertReplicasMatch()
    }

    func testSkippedCounterIsRefused() {
        var table = Table()
        let reply = table.send(.act(game: 1, counter: 2, action: .draftPick(slot: 0)), from: .host)
        XCTAssertEqual(refusal(reply), .badCounter)
        XCTAssertEqual(refusal(table.send(.act(game: 1, counter: 0, action: .draftPick(slot: 0)), from: .host)), .badCounter)
        XCTAssertTrue(table.state.log.isEmpty)
    }

    func testIllegalAndOutOfTurnActionsAreRefusedAndCostNoCounter() {
        var table = Table()
        XCTAssertEqual(refusal(table.act(.draftPick(slot: 99), by: .white)), .illegalAction)
        table.pickBoth()
        let white = table.quietMove(.white)
        XCTAssertEqual(refusal(table.act(.draftPick(slot: 0), by: .white)), .wrongPhase)
        XCTAssertEqual(refusal(table.act(white, by: .black)), .notYourTurn)
        table.move()
        XCTAssertEqual(refusal(table.act(white, by: .black)), .illegalAction)
        table.move()
        table.assertReplicasMatch()
        XCTAssertEqual(table.replica(table.seat(.white)).lastCounter, 2)
    }

    func testActionBeforeTheStartIsRefused() {
        var table = Table(start: false)
        XCTAssertEqual(refusal(table.act(.draftPick(slot: 0), by: .white)), .notStarted)
        table.send(.ready(game: 1), from: .host)
        XCTAssertFalse(table.room.started)
        XCTAssertEqual(refusal(table.send(.resign(game: 1), from: .host)), .notStarted)
    }

    func testTheMatchStartsByItselfAfterTwentySeconds() {
        var table = Table(start: false)
        let joined = table.now
        XCTAssertEqual(table.room.nextDeadline, joined + 20_000)
        table.advance(to: joined + 19_999)
        XCTAssertFalse(table.room.started)
        table.advance(to: joined + 30_000)
        XCTAssertTrue(table.room.started)
        XCTAssertTrue(table.replica(.host).started)
        XCTAssertEqual(table.room.nextDeadline, joined + 20_000 + 25_001)
    }

    func testActionsFromTheLastGameAndAfterTheEnd() {
        var table = Table()
        table.pickBoth()
        let stale = table.message(table.quietMove(.white), by: .white)
        table.send(.resign(game: 1), from: .host)
        XCTAssertEqual(refusal(table.send(stale, from: table.seat(.white))), .gameOver)
        XCTAssertEqual(refusal(table.send(.offerDraw(game: 1), from: .guest)), .gameOver)
        table.send(.offerRematch(game: 1), from: .host)
        table.send(.offerRematch(game: 1), from: .guest)
        XCTAssertEqual(refusal(table.send(stale, from: .host)), .wrongGame)
        XCTAssertEqual(refusal(table.send(.resign(game: 1), from: .host)), .wrongGame)
        XCTAssertTrue(table.state.log.isEmpty)
    }
}

final class ClockTests: XCTestCase {
    /// Past the opening draft, White to move; returns when the turn began.
    private func playing(_ table: inout Table) -> Int {
        table.pickBoth()
        return table.now
    }

    func testMoveJustBeforeTheFlagGetsTheIncrementOnce() {
        var table = Table()
        let began = playing(&table)
        table.now = began + 59_999
        table.move()
        XCTAssertEqual(table.state[player: .white].clockMs, 1 + 3_000)
        XCTAssertFalse(table.room.isOver)
        table.assertReplicasMatch()
    }

    func testIncrementIsAddedOnce() {
        var table = Table()
        let began = playing(&table)
        table.now = began + 5_000
        table.move()
        XCTAssertEqual(table.state[player: .white].clockMs, 58_000)
        XCTAssertEqual(table.state[player: .black].clockMs, 60_000)
    }

    func testMoveJustAfterTheFlagLoses() {
        var table = Table()
        let began = playing(&table)
        let late = table.message(table.quietMove(.white), by: .white)
        table.now = began + 60_001
        XCTAssertEqual(refusal(table.send(late, from: table.seat(.white))), .gameOver)
        XCTAssertEqual(table.state.outcome, MatchOutcome(winner: .black, reason: .timeout))
        XCTAssertEqual(table.state.log.last, .timeout(.white))
        table.assertReplicasMatch()
    }

    func testFlagFallsWithNobodyConnected() {
        var table = Table()
        let began = playing(&table)
        table.disconnect(.host)
        table.disconnect(.guest)
        XCTAssertEqual(table.room.nextDeadline, began + 60_000)
        table.advance(to: began + 59_999)
        XCTAssertFalse(table.room.isOver)
        table.advance(to: began + 60_000)
        XCTAssertEqual(table.state.outcome, MatchOutcome(winner: .black, reason: .timeout))
        XCTAssertNil(table.room.nextDeadline)
    }
}
