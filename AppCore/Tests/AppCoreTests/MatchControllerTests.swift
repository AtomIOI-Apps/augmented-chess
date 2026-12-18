import Foundation
import XCTest
import ChessCore
@testable import AppCore

// MARK: - Fixtures

/// A do-nothing augment, so drafts have enough candidates per tier for 3 offers + rerolls
/// (the shipping catalog only has one augment per tier).
private struct TestAugment: AugmentBehavior {
    var definition: AugmentDefinition
    init(_ id: String, _ tier: AugmentTier) {
        definition = AugmentDefinition(id: AugmentID(id), name: id, tier: tier,
                                       archetype: .boardControl, summary: "test augment")
    }
}

private func richEngine() -> ChessEngine {
    var extra: [any AugmentBehavior] = []
    for tier in AugmentTier.allCases {
        for i in 0..<5 { extra.append(TestAugment("test-\(tier.rawValue)-\(i)", tier)) }
    }
    return ChessEngine(catalog: AugmentCatalog.standard.adding(extra))
}

private let kingCaptureFEN = "4k3/8/8/8/8/8/4R3/4K3 w - - 0 1"
private let promotionFEN = "4k3/P7/8/8/8/8/8/4K3 w - - 0 1"
private let captureFEN = "4k3/8/8/3p4/4P3/8/8/4K3 w - - 0 1"

private func settings(curtain: Bool = false, turn: Bool = true, confirm: Bool = false,
                      autoQueen: Bool = true) -> GameSettings {
    var s = GameSettings()
    s.passAndPlayCurtain = curtain
    s.turnBoardToPlayer = turn
    s.confirmMoves = confirm
    s.autoQueen = autoQueen
    return s
}

private func makeSetup(mode: GameMode = .casual, bot: BotProfile? = BotRoster.all[0],
                       style: DraftStyle = .classic, time: TimeControl = .untimed,
                       white: Bool = true, seed: UInt64 = 42) -> MatchSetup {
    MatchSetup(mode: mode, opponent: mode == .duel ? nil : bot,
               opponentName: mode == .duel ? "Morgan" : (bot?.name ?? "Bot"),
               playerName: "Rowan", timeControl: time, draftStyle: style,
               playedWhite: white, seed: seed)
}

private func makeConfig(_ setup: MatchSetup, fen: String? = nil, drafts: Bool = false,
                        maxPlies: Int? = nil) -> MatchConfig {
    var rules = RuleConfig()
    rules.maxPlies = maxPlies
    return MatchConfig(seed: MatchSeed(setup.seed ?? 1), rules: rules, clock: setup.timeControl.clock,
                       draft: drafts ? setup.draftStyle.draftConfig : .none, startFEN: fen, augmentPool: nil)
}

@MainActor
private func duel(fen: String? = nil, time: TimeControl = .untimed, settings s: GameSettings = settings(),
                  drafts: Bool = false, maxPlies: Int? = nil, engine: ChessEngine = ChessEngine()) -> MatchController {
    let setup = makeSetup(mode: .duel, time: time)
    return MatchController(setup: setup, settings: s,
                           config: makeConfig(setup, fen: fen, drafts: drafts, maxPlies: maxPlies), engine: engine)
}

@MainActor
private func vsBot(mode: GameMode = .casual, bot: BotProfile = BotRoster.all[0], fen: String? = nil,
                   drafts: Bool = false, style: DraftStyle = .classic, time: TimeControl = .untimed,
                   white: Bool = true, settings s: GameSettings = settings(), maxPlies: Int? = nil,
                   engine: ChessEngine = ChessEngine()) -> MatchController {
    let setup = makeSetup(mode: mode, bot: bot, style: style, time: time, white: white)
    return MatchController(setup: setup, settings: s,
                           config: makeConfig(setup, fen: fen, drafts: drafts, maxPlies: maxPlies), engine: engine)
}

@MainActor
private func tapMove(_ c: MatchController, _ from: String, _ to: String) {
    c.tapSquare(.named(from))
    c.tapSquare(.named(to))
}

// MARK: - BotPlayer

final class BotPlayerTests: XCTestCase {
    func testStrengthIsClamped() {
        XCTAssertEqual(BotPlayer(strength: -3).strength, 1)
        XCTAssertEqual(BotPlayer(strength: 0).strength, 1)
        XCTAssertEqual(BotPlayer(strength: 3).strength, 3)
        XCTAssertEqual(BotPlayer(strength: 99).strength, 5)
        for bot in BotRoster.all {
            XCTAssertEqual(BotPlayer(profile: bot).strength, bot.strength)
        }
    }

