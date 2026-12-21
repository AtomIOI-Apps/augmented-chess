import Foundation
import XCTest
import ChessCore
@testable import AppCore

@MainActor
final class MatchControllerEndingTests: XCTestCase {
    func testResignAgainstBot() {
        let c = vsBot()
        c.tapSquare(.named("e2"))
        c.resign()
        XCTAssertTrue(c.isFinished)
        XCTAssertEqual(c.manualOutcome, ManualOutcome(winner: .black, reason: .resignation))
        XCTAssertEqual(c.winnerColor, .black)
        XCTAssertEqual(c.matchResult, .loss)
        XCTAssertEqual(c.endReason, .resignation)
        XCTAssertNil(c.selectedSquare)
        XCTAssertTrue(c.moveHints.isEmpty)
        XCTAssertFalse(c.isHumanTurn)
        XCTAssertFalse(c.needsBotAction)
        XCTAssertFalse(c.performBotActionIfNeeded())
        XCTAssertNil(c.activeDraftView)
        XCTAssertEqual(c.state.phase, .play, "the engine itself never saw the resignation")
        c.tapSquare(.named("e2"))
        XCTAssertNil(c.selectedSquare)
        c.agreeDraw()                                    // too late
        XCTAssertEqual(c.endReason, .resignation)
    }

    func testResignClearsOverlaysAndCurtain() {
        let c = duel(settings: settings(curtain: true, confirm: true))
        tapMove(c, "e2", "e4")
        XCTAssertNotNil(c.pendingConfirmMove)
        c.resign()
        XCTAssertNil(c.pendingConfirmMove)
        XCTAssertNil(c.selectedSquare)
        XCTAssertNil(c.passAndPlayCurtainFor)

        let d = duel(settings: settings(curtain: true))
        tapMove(d, "e2", "e4")
        XCTAssertEqual(d.passAndPlayCurtainFor, .black)
        d.resign()
        XCTAssertNil(d.passAndPlayCurtainFor)
        XCTAssertEqual(d.winnerColor, .white, "Black, the active player, resigned")
    }

    func testResignClearsPendingPromotion() {
        let c = duel(fen: promotionFEN, settings: settings(autoQueen: false))
        tapMove(c, "a7", "a8")
        XCTAssertNotNil(c.pendingPromotion)
        c.resign()
        XCTAssertNil(c.pendingPromotion)
    }

    func testDuelResignDefaultsToActivePlayerAndAcceptsExplicitColor() {
        let c = duel()
        c.resign()
        XCTAssertEqual(c.manualOutcome?.winner, .black)
        let d = duel()
        tapMove(d, "e2", "e4")
        d.resign()
        XCTAssertEqual(d.manualOutcome?.winner, .white)
        let e = duel()
        e.resign(by: .black)
        XCTAssertEqual(e.manualOutcome, ManualOutcome(winner: .white, reason: .resignation))
    }

    func testResignDuringDraft() {
        let c = vsBot(drafts: true, engine: richEngine())
        c.resign()
        XCTAssertTrue(c.isFinished)
        XCTAssertNil(c.activeDraftView)
        c.pickDraft(slot: 0)
        XCTAssertNil(c.projection.draft?.myPick, "no picks after the match is over")
        XCTAssertFalse(c.needsBotAction)
    }

    func testDrawAgreement() {
        let c = vsBot()
        c.agreeDraw()
        XCTAssertEqual(c.manualOutcome, ManualOutcome(winner: nil, reason: .drawAgreed))
        XCTAssertNil(c.winnerColor)
        XCTAssertEqual(c.matchResult, .draw)
        XCTAssertEqual(c.endReason, .drawAgreed)
        XCTAssertTrue(c.isFinished)
        c.resign()                                       // already over
        XCTAssertEqual(c.endReason, .drawAgreed)
    }

    func testManualOutcomeStopsClocks() {
        let c = duel(time: .bullet1)
        c.resign()
        c.tick(elapsedMs: 100_000)
        XCTAssertEqual(c.endReason, .resignation)
        XCTAssertEqual(c.state[player: .white].clockMs, 60_000)
    }
}

