import XCTest
import ChessCore
@testable import AppCore

@MainActor
private func give(_ c: MatchController, _ ids: [AugmentID], to colors: [PlayerColor] = [.white]) {
    for color in colors {
        c.state[player: color].augments = ids.map { OwnedAugment(id: $0, stage: 0) }
        if ids.contains(DoubleTime.id) {
            c.state.updateAugment(DoubleTime.id, owner: color) { $0.counters[DoubleTime.turnsKey] = 4 }
        }
        if ids.contains(TwinStep.id) {
            c.state.updateAugment(TwinStep.id, owner: color) { $0.usesRemaining = 1 }
        }
    }
}

@MainActor
private func kind(_ c: MatchController, _ square: String) -> PieceKind? { c.state.position[.named(square)]?.kind }

@MainActor
private func marks(_ c: MatchController, _ square: String) -> [SquareOverlay] {
    c.projection.squares[Square.named(square).index].overlays
        .filter { $0 == .lastMoveFrom || $0 == .lastMoveTo }
}

@MainActor
final class DoubleTimeInputTests: XCTestCase {
    func testFullPairForBothColoursAndTheSamePieceTwice() {
        let c = duel()
        XCTAssertNil(c.twoStep)
        give(c, [DoubleTime.id], to: [.white, .black])
        XCTAssertEqual(c.twoStep?.source, DoubleTime.id)
        XCTAssertNil(c.twinStep)
        let before = c.state.position
        tapMove(c, "e2", "e4")
        XCTAssertEqual(c.twoStep?.first?.uci, "e2e4")
        XCTAssertEqual(c.twoStep?.firstStep?.landedOn, .named("e4"))
        XCTAssertEqual(c.state.position, before)
        XCTAssertEqual(c.moveSequence, 0)
        tapMove(c, "e4", "e5")
        XCTAssertEqual(kind(c, "e5"), .pawn)
        XCTAssertEqual(c.lastStepEvents.count, 2)
        XCTAssertEqual(c.moveSequence, 1)

        XCTAssertEqual(c.state.sideToMove, .black)
        XCTAssertEqual(c.twoStep?.source, DoubleTime.id)
        XCTAssertNil(c.twoStep?.first)
        tapMove(c, "d7", "d5")
        tapMove(c, "g8", "f6")
        XCTAssertEqual(kind(c, "d5"), .pawn)
        XCTAssertEqual(kind(c, "f6"), .knight)
        XCTAssertEqual(c.state.sideToMove, .white)
        XCTAssertNil(c.twoStep, "spent until the 5th turn again")
    }

    func testThePieceMayReturnToItsStart() {
        let c = duel()
        give(c, [DoubleTime.id])
        tapMove(c, "g1", "f3")
        tapMove(c, "f3", "g1")
        XCTAssertEqual(c.lastStepEvents.count, 2)
        XCTAssertEqual(kind(c, "g1"), .knight)
        XCTAssertEqual(c.state.sideToMove, .black)
    }

    func testJustOneMove() {
        let c = duel(settings: settings(confirm: true))
        give(c, [DoubleTime.id])
        c.playJustOneMove()
        XCTAssertEqual(c.moveSequence, 0, "nothing previewed yet")
        tapMove(c, "g1", "f3")
        XCTAssertNil(c.pendingConfirmMove)
        c.playJustOneMove()
        XCTAssertNil(c.pendingConfirmMove, "it confirms itself")
        XCTAssertEqual(kind(c, "f3"), .knight)
        XCTAssertEqual(c.lastStepEvents.count, 1)
        XCTAssertEqual(c.state.sideToMove, .black)
    }

    func testThePreviewCanBeTakenBack() {
        let c = duel()
        give(c, [DoubleTime.id])
        tapMove(c, "e2", "e4")
        c.tapSquare(.named("e2"))
        XCTAssertNil(c.twoStep?.first, "tapping where the piece came from")
        tapMove(c, "e2", "e4")
        c.takeBackFirstStep()
        XCTAssertNil(c.twoStep?.first, "undo")
        tapMove(c, "e2", "e4")
        c.tapSquare(.named("e4"))
        XCTAssertEqual(c.selectedSquare, .named("e4"))
        c.tapSquare(.named("e4"))
        XCTAssertNil(c.twoStep?.first, "tapping the previewed piece twice")
        XCTAssertNil(c.selectedSquare)
        XCTAssertEqual(c.moveSequence, 0)
        XCTAssertEqual(c.twoStep?.source, DoubleTime.id)
    }

    func testConfirmAsksOnceForThePair() {
        let c = duel(settings: settings(confirm: true))
        give(c, [DoubleTime.id])
        tapMove(c, "e2", "e4")
        XCTAssertNil(c.pendingConfirmMove)
        tapMove(c, "d2", "d4")
        XCTAssertNotNil(c.pendingConfirmMove)
        c.cancelPendingMove()
        XCTAssertEqual(c.twoStep?.first?.uci, "e2e4")
        c.tapSquare(.named("d4"))
        c.confirmPendingMove()
        XCTAssertEqual(c.lastStepEvents.count, 2)
    }

