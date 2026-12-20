import Foundation
import XCTest
import ChessCore
@testable import AppCore

@MainActor
final class MatchControllerClockTests: XCTestCase {
    func testUntimedHasNoClocks() {
        let c = duel(time: .untimed)
        XCTAssertNil(c.liveClockMs(for: .white))
        XCTAssertNil(c.liveClockMs(for: .black))
        c.tick(elapsedMs: 10_000_000)
        XCTAssertFalse(c.isFinished)
        XCTAssertNil(c.hud(for: .white).clockMs)
    }

    func testLiveClockCountsDownTheActiveSideOnly() {
        let c = duel(time: .bullet1)
        XCTAssertEqual(c.liveClockMs(for: .white), 60_000)
        c.tick(elapsedMs: 10_000)
        XCTAssertEqual(c.liveClockMs(for: .white), 50_000)
        XCTAssertEqual(c.liveClockMs(for: .black), 60_000)
        XCTAssertEqual(c.state[player: .white].clockMs, 60_000, "engine is charged on the move, not per tick")
        c.tick(elapsedMs: 0)
        c.tick(elapsedMs: -5)
        XCTAssertEqual(c.liveClockMs(for: .white), 50_000)

        tapMove(c, "e2", "e4")
        XCTAssertEqual(c.state[player: .white].clockMs, 50_000)
        XCTAssertEqual(c.liveClockMs(for: .white), 50_000)
        c.tick(elapsedMs: 5_000)
        XCTAssertEqual(c.liveClockMs(for: .black), 55_000)
        XCTAssertEqual(c.liveClockMs(for: .white), 50_000)
        tapMove(c, "e7", "e5")
        XCTAssertEqual(c.state[player: .black].clockMs, 55_000)
        XCTAssertEqual(c.hud(for: .black).clockMs, 55_000)
    }

    func testIncrementIsAddedAfterAMove() {
        let c = duel(time: .blitz3)                      // 3+2
        c.tick(elapsedMs: 20_000)
        tapMove(c, "e2", "e4")
        XCTAssertEqual(c.state[player: .white].clockMs, 180_000 - 20_000 + 2_000)
        XCTAssertEqual(c.liveClockMs(for: .white), 162_000)
    }

    func testFlagFallEndsTheMatch() {
        let c = duel(time: .bullet1)
        tapMove(c, "e2", "e4")
        c.tick(elapsedMs: 59_999)
        XCTAssertFalse(c.isFinished)
        XCTAssertEqual(c.liveClockMs(for: .black), 1)
        c.tick(elapsedMs: 1)
        XCTAssertTrue(c.isFinished)
        XCTAssertEqual(c.state.outcome, MatchOutcome(winner: .white, reason: .timeout))
        XCTAssertEqual(c.endReason, .timeout)
        XCTAssertEqual(c.winnerColor, .white)
        XCTAssertEqual(c.matchResult, .win)
        XCTAssertEqual(c.state[player: .black].clockMs, 0)
        XCTAssertEqual(c.liveClockMs(for: .black), 0)
        XCTAssertEqual(c.moveSequence, 1, "a flag fall is not a board move")
        c.tick(elapsedMs: 5_000)                         // finished: nothing changes
        XCTAssertEqual(c.state[player: .black].clockMs, 0)
        XCTAssertFalse(c.isHumanTurn)
    }

    func testHumanFlagFallAgainstBot() {
        let c = vsBot(mode: .casual, time: .bullet1)
        c.tick(elapsedMs: 61_000)
        XCTAssertEqual(c.endReason, .timeout)
        XCTAssertEqual(c.winnerColor, .black)
        XCTAssertEqual(c.matchResult, .loss)
        XCTAssertFalse(c.needsBotAction)
    }

    func testMovingWithOneMillisecondLeftStillCounts() {
        let c = duel(time: .bullet1)
        c.tick(elapsedMs: 59_000)
        c.tick(elapsedMs: 999)
        XCTAssertFalse(c.isFinished)
        XCTAssertEqual(c.liveClockMs(for: .white), 1)
        tapMove(c, "e2", "e4")
        XCTAssertFalse(c.isFinished)
        XCTAssertEqual(c.state[player: .white].clockMs, 1)
        XCTAssertEqual(c.moveSequence, 1)
    }

    func testBotThinkingPausesPlayClock() {
        let c = duel(time: .bullet1)
        c.setBotThinking(true)
        c.tick(elapsedMs: 10_000)
        XCTAssertEqual(c.liveClockMs(for: .white), 60_000)
        c.setBotThinking(false)
        c.tick(elapsedMs: 10_000)
        XCTAssertEqual(c.liveClockMs(for: .white), 50_000)
    }

    func testBotMoveIsChargedAtLeast400ms() {
        let c = vsBot(time: .blitz3, white: false)
        XCTAssertTrue(c.performBotActionIfNeeded())
        XCTAssertEqual(c.state[player: .white].clockMs, 180_000 - 400 + 2_000)
        tapMove(c, "e7", "e5")
        c.tick(elapsedMs: 2_000)                         // bot's turn: clock runs until it plays
        XCTAssertEqual(c.liveClockMs(for: .white), 180_000 - 400 + 2_000 - 2_000)
        XCTAssertTrue(c.performBotActionIfNeeded())
        XCTAssertEqual(c.state[player: .white].clockMs, 180_000 - 400 + 2_000 - 2_000 + 2_000)
    }

