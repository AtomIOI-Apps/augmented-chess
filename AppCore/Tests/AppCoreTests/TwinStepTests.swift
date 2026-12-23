import XCTest
import ChessCore
@testable import AppCore

@MainActor
private func arm(_ c: MatchController, _ colors: [PlayerColor] = [.white]) {
    for color in colors {
        c.state[player: color].augments = [OwnedAugment(id: TwinStep.id, stage: 0)]
        c.state.updateAugment(TwinStep.id, owner: color) { $0.usesRemaining = 1 }
    }
}

private let twoPawnsFEN = "4k3/8/8/8/8/4P3/3P4/4K3 w - - 0 1"
private let latePromotionFEN = "4k3/P7/8/8/8/8/7P/4K3 w - - 0 1"

@MainActor
final class TwinStepInputTests: XCTestCase {
    private func targets(_ c: MatchController) -> Set<String> { Set(c.moveHints.map(\.to.name)) }

    func testTwoStepsCommitOneTurn() {
        let c = duel()
        XCTAssertFalse(c.twinStepAvailable)
        c.beginTwinStep()
        XCTAssertNil(c.twinStep)
        arm(c)
        XCTAssertTrue(c.twinStepAvailable)
        c.beginTwinStep()
        XCTAssertNotNil(c.twinStep)

        c.tapSquare(.named("b1"))
        XCTAssertNil(c.selectedSquare, "only Pawns")
        XCTAssertNotNil(c.twinStep)

        let before = c.state.position
        tapMove(c, "e2", "e4")
        XCTAssertEqual(c.twinStep?.first?.uci, "e2e4")
        XCTAssertEqual(c.state.position, before, "the board waits for the second step")
        XCTAssertNil(c.selectedSquare)
        XCTAssertEqual(c.moveSequence, 0)

        c.tapSquare(.named("e2"))
        XCTAssertNil(c.twinStep?.first, "tapping the first Pawn takes it back")
        tapMove(c, "e2", "e4")
        tapMove(c, "d2", "d4")
        XCTAssertNil(c.twinStep)
        XCTAssertEqual(c.state.position[.named("e4")]?.kind, .pawn)
        XCTAssertEqual(c.state.position[.named("d4")]?.kind, .pawn)
        XCTAssertEqual(c.lastStepEvents.count, 2)
        XCTAssertEqual(c.moveSequence, 1)
        XCTAssertEqual(c.state.sideToMove, .black)
        XCTAssertFalse(c.twinStepAvailable)

        tapMove(c, "a7", "a6")
        XCTAssertFalse(c.twinStepAvailable, "one use")
    }

    func testSecondStepMayEnterTheSquareTheFirstLeft() {
        let c = duel(fen: twoPawnsFEN)
        arm(c)
        c.beginTwinStep()
        tapMove(c, "e3", "e4")
        c.tapSquare(.named("d2"))
        XCTAssertEqual(targets(c), ["d3", "d4"])
        c.tapSquare(.named("d3"))
        XCTAssertEqual(c.state.position[.named("d3")]?.kind, .pawn)
        XCTAssertEqual(c.state.position[.named("e4")]?.kind, .pawn)
    }

    func testCancelAndOtherPathsLeaveNoMode() {
        let c = duel()
        arm(c)
        c.beginTwinStep()
        tapMove(c, "e2", "e4")
        c.cancelTwinStep()
        XCTAssertNil(c.twinStep)
        tapMove(c, "d2", "d4")
        XCTAssertEqual(c.state.sideToMove, .black)
        XCTAssertEqual(c.state.position[.named("e2")]?.kind, .pawn)

        let resigned = duel()
        arm(resigned)
        resigned.beginTwinStep()
        tapMove(resigned, "e2", "e4")
        resigned.resign()
        XCTAssertNil(resigned.twinStep)
        XCTAssertFalse(resigned.twinStepAvailable)

        let timed = duel(time: .blitz3)
        arm(timed)
        timed.beginTwinStep()
        tapMove(timed, "e2", "e4")
        timed.tick(elapsedMs: 100_000_000)
        XCTAssertEqual(timed.endReason, .timeout)
        XCTAssertNil(timed.twinStep)
        XCTAssertEqual(timed.state.position[.named("e2")]?.kind, .pawn)
    }