    func testDraftActionsAreLegalAndApplyForEveryStrength() throws {
        let engine = richEngine()
        for strength in 1...5 {
            let bot = BotPlayer(strength: strength, engine: engine)
            for style in DraftStyle.allCases {
                var cfg = makeConfig(makeSetup(style: style), drafts: true)
                cfg.seed = MatchSeed(UInt64(100 + strength))
                var state = try engine.newMatch(cfg)
                XCTAssertNotNil(state.draft)
                for color in PlayerColor.allCases {
                    let action = try XCTUnwrap(bot.chooseAction(in: state, for: color),
                                               "strength \(strength) \(style) \(color)")
                    XCTAssertTrue(action.isDraftAction)
                    XCTAssertTrue(engine.legalActions(state, for: color).contains(action))
                    try engine.apply(action, by: color, to: &state)
                }
            }
        }
    }

    func testBotAlwaysFinishesItsDraft() throws {
        let engine = richEngine()
        for strength in 1...5 {
            let bot = BotPlayer(strength: strength, engine: engine)
            var state = try engine.newMatch(makeConfig(makeSetup(), drafts: true))
            var guardCount = 0
            while case .draft(let d) = state.phase, !d[.white].locked {
                guardCount += 1
                XCTAssertLessThan(guardCount, 10, "strength \(strength) never locked")
                if guardCount >= 10 { break }
                let action = try XCTUnwrap(bot.chooseAction(in: state, for: .white))
                try engine.apply(action, by: .white, to: &state)
            }
            XCTAssertTrue(state.draft?[.white].locked ?? true)
        }
    }

    func testSingleOptionDraftReturnsThatOption() throws {
        // The shipping catalog has one augment per tier: exactly one offer and no rerolls.
        let engine = ChessEngine()
        let state = try engine.newMatch(makeConfig(makeSetup(), drafts: true))
        for strength in 1...5 {
            XCTAssertEqual(BotPlayer(strength: strength, engine: engine).chooseAction(in: state, for: .white),
                           .draftPick(slot: 0))
        }
    }

    func testPlayActionIsLegalForEveryStrength() throws {
        let engine = ChessEngine()
        let state = try engine.newMatch(makeConfig(makeSetup()))
        for strength in 1...5 {
            let bot = BotPlayer(strength: strength, engine: engine)
            let action = try XCTUnwrap(bot.chooseAction(in: state, for: .white), "strength \(strength)")
            XCTAssertTrue(engine.legalActions(state, for: .white).contains(action))
            XCTAssertNoThrow(try engine.applying(action, by: .white, to: state))
        }
    }

    func testNoActionWhenNotItsTurnOrMatchOver() throws {
        let engine = ChessEngine()
        let bot = BotPlayer(strength: 3, engine: engine)
        var state = try engine.newMatch(makeConfig(makeSetup()))
        XCTAssertNil(bot.chooseAction(in: state, for: .black))
        state.finish(winner: .white, reason: .kingCaptured)
        XCTAssertNil(bot.chooseAction(in: state, for: .white))
    }

    func testDeterministicForSameStateAndSalt() throws {
        let engine = richEngine()
        let draftState = try engine.newMatch(makeConfig(makeSetup(), drafts: true))
        let playState = try engine.newMatch(makeConfig(makeSetup()))
        for strength in 1...5 {
            let a = BotPlayer(strength: strength, engine: engine)
            let b = BotPlayer(strength: strength, engine: engine)
            XCTAssertEqual(a.chooseAction(in: draftState, for: .white), b.chooseAction(in: draftState, for: .white))
            XCTAssertEqual(a.chooseAction(in: playState, for: .white), b.chooseAction(in: playState, for: .white))
            XCTAssertEqual(a.chooseAction(in: playState, for: .white, salt: 9),
                           b.chooseAction(in: playState, for: .white, salt: 9))
        }
    }

