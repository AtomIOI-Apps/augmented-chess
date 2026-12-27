import Foundation
import XCTest
import ChessCore
@testable import AppCore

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

    func testCheckmateEndsMatchWithWin() {
        let c = vsBot(mode: .casual, fen: mateFEN, rules: 3)
        tapMove(c, "a1", "a8")
        XCTAssertTrue(c.isFinished)
        XCTAssertEqual(c.state.outcome, MatchOutcome(winner: .white, reason: .checkmate))
        XCTAssertEqual(c.matchResult, .win)
        XCTAssertEqual(c.endReason, .checkmate)
        XCTAssertFalse(c.isHumanTurn)
        XCTAssertFalse(c.needsBotAction)
        XCTAssertEqual(c.projection.phase, .over)
        c.tapSquare(.named("g1"))
        XCTAssertNil(c.selectedSquare)
    }

    func testBlackHumanWinsAndLosesByCheckmate() {
        let c = vsBot(fen: "r5k1/8/8/8/8/8/5PPP/6K1 b - - 0 1", white: false, rules: 3)
        XCTAssertTrue(c.isHumanTurn)
        tapMove(c, "a8", "a1")
        XCTAssertEqual(c.winnerColor, .black)
        XCTAssertEqual(c.matchResult, .win)

        let d = vsBot(fen: mateFEN, white: false, rules: 3)
        XCTAssertTrue(d.needsBotAction)
        XCTAssertTrue(d.performBotActionIfNeeded())
        XCTAssertTrue(d.isFinished, "the bot plays the mate in one")
        XCTAssertEqual(d.matchResult, .loss)
        XCTAssertEqual(d.endReason, .checkmate)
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