    func testPromotionOnEitherStep() {
        for promotionFirst in [true, false] {
            let c = duel(fen: latePromotionFEN, settings: settings(autoQueen: false))
            arm(c)
            c.beginTwinStep()
            if !promotionFirst { tapMove(c, "h2", "h3") }
            tapMove(c, "a7", "a8")
            XCTAssertNotNil(c.pendingPromotion)
            c.choosePromotion(.knight)
            if promotionFirst {
                XCTAssertEqual(c.twinStep?.first?.promotion, .knight)
                tapMove(c, "h2", "h3")
            }
            XCTAssertNil(c.twinStep)
            XCTAssertEqual(c.state.position[.named("a8")]?.kind, .knight)
            XCTAssertEqual(c.state.position[.named("h3")]?.kind, .pawn)
        }
    }

    func testConfirmAsksOnceForThePair() {
        let c = duel(settings: settings(confirm: true))
        arm(c)
        c.beginTwinStep()
        tapMove(c, "e2", "e4")
        XCTAssertNil(c.pendingConfirmMove)
        tapMove(c, "d2", "d4")
        XCTAssertNotNil(c.pendingConfirmMove)
        XCTAssertEqual(c.moveSequence, 0)
        c.cancelPendingMove()
        XCTAssertEqual(c.twinStep?.first?.uci, "e2e4")
        c.tapSquare(.named("d4"))
        c.confirmPendingMove()
        XCTAssertNil(c.twinStep)
        XCTAssertEqual(c.lastStepEvents.count, 2)
    }

    func testPassAndPlayBothSidesAndCurtain() {
        let c = duel(settings: settings(curtain: true))
        arm(c, [.white, .black])
        c.beginTwinStep()
        tapMove(c, "e2", "e4")
        tapMove(c, "d2", "d4")
        XCTAssertNil(c.twinStep)
        XCTAssertFalse(c.twinStepAvailable, "curtain up")
        c.revealCurtain()
        XCTAssertTrue(c.twinStepAvailable)
        c.beginTwinStep()
        tapMove(c, "e7", "e5")
        tapMove(c, "d7", "d5")
        XCTAssertEqual(c.state.turnsTaken, 2)
    }

    func testNotAvailableOnTheBotsTurn() {
        let c = vsBot(white: false)
        arm(c, [.white, .black])
        XCTAssertFalse(c.twinStepAvailable)
        c.beginTwinStep()
        XCTAssertNil(c.twinStep)
    }
}

final class TwinStepBotTests: XCTestCase {
    private func armed(_ config: MatchConfig, engine: ChessEngine) throws -> MatchState {
        var s = try engine.newMatch(config)
        for color in PlayerColor.allCases {
            s[player: color].augments = [OwnedAugment(id: TwinStep.id, stage: 0)]
            s.updateAugment(TwinStep.id, owner: color) { $0.usesRemaining = 1 }
        }
        return s
    }

    func testStillTakesAnOrdinaryWinningCapture() throws {
        let engine = ChessEngine()
        let fen = "4k3/8/8/3q4/4P3/8/PPP5/4K3 w - - 0 1"
        let s = try armed(makeConfig(makeSetup(), fen: fen), engine: engine)
        for strength in 3...5 {
            let action = BotPlayer(strength: strength, engine: engine).chooseAction(in: s, for: .white)
            guard case .move(let m) = action else {
                XCTFail("strength \(strength) played \(String(describing: action))")
                continue
            }
            XCTAssertEqual(m.uci, "e4d5", "strength \(strength)")
        }
    }

    func testSpendsTheCardOnADoubleCapture() throws {
        let engine = ChessEngine()
        let fen = "4k3/8/8/1n4r1/P6P/8/8/4K3 w - - 0 1"
        let s = try armed(makeConfig(makeSetup(), fen: fen), engine: engine)
        for strength in 3...5 {
            let action = BotPlayer(strength: strength, engine: engine).chooseAction(in: s, for: .white)
            guard case .multiMove(let mm) = action else {
                XCTFail("strength \(strength) played \(String(describing: action))")
                continue
            }
            XCTAssertEqual(Set(mm.steps.map(\.uci)), ["a4b5", "h4g5"])
        }
    }

    func testGamesStayLegalToTheEndAtAllStrengths() throws {
        let engine = ChessEngine()
        for strength in 1...5 {
            let bot = BotPlayer(strength: strength, engine: engine)
            var config = makeConfig(makeSetup(), maxPlies: 40)
            config.seed = MatchSeed(UInt64(strength))
            var s = try armed(config, engine: engine)
            while !s.isOver {
                let color = s.sideToMove
                let action = try XCTUnwrap(bot.chooseAction(in: s, for: color))
                XCTAssertTrue(engine.legalActions(s, for: color).contains(action))
                try engine.apply(action, by: color, to: &s)
            }
        }
    }
}
