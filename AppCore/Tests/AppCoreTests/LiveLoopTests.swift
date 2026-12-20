import Foundation
import XCTest
import ChessCore
@testable import AppCore

/// The plain-chess live loop the 3D match screen drives: no-augment setups, pause, the UI-test
/// setup and bot speed.
@MainActor
final class LiveLoopTests: XCTestCase {
    private func setup(augments: Bool, time: TimeControl = .untimed, mode: GameMode = .casual) -> MatchSetup {
        let bot = BotRoster.all[0]
        return MatchSetup(mode: mode, opponent: mode == .duel ? nil : bot, opponentName: bot.name,
                          playerName: "Rowan", timeControl: time, draftStyle: .classic, playedWhite: true,
                          seed: 7, augmentsEnabled: augments)
    }

    func testAugmentsDisabledStartsInPlayWithNoDrafts() {
        let c = MatchController(setup: setup(augments: false), settings: GameSettings())
        XCTAssertEqual(c.state.phase, .play)
        XCTAssertNil(c.activeDraftView)
        XCTAssertNil(c.nextDraftFullTurn)
        XCTAssertTrue(c.isHumanTurn)
    }

    func testAugmentsEnabledStillOpensTheStageOneDraft() {
        let c = MatchController(setup: setup(augments: true), settings: GameSettings())
        XCTAssertNotNil(c.state.draft)
        XCTAssertNotNil(c.activeDraftView)
    }

    func testRematchKeepsTheAugmentChoice() {
        XCTAssertFalse(setup(augments: false).rematch().augmentsEnabled)
        XCTAssertFalse(setup(augments: false).rematch(swapSides: true).augmentsEnabled)
        XCTAssertTrue(setup(augments: true).rematch().augmentsEnabled)
    }

    func testUITestSetupIsDeterministicPlainChess() {
        let a = MatchSetup.uiTest, b = MatchSetup.uiTest
        XCTAssertEqual(a.seed, b.seed)
        XCTAssertFalse(a.augmentsEnabled)
        XCTAssertNil(a.timeControl.clock)
        XCTAssertEqual(a.humanColor, .white)
        let c = MatchController(setup: a, settings: GameSettings())
        XCTAssertEqual(c.state.phase, .play)
        c.tapSquare(Square("e2")!)
        XCTAssertTrue(c.moveHints.contains { $0.to == Square("e4")! })
        c.tapSquare(Square("e4")!)
        XCTAssertEqual(c.moveSequence, 1)
        XCTAssertTrue(c.needsBotAction)
    }

    func testPausedTickLeavesClocksAlone() {
        let c = MatchController(setup: setup(augments: false, time: .blitz3), settings: GameSettings())
        let start = c.liveClockMs(for: .white)
        c.setPaused(true)
        c.tick(elapsedMs: 5_000)
        XCTAssertEqual(c.liveClockMs(for: .white), start)
        c.setPaused(false)
        c.tick(elapsedMs: 5_000)
        XCTAssertEqual(c.liveClockMs(for: .white), start.map { $0 - 5_000 })
    }

    func testPauseBlocksTheBot() {
        let c = MatchController(setup: setup(augments: false), settings: GameSettings())
        c.tapSquare(Square("e2")!)
        c.tapSquare(Square("e4")!)
        c.setPaused(true)
        XCTAssertFalse(c.needsBotAction)
        XCTAssertFalse(c.performBotActionIfNeeded())
        c.setPaused(false)
        XCTAssertTrue(c.performBotActionIfNeeded())
        XCTAssertEqual(c.moveSequence, 2)
    }

    func testDuelHasNoBotTurns() {
        let c = MatchController(setup: setup(augments: false, mode: .duel), settings: GameSettings())
        c.tapSquare(Square("e2")!)
        c.tapSquare(Square("e4")!)
        XCTAssertFalse(c.needsBotAction)
        XCTAssertEqual(c.state.sideToMove, .black)
        XCTAssertEqual(c.passAndPlayCurtainFor, .black)   // curtain is on by default
        XCTAssertFalse(c.isHumanTurn)
        c.revealCurtain()
        XCTAssertTrue(c.isHumanTurn)
        XCTAssertEqual(c.bottomColor, .black)
    }

    func testOffMainBotSearchAppliesOnlyWhenFresh() {
        let c = MatchController(setup: setup(augments: false), settings: GameSettings())
        XCTAssertNil(c.botSearchRequest())                 // human to move
        c.tapSquare(Square("e2")!)
        c.tapSquare(Square("e4")!)
        let request = try! XCTUnwrap(c.botSearchRequest())
        let action = try! XCTUnwrap(MatchController.searchBotAction(request))
        XCTAssertTrue(c.applyBotAction(action, for: request))
        XCTAssertEqual(c.moveSequence, 2)
        XCTAssertFalse(c.applyBotAction(action, for: request))   // stale: state moved on

        c.tapSquare(Square("d2")!)
        c.tapSquare(Square("d4")!)
        let r2 = try! XCTUnwrap(c.botSearchRequest())
        let a2 = try! XCTUnwrap(MatchController.searchBotAction(r2))
        c.resign()
        XCTAssertFalse(c.applyBotAction(a2, for: r2))            // match ended meanwhile
    }

    /// The bot searches on the main actor; this reports how long its strongest level takes on an
    /// open middlegame so the UI can decide whether the search must move off the main thread.
    func testStrongestBotMoveLatency() throws {
        let engine = ChessEngine()
        let fen = "r1bq1rk1/pp2bppp/2n1pn2/3p4/2PP4/2N1PN2/PP2BPPP/R2QKB1R w KQ - 0 9"
        var state = try engine.newMatch(MatchConfig(seed: MatchSeed(3), rules: RuleConfig(), clock: nil,
                                                    draft: .none, startFEN: fen, augmentPool: nil))
        let bot = BotPlayer(strength: 5, engine: engine)
        var times: [Double] = []
        for i in 0..<6 {
            guard !state.isOver else { break }
            let color = state.sideToMove
            let t0 = Date()
            guard let action = bot.chooseAction(in: state, for: color, salt: UInt64(i)) else { break }
            times.append(Date().timeIntervalSince(t0) * 1000)
            try engine.apply(action, by: color, elapsedMs: 1000, to: &state)
        }
        XCTAssertFalse(times.isEmpty)
        let sorted = times.sorted()
        print("BOT_LATENCY_MS median=\(Int(sorted[sorted.count / 2])) max=\(Int(sorted.last!)) n=\(times.count)")
    }
}