@MainActor
final class MatchControllerRecordTests: XCTestCase {
    func testUnfinishedMatchIsNotRecorded() {
        let store = AppStore(fileURL: nil)
        let c = vsBot()
        XCTAssertNil(c.recordIfFinished(into: store))
        XCTAssertTrue(store.matches.isEmpty)
        XCTAssertNil(c.recordedMatch)
    }

    func testRankedLossUpdatesElo() throws {
        let elena = try XCTUnwrap(BotRoster.bot(id: "elena"))
        let store = AppStore(fileURL: nil)
        let before = store.profile.rating
        let startTime = Date(timeIntervalSince1970: 1_000_000)
        let c = MatchController(setup: makeSetup(mode: .ranked, bot: elena, time: .ranked), settings: settings(),
                                config: makeConfig(makeSetup(mode: .ranked, bot: elena, time: .ranked)),
                                startTime: startTime)
        tapMove(c, "e2", "e4")
        c.resign()
        let now = startTime.addingTimeInterval(125)
        let record = try XCTUnwrap(c.recordIfFinished(into: store, now: now))

        let delta = Elo.delta(player: before, opponent: elena.rating, score: 0, gamesPlayed: 0)
        XCTAssertLessThan(delta, 0)
        XCTAssertEqual(record.mode, .ranked)
        XCTAssertEqual(record.result, .loss)
        XCTAssertEqual(record.endReason, .resignation)
        XCTAssertEqual(record.ratingBefore, before)
        XCTAssertEqual(record.ratingAfter, before + delta)
        XCTAssertEqual(record.ratingDelta, delta)
        XCTAssertEqual(record.opponentName, "Elena")
        XCTAssertEqual(record.opponentBotID, "elena")
        XCTAssertEqual(record.playedWhite, true)
        XCTAssertEqual(record.durationSeconds, 125)
        XCTAssertEqual(record.turns, 0)
        XCTAssertEqual(record.date, now)
        XCTAssertEqual(record.timeControl, .ranked)
        XCTAssertEqual(c.recordedMatch, record)

        XCTAssertEqual(store.profile.rating, before + delta)
        XCTAssertEqual(store.profile.rankedGames, 1)
        XCTAssertEqual(store.profile.xp, PlayerProfile.xp(for: .loss))
        XCTAssertEqual(store.matches.count, 1)
        XCTAssertEqual(store.matches.first?.id, record.id)
    }

    func testRecordingIsIdempotent() {
        let store = AppStore(fileURL: nil)
        let c = vsBot(mode: .ranked, bot: BotRoster.all[2], fen: kingCaptureFEN)
        tapMove(c, "e2", "e8")
        let first = c.recordIfFinished(into: store)
        XCTAssertNotNil(first)
        XCTAssertEqual(first?.result, .win)
        XCTAssertGreaterThan(first?.ratingDelta ?? 0, 0)
        let rating = store.profile.rating
        XCTAssertNil(c.recordIfFinished(into: store))
        XCTAssertNil(c.recordIfFinished(into: store, now: Date().addingTimeInterval(60)))
        XCTAssertEqual(store.matches.count, 1)
        XCTAssertEqual(store.profile.rating, rating)
        XCTAssertEqual(store.profile.rankedGames, 1)
        XCTAssertEqual(c.recordedMatch, first)
    }

    func testCasualHasNoEloChange() throws {
        let store = AppStore(fileURL: nil)
        let c = vsBot(mode: .casual, bot: BotRoster.all[3], fen: kingCaptureFEN)
        tapMove(c, "e2", "e8")
        let record = try XCTUnwrap(c.recordIfFinished(into: store))
        XCTAssertNil(record.ratingBefore)
        XCTAssertNil(record.ratingAfter)
        XCTAssertNil(record.ratingDelta)
        XCTAssertEqual(record.result, .win)
        XCTAssertEqual(record.endReason, .kingCaptured)
        XCTAssertEqual(record.turns, 0, "no full turn finished before the king fell")
        XCTAssertEqual(store.profile.rating, Elo.startingRating)
        XCTAssertEqual(store.profile.rankedGames, 0)
        XCTAssertEqual(store.profile.xp, PlayerProfile.xp(for: .win))
    }

