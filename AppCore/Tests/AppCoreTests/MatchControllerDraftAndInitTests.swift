import Foundation
import XCTest
import ChessCore
@testable import AppCore

// MARK: - MatchController

@MainActor
final class MatchControllerInitTests: XCTestCase {
    func testInitAcrossAllDraftStyles() {
        for style in DraftStyle.allCases {
            let setup = makeSetup(style: style)
            let c = MatchController(setup: setup, settings: GameSettings(), engine: richEngine())
            XCTAssertEqual(c.state.phase == .play, false)
            XCTAssertEqual(c.projection.phase, .draft)
            let draft = c.activeDraftView
            XCTAssertNotNil(draft, "\(style)")
            XCTAssertEqual(draft?.tier, style.tiers[0])
            XCTAssertEqual(draft?.offers.count, 3)
            XCTAssertEqual(c.state.tierPattern, style.tiers)
            XCTAssertEqual(c.state.config.clock, setup.timeControl.clock)
            XCTAssertEqual(c.state.config.seed.value, 42)
            XCTAssertEqual(c.nextDraftFullTurn, 7)
            XCTAssertFalse(c.isFinished)
            XCTAssertFalse(c.isHumanTurn, "still drafting")
        }
    }

    func testInitWithDefaultCatalogAndRandomSeed() {
        var setup = makeSetup(style: .prismaticChaos)
        setup.seed = nil
        let c = MatchController(setup: setup, settings: GameSettings())
        XCTAssertEqual(c.state.tierPattern, [.prismatic, .prismatic, .prismatic])
        let expected = min(
            c.state.config.draft.offersPerStage,
            AugmentCatalog.standard.definitions.filter { $0.tier == .prismatic && $0.enabled }.count
        )
        XCTAssertEqual(c.activeDraftView?.offers.count, expected)
        XCTAssertNotEqual(c.state.config.seed.value, 0)
    }

    func testRolesInBotMatch() {
        let white = vsBot(white: true)
        XCTAssertFalse(white.isPassAndPlay)
        XCTAssertEqual(white.viewerColor, .white)
        XCTAssertEqual(white.bottomColor, .white)
        XCTAssertEqual(white.topColor, .black)
        XCTAssertEqual(white.activeHumanColor, .white)
        XCTAssertEqual(white.playerName(for: .white), "Rowan")
        XCTAssertEqual(white.playerName(for: .black), "Theo")

        let black = vsBot(white: false)
        XCTAssertEqual(black.viewerColor, .black)
        XCTAssertEqual(black.bottomColor, .black)
        XCTAssertEqual(black.topColor, .white)
        XCTAssertEqual(black.playerName(for: .black), "Rowan")
        XCTAssertEqual(black.playerName(for: .white), "Theo")
        XCTAssertEqual(black.hud(for: .black).color, .black)
        XCTAssertEqual(black.hud(for: .white).color, .white)
    }

    func testStartingPositionIsStandard() {
        let c = vsBot()
        XCTAssertEqual(c.projection.squares.count, 64)
        XCTAssertEqual(c.state.sideToMove, .white)
        XCTAssertEqual(c.state.position[.named("e1")]?.kind, .king)
        XCTAssertNil(c.nextDraftFullTurn, "no drafts configured")
        XCTAssertEqual(c.moveSequence, 0)
        XCTAssertTrue(c.lastStepEvents.isEmpty)
        XCTAssertNil(c.winnerColor)
        XCTAssertNil(c.matchResult)
        XCTAssertNil(c.endReason)
    }

    func testBadConfigFallsBackInsteadOfCrashing() {
        let setup = makeSetup()
        var cfg = makeConfig(setup)
        cfg.startFEN = "not a fen"
        let c = MatchController(setup: setup, settings: GameSettings(), config: cfg)
        XCTAssertEqual(c.state.phase, .play)
        XCTAssertEqual(c.projection.squares.count, 64)
    }

    func testStartPositionAndFirstDraftOfDuelHaveNoCurtain() {
        let c = duel(settings: settings(curtain: true), drafts: true)
        XCTAssertNil(c.passAndPlayCurtainFor)
        XCTAssertEqual(c.activeHumanColor, .white)
        XCTAssertNotNil(c.activeDraftView)
        let play = duel(settings: settings(curtain: true))
        XCTAssertNil(play.passAndPlayCurtainFor)
        XCTAssertTrue(play.isHumanTurn)
    }

