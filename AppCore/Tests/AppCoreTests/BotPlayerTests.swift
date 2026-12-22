import Foundation
import XCTest
import ChessCore
@testable import AppCore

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
        // Single augment in the tier: exactly one offer and no rerolls.
        let engine = ChessEngine(catalog: AugmentCatalog([ForwardMarch()]))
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