    func testDuelRecordHasNoBotAndKeepsDraw() throws {
        let store = AppStore(fileURL: nil)
        let c = duel()
        tapMove(c, "e2", "e4")
        tapMove(c, "e7", "e5")
        c.agreeDraw()
        let record = try XCTUnwrap(c.recordIfFinished(into: store))
        XCTAssertEqual(record.mode, .duel)
        XCTAssertNil(record.opponentBotID)
        XCTAssertEqual(record.opponentName, "Morgan")
        XCTAssertEqual(record.result, .draw)
        XCTAssertEqual(record.endReason, .drawAgreed)
        XCTAssertEqual(record.turns, 1)
        XCTAssertNil(record.ratingBefore)
    }

    func testRecordCapturesAugmentsAndTiers() throws {
        let store = AppStore(fileURL: nil)
        let c = vsBot(drafts: true, style: .goldRush, engine: richEngine())
        c.pickDraft(slot: 0)
        while c.performBotActionIfNeeded() {}
        XCTAssertEqual(c.state.phase, .play)
        c.agreeDraw()
        let record = try XCTUnwrap(c.recordIfFinished(into: store))
        XCTAssertEqual(record.playerAugments, c.state[player: .white].augments.map(\.id.rawValue))
        XCTAssertEqual(record.opponentAugments, c.state[player: .black].augments.map(\.id.rawValue))
        XCTAssertEqual(record.playerAugments.count, 1)
        XCTAssertEqual(record.opponentAugments.count, 1)
        XCTAssertEqual(record.stageTiers, [.gold, .gold, .gold])
    }

    func testBlackPerspectiveRecording() throws {
        let store = AppStore(fileURL: nil)
        let c = vsBot(mode: .casual, fen: "4k3/4r3/8/8/8/8/8/4K3 b - - 0 1", white: false)
        tapMove(c, "e7", "e1")
        let record = try XCTUnwrap(c.recordIfFinished(into: store))
        XCTAssertEqual(record.playedWhite, false)
        XCTAssertEqual(record.result, .win)
    }
}

@MainActor
final class MatchControllerFullMatchTests: XCTestCase {
    /// Plays the human side with a BotPlayer through the controller's public input API only.
    private func humanTurn(_ c: MatchController, with driver: BotPlayer) {
        let me = c.activeHumanColor
        guard let action = driver.chooseAction(in: c.state, for: me) else {
            return XCTFail("human side has no action but match is not over")
        }
        switch action {
        case .draftPick(let slot):
            c.pickDraft(slot: slot)
        case .draftReroll(let slot):
            c.rerollDraft(slot: slot)
        case .ability(let a):
            c.activateAbility(a)
        case .move(let m):
            c.tapSquare(m.from)
            c.tapSquare(m.to)
            if c.pendingPromotion != nil, let kind = m.promotion { c.choosePromotion(kind) }
            if c.pendingConfirmMove != nil { c.confirmPendingMove() }
        case .multiMove:
            XCTFail("the shipping catalog has no multi-step augments")
        }
    }