    func testEndReasonMapping() {
        XCTAssertEqual(MatchController.endReason(for: .kingCaptured), .kingCaptured)
        XCTAssertEqual(MatchController.endReason(for: .checkmate), .kingCaptured)
        XCTAssertEqual(MatchController.endReason(for: .stalemate), .stalemate)
        XCTAssertEqual(MatchController.endReason(for: .noLegalAction), .stalemate)
        XCTAssertEqual(MatchController.endReason(for: .timeout), .timeout)
        XCTAssertEqual(MatchController.endReason(for: .maxPlies), .moveLimit)
        XCTAssertEqual(MatchController.endReason(for: .augmentWin("sixfoldCheck")), .sixfoldCheck)
    }
}

@MainActor
final class MatchControllerDraftTests: XCTestCase {
    func testPickAndRerollAgainstBot() throws {
        let c = vsBot(drafts: true, style: .classic, engine: richEngine())
        let before = try XCTUnwrap(c.activeDraftView)
        XCTAssertEqual(before.offers.count, 3)
        XCTAssertTrue(before.offers.allSatisfy(\.canReroll))
        XCTAssertGreaterThan(c.liveDraftRemainingMs, 0)

        c.rerollDraft(slot: 0)
        let afterReroll = try XCTUnwrap(c.activeDraftView)
        XCTAssertNotEqual(afterReroll.offers[0].definition.id, before.offers[0].definition.id)
        XCTAssertEqual(afterReroll.offers[1].definition.id, before.offers[1].definition.id)
        XCTAssertFalse(afterReroll.offers[0].canReroll, "one reroll per slot")
        XCTAssertTrue(afterReroll.offers[1].canReroll)

        c.rerollDraft(slot: 0) // already used: ignored
        XCTAssertEqual(c.activeDraftView?.offers[0].definition.id, afterReroll.offers[0].definition.id)

        c.pickDraft(slot: 99) // out of range: ignored
        XCTAssertNotNil(c.activeDraftView)

        let picked = afterReroll.offers[1].definition.id
        c.pickDraft(slot: 1)
        XCTAssertNil(c.activeDraftView, "locked")
        XCTAssertEqual(c.projection.draft?.myPick, picked)
        XCTAssertEqual(c.projection.draft?.locked, true)
        XCTAssertEqual(c.projection.draft?.opponentLocked, false)
        XCTAssertEqual(c.moveSequence, 0, "draft actions are not board moves")
        XCTAssertNil(c.passAndPlayCurtainFor)
        XCTAssertTrue(c.needsBotAction)
        XCTAssertFalse(c.isHumanTurn)

        var steps = 0
        while c.performBotActionIfNeeded() { steps += 1; if steps > 10 { break } }
        XCTAssertGreaterThan(steps, 0)
        XCTAssertLessThanOrEqual(steps, 10)
        XCTAssertEqual(c.state.phase, .play)
        XCTAssertEqual(c.projection.phase, .play)
        XCTAssertEqual(c.state[player: .white].augments.map(\.id), [picked])
        XCTAssertEqual(c.state[player: .black].augments.count, 1)
        XCTAssertEqual(c.state.draftHistory.count, 1)
        XCTAssertEqual(c.hud(for: .white).pills.map(\.id), [picked])
        XCTAssertEqual(c.nextDraftFullTurn, 7)
        XCTAssertTrue(c.isHumanTurn)
        XCTAssertFalse(c.needsBotAction)
        XCTAssertFalse(c.performBotActionIfNeeded())
    }