    func testPromotionOnEitherStepBySheetAndAutoQueen() {
        let cases = [(fen: "4k3/P7/8/8/8/8/7P/4K3 w - - 0 1", color: PlayerColor.white,
                      promotion: ("a7", "a8"), other: ("h2", "h3")),
                     (fen: "4k3/7p/8/8/8/8/p7/4K3 b - - 0 1", color: PlayerColor.black,
                      promotion: ("a2", "a1"), other: ("h7", "h6"))]
        for t in cases {
            for promotionFirst in [true, false] {
                for autoQueen in [true, false] {
                    let c = duel(fen: t.fen, settings: settings(autoQueen: autoQueen))
                    give(c, [DoubleTime.id], to: [t.color])
                    if !promotionFirst { tapMove(c, t.other.0, t.other.1) }
                    tapMove(c, t.promotion.0, t.promotion.1)
                    if !autoQueen {
                        XCTAssertNotNil(c.pendingPromotion)
                        c.choosePromotion(.knight)
                    }
                    if promotionFirst { tapMove(c, t.other.0, t.other.1) }
                    XCTAssertEqual(kind(c, t.promotion.1), autoQueen ? .queen : .knight)
                    XCTAssertEqual(kind(c, t.other.1), .pawn)
                    XCTAssertEqual(c.lastStepEvents.count, 2)
                }
            }
        }
    }

    func testASingleMoveMayStillCaptureTheKing() {
        for confirm in [false, true] {
            let c = duel(fen: kingCaptureFEN, settings: settings(confirm: confirm))
            give(c, [DoubleTime.id])
            XCTAssertNotNil(c.twoStep)
            c.tapSquare(.named("e2"))
            XCTAssertTrue(c.moveHints.contains { $0.to == .named("e8") && $0.capturesKing })
            c.tapSquare(.named("e8"))
            if confirm {
                XCTAssertNotNil(c.pendingConfirmMove)
                c.confirmPendingMove()
            }
            XCTAssertEqual(c.winnerColor, .white)
            XCTAssertNil(c.twoStep)
        }
    }

    func testAMoveWithoutASecondOneIsPlayedAtOnce() {
        // The King is walled in, so a new Bishop in the corner leaves nothing to move.
        let c = duel(fen: "8/P7/8/4k3/8/8/8/7K w - - 0 1", settings: settings(autoQueen: false))
        for name in ["g1", "g2", "h2", "b7"] {
            c.state.placeTile(TileState(.void, source: ShatteredBoard.id), at: .named(name), owner: .white)
        }
        give(c, [DoubleTime.id])
        XCTAssertNotNil(c.twoStep)
        tapMove(c, "a7", "a8")
        c.choosePromotion(.bishop)
        XCTAssertEqual(kind(c, "a8"), .bishop)
        XCTAssertEqual(c.state.sideToMove, .black)
    }

    func testOpenAgainAfterPauseAndARejectedAction() {
        let c = vsBot()
        give(c, [DoubleTime.id])
        c.setPaused(true)
        c.setPaused(false)
        XCTAssertEqual(c.twoStep?.source, DoubleTime.id)
        tapMove(c, "e2", "e4")
        c.activateAbility(AbilityActivation(source: TwinStep.id))
        XCTAssertNil(c.twoStep?.first)
        XCTAssertEqual(c.twoStep?.source, DoubleTime.id)
    }

    func testNeverOnTheBotsTurnOrAfterTheMatch() {
        let bot = vsBot(white: false)
        give(bot, [DoubleTime.id], to: [.white, .black])
        XCTAssertNil(bot.twoStep)
        let over = duel()
        give(over, [DoubleTime.id])
        tapMove(over, "e2", "e4")
        over.resign()
        XCTAssertNil(over.twoStep)
    }

    func testTwinStepOnADoubleTurn() {
        let c = duel()
        give(c, [DoubleTime.id, TwinStep.id])
        tapMove(c, "g1", "f3")
        XCTAssertTrue(c.twinStepAvailable)
        c.beginTwinStep()
        XCTAssertEqual(c.twoStep?.source, TwinStep.id)
        XCTAssertNil(c.twinStep?.first, "the Double Time preview is dropped")
        tapMove(c, "e2", "e4")
        c.cancelTwinStep()
        XCTAssertNil(c.twinStep)
        XCTAssertEqual(c.twoStep?.source, DoubleTime.id)
        XCTAssertNil(c.twoStep?.first)
        c.beginTwinStep()
        tapMove(c, "e2", "e4")
        tapMove(c, "d2", "d4")
        XCTAssertEqual(c.state.sideToMove, .black)
        XCTAssertEqual(c.state.owned(TwinStep.id, by: .white)?.usesRemaining, 0)
    }

    func testSwapOnADoubleTurn() {
        let c = duel()
        give(c, [DoubleTime.id, VanguardSwap.id])
        tapMove(c, "g1", "f3")
        XCTAssertTrue(c.swapAvailable)
        c.beginSwap()
        XCTAssertNil(c.twoStep)
        c.cancelSwap()
        XCTAssertEqual(c.twoStep?.source, DoubleTime.id)
        XCTAssertNil(c.twoStep?.first)
        c.beginSwap()
        tapMove(c, "a1", "b1")
        XCTAssertEqual(kind(c, "a1"), .knight)
        XCTAssertEqual(c.state.sideToMove, .black)
    }
}