    func testCompleteBotVersusBotMatch() throws {
        let engine = richEngine()
        let setup = makeSetup(mode: .ranked, bot: BotRoster.all[1], style: .classic, time: .blitz5, seed: 2026)
        var rules = RuleConfig()
        rules.maxPlies = 40
        let cfg = MatchConfig(seed: MatchSeed(2026), rules: rules, clock: setup.timeControl.clock,
                              draft: setup.draftStyle.draftConfig, startFEN: nil, augmentPool: nil)
        var gs = settings(confirm: true, autoQueen: false)
        gs.showLegalMoves = true
        let c = MatchController(setup: setup, settings: gs, config: cfg, engine: engine)
        let driver = BotPlayer(strength: 2, engine: engine)
        let store = AppStore(fileURL: nil)

        var iterations = 0
        var sawDraftPhase = false, sawPlayPhase = false
        var lastSequence = 0
        while !c.isFinished, iterations < 600 {
            iterations += 1
            if c.projection.phase == .draft { sawDraftPhase = true }
            if c.state.phase == .play { sawPlayPhase = true }
            if c.needsBotAction {
                XCTAssertTrue(c.performBotActionIfNeeded())
            } else {
                let before = (c.state.log.count, c.state.turnsTaken)
                humanTurn(c, with: driver)
                XCTAssertGreaterThan(c.state.log.count, before.0, "human input made no progress")
                if c.state.log.count == before.0 { break }
            }
            XCTAssertGreaterThanOrEqual(c.moveSequence, lastSequence)
            lastSequence = c.moveSequence
            c.tick(elapsedMs: 250)
        }

        XCTAssertTrue(c.isFinished, "match did not finish in \(iterations) iterations")
        XCTAssertTrue(sawDraftPhase)
        XCTAssertTrue(sawPlayPhase)
        XCTAssertEqual(c.state.draftHistory.count, 3, "drafts at turns 0, 7 and 14 all happened")
        XCTAssertGreaterThan(c.moveSequence, 20)
        XCTAssertNotNil(c.matchResult)
        XCTAssertNotNil(c.endReason)

        // The controller never diverged from the engine: the log replays to the same state.
        let replayed = try engine.replay(config: c.state.config, log: c.state.log)
        XCTAssertEqual(replayed, c.state)

        let record = try XCTUnwrap(c.recordIfFinished(into: store))
        XCTAssertEqual(record.result, c.matchResult)
        XCTAssertNotNil(record.ratingDelta)
        XCTAssertEqual(record.playerAugments.count, 3)
        XCTAssertEqual(record.opponentAugments.count, 3)
        XCTAssertNil(c.recordIfFinished(into: store))
        XCTAssertEqual(store.matches.count, 1)
    }

    func testBotsFinishAHotSeatStyleMatchWithCurtains() {
        let engine = richEngine()
        let setup = makeSetup(mode: .duel, style: .prismaticChaos, seed: 77)
        var rules = RuleConfig()
        rules.maxPlies = 16
        let cfg = MatchConfig(seed: MatchSeed(77), rules: rules, clock: nil,
                              draft: setup.draftStyle.draftConfig, startFEN: nil, augmentPool: nil)
        let c = MatchController(setup: setup, settings: settings(curtain: true), config: cfg, engine: engine)
        let driver = BotPlayer(strength: 1, engine: engine)

        var curtains = 0
        var guardCount = 0
        while !c.isFinished, guardCount < 300 {
            guardCount += 1
            if c.passAndPlayCurtainFor != nil {
                curtains += 1
                XCTAssertEqual(c.passAndPlayCurtainFor, c.activeHumanColor)
                c.revealCurtain()
            }
            guard let action = driver.chooseAction(in: c.state, for: c.activeHumanColor) else { break }
            switch action {
            case .draftPick(let s): c.pickDraft(slot: s)
            case .draftReroll(let s): c.rerollDraft(slot: s)
            case .move(let m):
                c.tapSquare(m.from)
                c.tapSquare(m.to)
                if let kind = m.promotion, c.pendingPromotion != nil { c.choosePromotion(kind) }
            case .ability(let a): c.activateAbility(a)
            case .multiMove: XCTFail("unexpected multi-move")
            }
        }
        XCTAssertTrue(c.isFinished)
        XCTAssertEqual(c.endReason, .moveLimit)
        XCTAssertEqual(c.matchResult, .draw)
        XCTAssertGreaterThanOrEqual(curtains, 16, "every hand-off raised the curtain")
        XCTAssertEqual(c.state.draftHistory.count, 2, "drafts at full turns 0 and 7 fit in 16 plies")
    }
}