    func testBotAutoDraftsBeforeItPlaysWhenHumanIsBlack() throws {
        let c = vsBot(drafts: true, style: .goldRush, white: false, engine: richEngine())
        XCTAssertEqual(c.activeDraftView?.tier, .gold)
        XCTAssertTrue(c.needsBotAction, "the bot drafts simultaneously with the human")
        // The bot picks first this time; the human is not blocked.
        var guardCount = 0
        while c.performBotActionIfNeeded() { guardCount += 1; if guardCount > 10 { break } }
        XCTAssertEqual(c.state.phase == .play, false, "human has not picked yet")
        XCTAssertEqual(c.projection.draft?.opponentLocked, true)
        XCTAssertNotNil(c.activeDraftView)
        c.pickDraft(slot: 0)
        XCTAssertEqual(c.state.phase, .play)

        // White is the bot and moves first.
        XCTAssertTrue(c.needsBotAction)
        XCTAssertFalse(c.isHumanTurn)
        XCTAssertTrue(c.performBotActionIfNeeded())
        XCTAssertEqual(c.moveSequence, 1)
        XCTAssertEqual(c.lastActionMover, .white)
        XCTAssertFalse(c.lastStepEvents.isEmpty)
        XCTAssertEqual(c.lastStepEvents.first?.mover, .white)
        XCTAssertEqual(c.animationBatch, MoveAnimationBatch(sequence: 1, events: c.lastStepEvents, mover: .white))
        XCTAssertTrue(c.isHumanTurn)
        XCTAssertEqual(c.state.turnsTaken, 1)
        XCTAssertEqual(c.state.draftHistory.count, 1)
    }

    func testDefaultCatalogDraftHasNoRerolls() throws {
        let singleEngine = ChessEngine(catalog: AugmentCatalog([ForwardMarch()]))
        let c = vsBot(drafts: true, style: .classic, engine: singleEngine)
        let draft = try XCTUnwrap(c.activeDraftView)
        XCTAssertEqual(draft.offers.map(\.canReroll), [false])
        c.rerollDraft(slot: 0)
        XCTAssertEqual(c.activeDraftView?.offers.first?.definition.id, draft.offers[0].definition.id)
        c.pickDraft(slot: 0)
        XCTAssertEqual(c.projection.draft?.myPick, draft.offers[0].definition.id)
    }

    func testDraftTimerAutoPicksForTheHuman() throws {
        let c = vsBot(drafts: true, engine: richEngine())
        XCTAssertEqual(c.liveDraftRemainingMs, 25_000)
        c.tick(elapsedMs: 10_000)
        XCTAssertEqual(c.liveDraftRemainingMs, 15_000)
        XCTAssertNotNil(c.activeDraftView)
        let firstOffer = try XCTUnwrap(c.activeDraftView?.offers.first?.definition.id)
        c.tick(elapsedMs: 15_000)
        XCTAssertEqual(c.liveDraftRemainingMs, 0)
        XCTAssertNil(c.activeDraftView)
        XCTAssertEqual(c.projection.draft?.myPick, firstOffer, "slot 1 is auto-picked")
        XCTAssertEqual(c.state.draft?[.white].timedOut, true)
    }

    func testDraftElapsedIsChargedToThePick() throws {
        let c = vsBot(drafts: true, engine: richEngine())
        c.tick(elapsedMs: 7_000)
        c.rerollDraft(slot: 0)
        XCTAssertEqual(c.state.draft?[.white].elapsedMs, 7_000)
        XCTAssertEqual(c.liveDraftRemainingMs, 18_000)
        c.tick(elapsedMs: 3_000)
        XCTAssertEqual(c.liveDraftRemainingMs, 15_000)
    }

    func testBotThinkingPausesTheDraftTimer() {
        let c = vsBot(drafts: true, engine: richEngine())
        c.setBotThinking(true)
        XCTAssertTrue(c.botThinking)
        c.tick(elapsedMs: 5_000)
        XCTAssertEqual(c.liveDraftRemainingMs, 25_000)
        c.setBotThinking(false)
        c.tick(elapsedMs: 5_000)
        XCTAssertEqual(c.liveDraftRemainingMs, 20_000)
    }

    func testBotActionClearsThinkingFlag() {
        let c = vsBot(drafts: true, engine: richEngine())
        c.setBotThinking(true)
        XCTAssertTrue(c.performBotActionIfNeeded())
        XCTAssertFalse(c.botThinking)
    }

