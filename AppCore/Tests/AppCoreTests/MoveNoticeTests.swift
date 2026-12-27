import ChessCore
import XCTest

@testable import AppCore

/// The text for a move refused because of the King.
@MainActor
final class MoveNoticeTests: XCTestCase {
    private let pinned = "4r2k/7p/8/8/8/8/4R2P/4K1N1 w - - 0 1"
    private let inCheck = "4k3/8/8/8/8/4r3/7P/4K1N1 w - - 0 1"
    private let pawnsInCheck = "4k3/8/8/8/7b/8/P5P1/4K3 w - - 0 1"

    private func table(_ fen: String, rules: Int = 3, card: AugmentID? = nil) -> MatchController {
        let c = duel(fen: fen, rules: rules)
        guard let card else { return c }
        var owned = OwnedAugment(id: card, stage: 0)
        if card == DoubleTime.id { owned.counters[DoubleTime.turnsKey] = 4 }
        if card != DoubleTime.id { owned.usesRemaining = 1 }
        c.state[player: .white].augments = [owned]
        return c
    }

    private func notice(_ c: MatchController, _ taps: String...) -> String? {
        for square in taps { c.tapSquare(.named(square)) }
        return c.moveNotice?.text
    }

    func testInCheckAndTheMoveDoesNotHelp() {
        // The Knight may block on e2, but f3 does not help.
        let c = table(inCheck)
        XCTAssertNil(notice(c, "g1"))
        XCTAssertEqual(c.moveHints.map(\.to), [.named("e2")])
        XCTAssertEqual(notice(c, "f3"), "Your King is in check. Protect it first.")
        XCTAssertEqual(c.rejectedTaps, 1)
        XCTAssertNil(c.selectedSquare)
        XCTAssertEqual(c.moveSequence, 0)
    }

    func testTheMoveOpensALine() {
        XCTAssertEqual(notice(table(pinned), "e2", "d2"), "That would leave your King in check.")
    }

    func testTheKingMayNotStepIntoCheck() {
        XCTAssertEqual(notice(table(inCheck), "e1", "e2"), "Your King can't move into check.")
    }

    func testCastlingOutOfThroughAndIntoCheck() {
        let text = "You can't castle out of, through or into check."
        for rook in ["e3", "f3", "g3"] {
            let board = ["e3": "4r3", "f3": "5r2", "g3": "6r1"][rook]!
            XCTAssertEqual(notice(table("4k3/8/8/8/8/\(board)/8/4K2R w K - 0 1"), "e1", "g1"), text, rook)
        }
        XCTAssertNil(notice(table("4k3/8/8/8/8/7r/8/4K2R w K - 0 1"), "e1", "g1"), "an attacked Rook may castle")
        XCTAssertNil(notice(table("4k3/8/8/8/8/5r2/8/4K2R w - - 0 1"), "e1", "g1"), "the right to castle is gone")
        // Quick Castling is a tap on the Rook. This one cannot move for the check.
        XCTAssertEqual(notice(table("4k3/8/8/8/8/8/6r1/5KBR b - - 0 1", card: QuickCastling.id), "f1", "h1"), nil)
        let quick = table("4k1r1/8/8/8/8/8/8/5K1R w - - 0 1", card: QuickCastling.id)
        XCTAssertEqual(quick.engine.refusal(quick.state, from: .named("f1"), to: .named("h1")), .castling)
    }

    func testTheFirstMoveOfADoubleTurn() {
        let text = "Your first move must protect your King."
        let double = table(pawnsInCheck, card: DoubleTime.id)
        XCTAssertNotNil(double.twoStep)
        XCTAssertEqual(notice(double, "g2", "g4"), text)
        let twin = table(pawnsInCheck, card: TwinStep.id)
        twin.beginTwinStep()
        XCTAssertNotNil(twin.twinStep)
        XCTAssertEqual(notice(twin, "g2", "g4"), text)
    }

    func testTheSecondMoveOfADoubleTurn() {
        let c = table(pawnsInCheck, card: DoubleTime.id)
        XCTAssertNil(notice(c, "g2", "g3"))
        XCTAssertNotNil(c.twoStep?.first)
        XCTAssertEqual(notice(c, "g3", "g4"), "That would leave your King in check.")
        XCTAssertNotNil(c.twoStep?.first, "the first move stays")
        XCTAssertEqual(c.moveSequence, 0)
    }