    func testSaltAndSeedVaryWeakBotChoices() throws {
        let engine = ChessEngine()
        var openings = Set<Action>()
        let bot = BotPlayer(strength: 1, engine: engine)
        for seed in 1...40 {
            var cfg = makeConfig(makeSetup())
            cfg.seed = MatchSeed(UInt64(seed))
            let state = try engine.newMatch(cfg)
            if let a = bot.chooseAction(in: state, for: .white) { openings.insert(a) }
        }
        XCTAssertGreaterThan(openings.count, 1, "a noisy bot should not play one fixed opening")
    }

    func testTakesImmediateKingCapture() throws {
        let engine = ChessEngine()
        let state = try engine.newMatch(makeConfig(makeSetup(), fen: kingCaptureFEN))
        let win = Action.move(Move(from: .named("e2"), to: .named("e8"), motion: .slide))
        XCTAssertTrue(engine.legalActions(state, for: .white).contains(win))
        for strength in 2...5 {
            let chosen = BotPlayer(strength: strength, engine: engine).chooseAction(in: state, for: .white)
            let next = try engine.applying(try XCTUnwrap(chosen), by: .white, to: state)
            XCTAssertEqual(next.outcome?.winner, .white, "strength \(strength) missed a king capture")
        }
    }

    func testStrongBotsTakeAHangingQueen() throws {
        let engine = ChessEngine()
        let state = try engine.newMatch(makeConfig(makeSetup(), fen: "4k3/8/8/3q4/8/8/8/3RK3 w - - 0 1"))
        for strength in 3...5 {
            let chosen = try XCTUnwrap(BotPlayer(strength: strength, engine: engine).chooseAction(in: state, for: .white))
            guard case .move(let m) = chosen else { return XCTFail("expected a move") }
            XCTAssertEqual(m.to, Square.named("d5"), "strength \(strength) should win the queen")
        }
    }

    func testEvaluationIsAntisymmetricAtStart() throws {
        let engine = ChessEngine()
        let state = try engine.newMatch(makeConfig(makeSetup()))
        let bot = BotPlayer(strength: 3, engine: engine)
        XCTAssertEqual(bot.evaluate(state, perspective: .white), -bot.evaluate(state, perspective: .black))
    }