    func testBotNeverFlagsItselfWithArtificialDelay() {
        let setup = makeSetup(mode: .casual, time: .bullet1, white: false)
        var cfg = makeConfig(setup)
        cfg.clock = ClockConfig(initialMs: 200, incrementMs: 0)
        let c = MatchController(setup: setup, settings: settings(), config: cfg)
        XCTAssertTrue(c.performBotActionIfNeeded())
        XCTAssertFalse(c.isFinished)
        XCTAssertEqual(c.state[player: .white].clockMs, 1)
    }
}

@MainActor
final class MatchControllerPassAndPlayTests: XCTestCase {
    func testCurtainAppearsAfterEveryHandoff() {
        let c = duel(settings: settings(curtain: true))
        XCTAssertTrue(c.isPassAndPlay)
        XCTAssertNil(c.passAndPlayCurtainFor)
        XCTAssertTrue(c.isHumanTurn)

        tapMove(c, "e2", "e4")
        XCTAssertEqual(c.passAndPlayCurtainFor, .black)
        XCTAssertFalse(c.isHumanTurn)
        c.tapSquare(.named("e7"))
        XCTAssertNil(c.selectedSquare, "taps are ignored behind the curtain")
        XCTAssertFalse(c.needsBotAction)

        c.revealCurtain()
        XCTAssertNil(c.passAndPlayCurtainFor)
        XCTAssertTrue(c.isHumanTurn)
        tapMove(c, "e7", "e5")
        XCTAssertEqual(c.passAndPlayCurtainFor, .white)
        c.revealCurtain()
        c.revealCurtain()                                // idempotent
        XCTAssertNil(c.passAndPlayCurtainFor)
    }

    func testBoardTurnsToTheActivePlayer() {
        let c = duel(settings: settings(curtain: true, turn: true))
        XCTAssertEqual(c.viewerColor, .white)
        XCTAssertEqual(c.bottomColor, .white)
        XCTAssertEqual(c.topColor, .black)
        tapMove(c, "e2", "e4")
        XCTAssertEqual(c.activeHumanColor, .black)
        XCTAssertEqual(c.viewerColor, .black)
        XCTAssertEqual(c.bottomColor, .black)
        XCTAssertEqual(c.topColor, .white)
        XCTAssertEqual(c.projection.viewer, .black)
    }

    func testBoardStaysPutWhenTurningIsDisabled() {
        let c = duel(settings: settings(curtain: true, turn: false))
        tapMove(c, "e2", "e4")
        XCTAssertEqual(c.activeHumanColor, .black)
        XCTAssertEqual(c.viewerColor, .white)
        XCTAssertEqual(c.bottomColor, .white)
        c.updateSettings(settings(curtain: true, turn: true))
        XCTAssertEqual(c.viewerColor, .black)
        XCTAssertEqual(c.projection.viewer, .black)
    }

    func testNoCurtainWhenDisabled() {
        let c = duel(settings: settings(curtain: false))
        tapMove(c, "e2", "e4")
        XCTAssertNil(c.passAndPlayCurtainFor)
        XCTAssertTrue(c.isHumanTurn)
        XCTAssertEqual(c.activeHumanColor, .black)
    }

    func testDisablingCurtainRemovesIt() {
        let c = duel(settings: settings(curtain: true))
        tapMove(c, "e2", "e4")
        XCTAssertNotNil(c.passAndPlayCurtainFor)
        c.updateSettings(settings(curtain: false))
        XCTAssertNil(c.passAndPlayCurtainFor)
        XCTAssertTrue(c.isHumanTurn)
    }

    func testNoCurtainVersusBot() {
        let c = vsBot(settings: settings(curtain: true))
        tapMove(c, "e2", "e4")
        XCTAssertNil(c.passAndPlayCurtainFor)
        c.performBotActionIfNeeded()
        XCTAssertNil(c.passAndPlayCurtainFor)
    }

    func testNoCurtainAfterGameEnds() {
        let c = duel(fen: kingCaptureFEN, settings: settings(curtain: true))
        tapMove(c, "e2", "e8")
        XCTAssertTrue(c.isFinished)
        XCTAssertNil(c.passAndPlayCurtainFor)
        XCTAssertEqual(c.winnerColor, .white)
    }

    func testClockPausesBehindTheCurtain() {
        let c = duel(time: .bullet1, settings: settings(curtain: true))
        tapMove(c, "e2", "e4")
        c.tick(elapsedMs: 30_000)
        XCTAssertEqual(c.liveClockMs(for: .black), 60_000)
        c.revealCurtain()
        c.tick(elapsedMs: 5_000)
        XCTAssertEqual(c.liveClockMs(for: .black), 55_000)
    }

    func testDuelResultIsFromPlayerOnesSide() {
        let c = duel(fen: "4k3/4r3/8/8/8/8/8/4K3 b - - 0 1")
        XCTAssertEqual(c.activeHumanColor, .black)
        tapMove(c, "e7", "e1")
        XCTAssertEqual(c.winnerColor, .black)
        XCTAssertEqual(c.matchResult, .loss, "Rowan is White in a hot-seat duel")
        XCTAssertEqual(c.playerName(for: .black), "Morgan")
    }
}