    func testAPieceThatMayNotMoveAtAll() {
        let c = table(inCheck)
        XCTAssertEqual(notice(c, "h2"), "Your King is in check. This piece can't help.")
        XCTAssertNil(c.selectedSquare)
        XCTAssertTrue(c.moveHints.isEmpty)
        // A pinned Knight, and no check yet.
        let held = table("k3r3/8/8/8/8/8/4N3/4K3 w - - 0 1")
        XCTAssertEqual(notice(held, "e2"), "This piece can't move: your King would be in check.")
        // The other piece is only blocked: no text, and not selected either.
        let start = table("4k3/8/8/8/8/p7/P7/4K3 w - - 0 1")
        XCTAssertNil(notice(start, "a2"))
        XCTAssertNil(start.selectedSquare)
    }

    func testTheNextTapReplacesTheNotice() {
        let c = table(inCheck)
        XCTAssertNotNil(notice(c, "h2"))
        let first = c.moveNotice
        XCTAssertNotNil(notice(c, "h2"))
        XCTAssertNotEqual(c.moveNotice, first, "shown again")
        XCTAssertNil(notice(c, "g1"))
        c.tapSquare(.named("e2"))
        XCTAssertNil(c.moveNotice)
        XCTAssertEqual(c.moveSequence, 1)
    }

    func testNoNoticeForAnOrdinaryWrongTap() {
        XCTAssertNil(notice(table(inCheck), "g1", "a5"))
        XCTAssertNil(notice(table(pinned), "e2", "a8"))
        XCTAssertNil(notice(table(pinned), "h7"), "a piece of the other side")
        XCTAssertNil(notice(table(pinned), "b5"))
        let started = duel(rules: 3)
        XCTAssertNil(notice(started, "e2", "e5"))
        XCTAssertEqual(started.rejectedTaps, 1)
    }

    func testNoNoticeUnderRules2() {
        for (fen, taps) in [(inCheck, ["h2", "a5"]), (inCheck, ["g1", "b5"]), (pinned, ["e2", "a8"])] {
            let c = table(fen, rules: 2)
            for square in taps { c.tapSquare(.named(square)) }
            XCTAssertNil(c.moveNotice)
        }
        let c = table(pinned, rules: 2)
        XCTAssertNil(notice(c, "e2", "d2"))
        XCTAssertEqual(c.moveSequence, 1, "the move is legal there")
    }

    func testNoticesAreShort() {
        let reasons: [MoveNotice.Reason] = [
            .move(.staysInCheck), .move(.exposesKing), .move(.kingIntoCheck), .move(.castling), .firstStep,
            .pieceHeld(inCheck: false), .pieceHeld(inCheck: true),
        ]
        for reason in reasons { XCTAssertLessThanOrEqual(MoveNotice(reason, number: 1).text.count, 60) }
    }

    /// Never a notice for a move the engine offers, and never a silent refusal of a King's move by an attack.
    func testRefusalsAgreeWithTheLegalMoves() {
        let engine = ChessEngine()
        for fen in [pinned, inCheck, pawnsInCheck, "r3k2r/8/8/8/1b6/5q2/3P4/R3K2R w KQkq - 0 1"] {
            let c = table(fen)
            let legal = Set(engine.legalMoves(c.state, for: .white).map { [$0.from, $0.to] })
            for from in Square.all {
                for to in Square.all where engine.refusal(c.state, from: from, to: to) != nil {
                    XCTAssertFalse(legal.contains([from, to]), "\(fen) \(from)\(to)")
                }
                XCTAssertFalse(engine.isHeldByKing(c.state, from) && legal.contains { $0[0] == from })
            }
        }
    }

    func testTheScriptsOfTheUITests() throws {
        let refused = MatchController(setup: try XCTUnwrap(.uiTestCards("refused")), settings: GameSettings())
        XCTAssertNil(refused.activeDraftView)
        tapMove(refused, "e2", "d2")
        XCTAssertNotNil(refused.moveNotice)
        tapMove(refused, "e2", "e3")
        XCTAssertTrue(refused.performBotActionIfNeeded())
        XCTAssertEqual(refused.lastStepEvents.last?.landedOn, .named("e3"))
        XCTAssertTrue(refused.hud(for: .white).kingCapturable)
        refused.tapSquare(.named("h2"))
        XCTAssertEqual(refused.moveNotice?.text, "Your King is in check. This piece can't help.")

        let draw = MatchController(setup: try XCTUnwrap(.uiTestCards("draw")), settings: GameSettings())
        tapMove(draw, "e1", "d2")
        XCTAssertEqual(draw.endReason, .insufficientMaterial)
        XCTAssertEqual(draw.matchResult, .draw)
    }
}