    func testFullEngineGamesTerminateAtEveryStrength() throws {
        let engine = richEngine()
        for strength in 1...5 {
            let white = BotPlayer(strength: strength, engine: engine)
            let black = BotPlayer(strength: 1, engine: engine)
            var cfg = makeConfig(makeSetup(style: .goldRush), drafts: true, maxPlies: 8)
            cfg.seed = MatchSeed(UInt64(7 * strength))
            var state = try engine.newMatch(cfg)
            var steps = 0
            while !state.isOver, steps < 200 {
                steps += 1
                var progressed = false
                for color in engine.actors(state) {
                    let bot = color == .white ? white : black
                    guard let action = bot.chooseAction(in: state, for: color) else { continue }
                    try engine.apply(action, by: color, to: &state)
                    progressed = true
                    break
                }
                XCTAssertTrue(progressed, "no actor could act at strength \(strength)")
                if !progressed { break }
            }
            XCTAssertTrue(state.isOver, "game at strength \(strength) did not finish")
            XCTAssertEqual(state.outcome?.reason, .maxPlies)
        }
    }
}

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
        XCTAssertEqual(c.activeDraftView?.offers.count, 1, "shipping catalog has a single prismatic augment")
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
        let c = vsBot(drafts: true, style: .classic)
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

    func testHotSeatDraftWithoutCurtainOnlySwitchesPicker() {
        let c = duel(settings: settings(curtain: false), drafts: true, engine: richEngine())
        c.pickDraft(slot: 0)
        XCTAssertNil(c.passAndPlayCurtainFor)
        XCTAssertEqual(c.activeHumanColor, .black)
        XCTAssertNotNil(c.activeDraftView)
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

@MainActor
final class MatchControllerPlayTests: XCTestCase {
    func testSelectMoveAndAnimationState() throws {
        let c = duel()
        let seq = c.moveSequence
        c.tapSquare(.named("e2"))
        XCTAssertEqual(c.selectedSquare, .named("e2"))
        XCTAssertEqual(Set(c.moveHints.map(\.to)), [.named("e3"), .named("e4")])
        XCTAssertTrue(c.moveHints.allSatisfy { !$0.isCapture })
        c.tapSquare(.named("e4"))
        XCTAssertNil(c.selectedSquare)
        XCTAssertTrue(c.moveHints.isEmpty)
        XCTAssertEqual(c.moveSequence, seq + 1)
        XCTAssertEqual(c.state.sideToMove, .black)
        XCTAssertEqual(c.state.position[.named("e4")]?.kind, .pawn)
        XCTAssertNil(c.state.position[.named("e2")])
        let event = try XCTUnwrap(c.lastStepEvents.first)
        XCTAssertEqual(c.lastStepEvents.count, 1)
        XCTAssertEqual(event.mover, .white)
        XCTAssertEqual(event.move.from, Square.named("e2"))
        XCTAssertEqual(event.landedOn, Square.named("e4"))
        XCTAssertNil(event.captured)
        XCTAssertEqual(c.lastActionMover, .white)
        XCTAssertTrue(c.projection.squares[Square.named("e4").index].overlays.contains(.lastMoveTo))
        XCTAssertTrue(c.projection.squares[Square.named("e2").index].overlays.contains(.lastMoveFrom))
    }

    func testSelectionRules() {
        let c = duel()
        c.tapSquare(.named("e5"))                       // empty
        XCTAssertNil(c.selectedSquare)
        c.tapSquare(.named("e7"))                       // opponent piece
        XCTAssertNil(c.selectedSquare)
        c.tapSquare(.named("g1"))
        XCTAssertEqual(c.selectedSquare, .named("g1"))
        XCTAssertEqual(Set(c.moveHints.map(\.to)), [.named("f3"), .named("h3")])
        c.tapSquare(.named("b1"))                       // switch selection
        XCTAssertEqual(c.selectedSquare, .named("b1"))
        c.tapSquare(.named("b1"))                       // tap again deselects
        XCTAssertNil(c.selectedSquare)
        XCTAssertTrue(c.moveHints.isEmpty)
        c.tapSquare(.named("g1"))
        c.tapSquare(.named("e5"))                       // illegal destination clears
        XCTAssertNil(c.selectedSquare)
        XCTAssertEqual(c.moveSequence, 0)
        c.tapSquare(.named("a1"))                       // a blocked rook can still be selected
        XCTAssertEqual(c.selectedSquare, .named("a1"))
        XCTAssertTrue(c.moveHints.isEmpty)
    }

    func testCaptureProducesEventAndHud() throws {
        let c = duel(fen: captureFEN)
        c.tapSquare(.named("e4"))
        let hint = try XCTUnwrap(c.moveHints.first { $0.to == Square.named("d5") })
        XCTAssertTrue(hint.isCapture)
        XCTAssertFalse(hint.capturesKing)
        c.tapSquare(.named("d5"))
        XCTAssertEqual(c.moveSequence, 1)
        let event = try XCTUnwrap(c.lastStepEvents.first)
        XCTAssertEqual(event.captured?.kind, .pawn)
        XCTAssertEqual(event.capturedOn, Square.named("d5"))
        XCTAssertEqual(c.hud(for: .white).captured, [.pawn])
        XCTAssertTrue(c.hud(for: .black).captured.isEmpty)
        XCTAssertEqual(c.state.position[.named("d5")]?.color, .white)
    }

    func testSequenceIncreasesPerAction() {
        let c = duel()
        tapMove(c, "e2", "e4")
        tapMove(c, "e7", "e5")
        tapMove(c, "g1", "f3")
        XCTAssertEqual(c.moveSequence, 3)
        XCTAssertEqual(c.state.turnsTaken, 3)
        XCTAssertEqual(c.lastActionMover, .white)
        XCTAssertEqual(c.state.sideToMove, .black)
    }

    func testBotTurnBlocksHumanTapsAndBotReplies() throws {
        let c = vsBot()
        tapMove(c, "e2", "e4")
        XCTAssertEqual(c.state.sideToMove, .black)
        XCTAssertFalse(c.isHumanTurn)
        XCTAssertTrue(c.needsBotAction)
        c.tapSquare(.named("e7"))
        XCTAssertNil(c.selectedSquare, "not the human's turn")
        XCTAssertNil(c.passAndPlayCurtainFor, "no curtain against a bot")

        XCTAssertTrue(c.performBotActionIfNeeded())
        XCTAssertEqual(c.moveSequence, 2)
        XCTAssertEqual(c.lastActionMover, .black)
        XCTAssertEqual(c.state.sideToMove, .white)
        XCTAssertTrue(c.isHumanTurn)
        XCTAssertFalse(c.needsBotAction)
        XCTAssertFalse(c.performBotActionIfNeeded())
        XCTAssertEqual(c.moveSequence, 2)
    }

    func testKingCaptureEndsMatchWithWin() {
        let c = vsBot(mode: .casual, fen: kingCaptureFEN)
        tapMove(c, "e2", "e8")
        XCTAssertTrue(c.isFinished)
        XCTAssertEqual(c.state.outcome?.reason, .kingCaptured)
        XCTAssertEqual(c.winnerColor, .white)
        XCTAssertEqual(c.matchResult, .win)
        XCTAssertEqual(c.endReason, .kingCaptured)
        XCTAssertFalse(c.isHumanTurn)
        XCTAssertFalse(c.needsBotAction)
        XCTAssertEqual(c.projection.phase, .over)
        c.tapSquare(.named("e1"))
        XCTAssertNil(c.selectedSquare)
    }

    func testBlackHumanLosesToKingCapture() {
        let c = vsBot(fen: "4k3/4r3/8/8/8/8/8/4K3 b - - 0 1", white: false)
        XCTAssertTrue(c.isHumanTurn)
        tapMove(c, "e7", "e1")
        XCTAssertEqual(c.winnerColor, .black)
        XCTAssertEqual(c.matchResult, .win)

        let d = vsBot(fen: "4k3/8/8/8/8/8/4R3/4K3 w - - 0 1", white: false)
        XCTAssertTrue(d.needsBotAction)
        XCTAssertTrue(d.performBotActionIfNeeded())
        XCTAssertTrue(d.isFinished, "the bot takes the undefended king")
        XCTAssertEqual(d.matchResult, .loss)
        XCTAssertEqual(d.endReason, .kingCaptured)
    }

    func testMoveLimitMapsToDraw() {
        let c = duel(maxPlies: 2)
        tapMove(c, "e2", "e4")
        XCTAssertFalse(c.isFinished)
        tapMove(c, "e7", "e5")
        XCTAssertTrue(c.isFinished)
        XCTAssertEqual(c.endReason, .moveLimit)
        XCTAssertNil(c.winnerColor)
        XCTAssertEqual(c.matchResult, .draw)
    }

    func testAbilityActivationRejectedWhenNotAvailable() {
        let c = duel()
        c.activateAbility(AbilityActivation(source: "nonexistent"))
        XCTAssertEqual(c.moveSequence, 0)
        XCTAssertEqual(c.state.turnsTaken, 0)
        XCTAssertTrue(c.isHumanTurn)
    }

    func testRichStartingPositionHasNoTilesOrOverlaysBeforeAMove() {
        let c = duel()
        XCTAssertTrue(c.projection.squares.allSatisfy { $0.overlays.isEmpty })
    }
}

@MainActor
final class MatchControllerPromotionTests: XCTestCase {
    func testAutoQueen() {
        let c = duel(fen: promotionFEN, settings: settings(autoQueen: true))
        tapMove(c, "a7", "a8")
        XCTAssertNil(c.pendingPromotion)
        XCTAssertEqual(c.state.position[.named("a8")]?.kind, .queen)
        XCTAssertEqual(c.moveSequence, 1)
    }

    func testManualPromotionChoices() throws {
        let c = duel(fen: promotionFEN, settings: settings(autoQueen: false))
        c.tapSquare(.named("a7"))
        c.tapSquare(.named("a8"))
        let pending = try XCTUnwrap(c.pendingPromotion)
        XCTAssertEqual(pending.from, Square.named("a7"))
        XCTAssertEqual(pending.to, Square.named("a8"))
        XCTAssertEqual(pending.choices, [.queen, .rook, .bishop, .knight])
        XCTAssertEqual(pending.hints.count, 4)
        XCTAssertEqual(c.moveSequence, 0)

        c.tapSquare(.named("h1"))                       // taps are ignored while the modal is up
        XCTAssertNotNil(c.pendingPromotion)
        c.choosePromotion(.king)                        // not offered
        XCTAssertNotNil(c.pendingPromotion)

        c.choosePromotion(.knight)
        XCTAssertNil(c.pendingPromotion)
        XCTAssertEqual(c.state.position[.named("a8")]?.kind, .knight)
        XCTAssertEqual(c.moveSequence, 1)
        XCTAssertEqual(c.lastStepEvents.first?.move.promotion, .knight)
    }

    func testCancelPromotionKeepsSelection() {
        let c = duel(fen: promotionFEN, settings: settings(autoQueen: false))
        tapMove(c, "a7", "a8")
        XCTAssertNotNil(c.pendingPromotion)
        c.cancelPromotion()
        XCTAssertNil(c.pendingPromotion)
        XCTAssertEqual(c.selectedSquare, .named("a7"))
        XCTAssertEqual(c.moveSequence, 0)
        c.choosePromotion(.queen)                       // nothing pending: no-op
        XCTAssertEqual(c.moveSequence, 0)
        c.tapSquare(.named("a8"))                       // choose again
        c.choosePromotion(.rook)
        XCTAssertEqual(c.state.position[.named("a8")]?.kind, .rook)
    }

    func testPromotionWithConfirmMovesWaitsForConfirmation() throws {
        let c = duel(fen: promotionFEN, settings: settings(confirm: true, autoQueen: false))
        tapMove(c, "a7", "a8")
        c.choosePromotion(.bishop)
        let pending = try XCTUnwrap(c.pendingConfirmMove)
        XCTAssertEqual(pending.promotion, .bishop)
        XCTAssertEqual(c.moveSequence, 0)
        c.confirmPendingMove()
        XCTAssertEqual(c.state.position[.named("a8")]?.kind, .bishop)
        XCTAssertEqual(c.moveSequence, 1)
    }
}

@MainActor
final class MatchControllerConfirmTests: XCTestCase {
    func testConfirmByRetappingDestination() throws {
        let c = duel(settings: settings(confirm: true))
        tapMove(c, "e2", "e4")
        XCTAssertEqual(c.moveSequence, 0)
        XCTAssertEqual(c.pendingConfirmMove?.to, Square.named("e4"))
        XCTAssertEqual(c.selectedSquare, .named("e2"))
        XCTAssertEqual(c.state.turnsTaken, 0)
        c.tapSquare(.named("e4"))
        XCTAssertNil(c.pendingConfirmMove)
        XCTAssertEqual(c.moveSequence, 1)
        XCTAssertEqual(c.state.position[.named("e4")]?.kind, .pawn)
    }

    func testConfirmButtonAndCancel() {
        let c = duel(settings: settings(confirm: true))
        tapMove(c, "d2", "d4")
        c.cancelPendingMove()
        XCTAssertNil(c.pendingConfirmMove)
        XCTAssertEqual(c.selectedSquare, .named("d2"))
        XCTAssertEqual(c.moveSequence, 0)
        c.confirmPendingMove()                          // nothing pending
        XCTAssertEqual(c.moveSequence, 0)
        c.tapSquare(.named("d3"))
        c.confirmPendingMove()
        XCTAssertEqual(c.moveSequence, 1)
        XCTAssertEqual(c.state.position[.named("d3")]?.kind, .pawn)
    }

    func testTappingElsewhereRetargetsOrCancels() {
        let c = duel(settings: settings(confirm: true))
        tapMove(c, "e2", "e4")
        c.tapSquare(.named("e3"))                       // another legal destination: restage
        XCTAssertEqual(c.pendingConfirmMove?.to, Square.named("e3"))
        c.tapSquare(.named("a5"))                       // somewhere pointless: cancel
        XCTAssertNil(c.pendingConfirmMove)
        XCTAssertNil(c.selectedSquare)
        XCTAssertEqual(c.moveSequence, 0)
    }

    func testDisablingConfirmMovesClearsPending() {
        let c = duel(settings: settings(confirm: true))
        tapMove(c, "e2", "e4")
        XCTAssertNotNil(c.pendingConfirmMove)
        c.updateSettings(settings(confirm: false))
        XCTAssertNil(c.pendingConfirmMove)
        XCTAssertFalse(c.settings.confirmMoves)
        XCTAssertEqual(c.selectedSquare, .named("e2"), "selection survives the settings change")
        c.tapSquare(.named("e4"))                       // now plays directly
        XCTAssertEqual(c.moveSequence, 1)
    }

    func testPendingMoveDoesNotChargeUntilConfirmed() {
        let c = duel(time: .bullet1, settings: settings(confirm: true))
        c.tick(elapsedMs: 4_000)
        tapMove(c, "e2", "e4")
        c.tick(elapsedMs: 1_000)
        c.tapSquare(.named("e4"))
        XCTAssertEqual(c.state[player: .white].clockMs, 60_000 - 5_000)
    }
}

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