    func testHotSeatDraftShowsEachPlayersOwnOffers() throws {
        let c = duel(settings: settings(curtain: true, turn: false), drafts: true, engine: richEngine())
        XCTAssertEqual(c.activeHumanColor, .white)
        XCTAssertEqual(c.projection.viewer, .white)
        let whiteOffers = try XCTUnwrap(c.activeDraftView).offers.map(\.definition.id)

        c.pickDraft(slot: 0)
        XCTAssertEqual(c.passAndPlayCurtainFor, .black, "hand the phone to Black")
        XCTAssertNil(c.activeDraftView, "offers stay hidden behind the curtain")
        XCTAssertEqual(c.activeHumanColor, .black)
        XCTAssertEqual(c.projection.viewer, .black, "draft view follows the picker even with a fixed board")
        XCTAssertEqual(c.viewerColor, .white, "board orientation is unchanged")
        XCTAssertFalse(c.isHumanTurn)

        c.revealCurtain()
        XCTAssertNil(c.passAndPlayCurtainFor)
        let blackOffers = try XCTUnwrap(c.activeDraftView).offers.map(\.definition.id)
        XCTAssertNotEqual(whiteOffers, blackOffers, "each color rolls its own offers")

        c.pickDraft(slot: 1)
        XCTAssertEqual(c.state.phase, .play)
        XCTAssertEqual(c.state[player: .white].augments.first?.id, whiteOffers[0])
        XCTAssertEqual(c.state[player: .black].augments.first?.id, blackOffers[1])
        XCTAssertEqual(c.passAndPlayCurtainFor, .white, "back to White for move one")
        XCTAssertFalse(c.isHumanTurn)
        c.revealCurtain()
        XCTAssertTrue(c.isHumanTurn)
    }

    /// D10: draft picks are private, so the curtain covers a draft handoff even when
    /// "Hide board between turns" is off.
    func testHotSeatDraftHandoffCurtainsEvenWhenHidingIsOff() {
        let c = duel(settings: settings(curtain: false), drafts: true, engine: richEngine())
        c.pickDraft(slot: 0)
        XCTAssertEqual(c.passAndPlayCurtainFor, .black)
        XCTAssertNil(c.activeDraftView, "black's offers stay hidden until she takes the device")
        c.updateSettings(settings(curtain: false))
        XCTAssertEqual(c.passAndPlayCurtainFor, .black, "turning hiding off never exposes a private pick")
        c.revealCurtain()
        XCTAssertEqual(c.activeHumanColor, .black)
        XCTAssertNotNil(c.activeDraftView)
    }

    /// D10: once the draft is done, normal move handoffs show no curtain when hiding is off.
    func testMoveHandoffsHaveNoCurtainWhenHidingIsOff() {
        let c = duel(settings: settings(curtain: false), drafts: true, engine: richEngine())
        c.pickDraft(slot: 0)
        c.revealCurtain()
        c.pickDraft(slot: 0)
        XCTAssertEqual(c.state.phase, .play)
        XCTAssertNil(c.passAndPlayCurtainFor, "draft finished: back to white without a curtain")
        XCTAssertEqual(c.activeHumanColor, .white)
        tapMove(c, "e2", "e4")
        XCTAssertNil(c.passAndPlayCurtainFor)
        XCTAssertEqual(c.activeHumanColor, .black)
        XCTAssertTrue(c.isHumanTurn)
    }

    func testHidingDefaultsOff() {
        XCTAssertFalse(GameSettings().passAndPlayCurtain)
    }

    func testHotSeatRerollKeepsTheSamePlayerActive() {
        let c = duel(settings: settings(curtain: true), drafts: true, engine: richEngine())
        c.rerollDraft(slot: 2)
        XCTAssertNil(c.passAndPlayCurtainFor)
        XCTAssertEqual(c.activeHumanColor, .white)
    }

    func testHotSeatDraftTimeoutHandsOver() {
        let c = duel(settings: settings(curtain: true), drafts: true, engine: richEngine())
        c.tick(elapsedMs: 25_000)
        XCTAssertEqual(c.passAndPlayCurtainFor, .black)
        XCTAssertEqual(c.state.draft?[.white].timedOut, true)
        c.tick(elapsedMs: 10_000)
        XCTAssertEqual(c.liveDraftRemainingMs, 25_000, "no ticking behind the curtain")
    }
}