@MainActor
final class SwapInputTests: XCTestCase {
    private func armed(_ s: GameSettings = settings()) -> MatchController {
        let c = duel(settings: s)
        give(c, [VanguardSwap.id])
        return c
    }

    func testEitherOrderSwapsAndMarksBothSquares() {
        for (first, second) in [("a1", "b1"), ("b1", "a1")] {
            let c = armed()
            c.beginSwap()
            XCTAssertTrue(c.swapInput?.usableSquares.contains(.named("a1")) == true)
            XCTAssertEqual(c.swapInput?.partners, [])
            c.tapSquare(.named(first))
            XCTAssertEqual(c.swapInput?.chosen, .named(first))
            XCTAssertTrue(c.swapInput?.partners.contains(.named(second)) == true)
            c.tapSquare(.named(second))
            XCTAssertNil(c.swapInput)
            XCTAssertEqual(kind(c, "a1"), .knight)
            XCTAssertEqual(kind(c, "b1"), .rook)
            XCTAssertEqual(c.state.sideToMove, .black)
            XCTAssertEqual(marks(c, "a1"), [.lastMoveFrom])
            XCTAssertEqual(marks(c, "b1"), [.lastMoveTo])
            tapMove(c, "a7", "a6")
            XCTAssertEqual(marks(c, "a1"), [])
            XCTAssertEqual(marks(c, "a6"), [.lastMoveTo])
        }
    }

    func testChoosingCancellingAndWrongTaps() {
        let c = armed()
        c.beginSwap()
        c.tapSquare(.named("e4"))
        XCTAssertEqual(c.rejectedTaps, 1)
        c.tapSquare(.named("a1"))
        c.tapSquare(.named("e4"))
        XCTAssertEqual(c.rejectedTaps, 2)
        XCTAssertEqual(c.swapInput?.chosen, .named("a1"))
        c.tapSquare(.named("d1"))
        XCTAssertEqual(c.swapInput?.chosen, .named("d1"), "not a partner: the choice moves")
        c.tapSquare(.named("d1"))
        XCTAssertNotNil(c.swapInput)
        XCTAssertNil(c.swapInput?.chosen)
        c.cancelSwap()
        XCTAssertNil(c.swapInput)
        tapMove(c, "e2", "e4")
        XCTAssertEqual(c.state.sideToMove, .black)
    }

    func testConfirmAsksOnce() {
        let c = armed(settings(confirm: true))
        c.beginSwap()
        tapMove(c, "a1", "b1")
        XCTAssertNotNil(c.pendingConfirmMove)
        c.cancelPendingMove()
        XCTAssertEqual(c.swapInput?.chosen, .named("a1"))
        c.tapSquare(.named("b1"))
        c.confirmPendingMove()
        XCTAssertNil(c.swapInput)
        XCTAssertEqual(kind(c, "b1"), .rook)
    }

    func testCooldown() {
        let c = armed()
        c.beginSwap()
        tapMove(c, "a1", "b1")
        for move in [("h7", "h6"), ("a2", "a3"), ("h6", "h5"), ("a3", "a4"), ("h5", "h4"), ("a4", "a5")] {
            XCTAssertFalse(c.swapAvailable)
            c.beginSwap()
            XCTAssertNil(c.swapInput)
            tapMove(c, move.0, move.1)
        }
        tapMove(c, "g7", "g6")
        XCTAssertTrue(c.swapAvailable, "ready on the 5th turn")
    }

    func testAFlagFallKeepsTheSwapMarked() throws {
        let c = duel(time: .blitz3)
        give(c, [VanguardSwap.id])
        c.beginSwap()
        tapMove(c, "a1", "b1")
        // The engine logs the late action without playing it.
        var late = c.state
        _ = try c.engine.apply(
            .move(Move(from: .named("a7"), to: .named("a6"))), by: .black, elapsedMs: 200_000, to: &late)
        XCTAssertEqual(late.outcome?.reason, .timeout)
        c.state = late
        c.refreshProjection()
        XCTAssertEqual(marks(c, "a1"), [.lastMoveFrom])
        XCTAssertEqual(marks(c, "b1"), [.lastMoveTo])
    }

    func testTheBotsSwapIsMarked() throws {
        let c = vsBot()
        give(c, [VanguardSwap.id], to: [.black])
        XCTAssertFalse(c.swapAvailable)
        tapMove(c, "e2", "e4")
        let request = try XCTUnwrap(c.botSearchRequest())
        let swap = AbilityActivation(source: VanguardSwap.id, squares: [.named("a8"), .named("b8")])
        XCTAssertTrue(c.applyBotAction(.ability(swap), for: request))
        XCTAssertEqual(marks(c, "a8"), [.lastMoveFrom])
        XCTAssertEqual(marks(c, "b8"), [.lastMoveTo])
        XCTAssertEqual(marks(c, "e4"), [])
    }
}
