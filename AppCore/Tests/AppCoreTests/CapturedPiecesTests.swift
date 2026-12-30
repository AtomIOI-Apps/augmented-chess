import ChessCore
import XCTest
@testable import AppCore

final class CapturedPiecesTests: XCTestCase {
    func testGroupsGoFromTheQueenToThePawns() {
        let count = CaptureCount(captured: [.pawn, .knight, .pawn, .queen], lead: 3)
        XCTAssertEqual(count.groups.map(\.kind), [.queen, .knight, .pawn])
        XCTAssertEqual(count.groups.map(\.count), [1, 1, 2])
        XCTAssertEqual(count.spoken("Sam"), "Sam took 1 queen, 1 knight, 2 pawns. 3 points ahead")
    }

    func testOnlyTheLeaderHasANumber() {
        XCTAssertEqual(CaptureCount(captured: [.pawn], lead: -4).lead, 0)
        XCTAssertEqual(CaptureCount(captured: [.pawn], lead: -4).spoken("Sam"), "Sam took 1 pawn. 4 points behind")
        XCTAssertEqual(CaptureCount(captured: [], lead: 1).spoken("Sam"), "Sam took nothing. 1 point ahead")
        XCTAssertTrue(CaptureCount(captured: [], lead: 0).isEmpty)
    }

    @MainActor
    func testACaptureCounts() throws {
        let c = MatchController(setup: try XCTUnwrap(MatchSetup.uiTestCards("tactics")), settings: GameSettings())
        XCTAssertTrue(PlayerColor.allCases.allSatisfy { c.projection.captureCount(of: $0).isEmpty })
        // The first step of a double turn is only previewed.
        c.tapSquare(.named("e4"))
        c.tapSquare(.named("d5"))
        XCTAssertTrue(c.projection.captureCount(of: .white).isEmpty)
    }

    @MainActor
    func testPromotionsAndLostPiecesChangeTheLeadWithoutACapture() throws {
        // White has a second Queen and all Pawns but one; Black has everything.
        let fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPP1/RNBQKBNQ w Qkq - 0 1"
        let c = MatchController(setup: try XCTUnwrap(MatchSetup.uiTestCards("swap", startFEN: fen)), settings: GameSettings())
        XCTAssertEqual(c.projection.captureCount(of: .white), CaptureCount(captured: [], lead: 3))
        XCTAssertEqual(c.projection.captureCount(of: .black).signed, "\u{2212}3")
    }

    @MainActor
    func testTheFullestCounter() throws {
        let c = MatchController(setup: try XCTUnwrap(MatchSetup.uiTestCards("captured")), settings: GameSettings())
        XCTAssertEqual(c.projection.captureCount(of: .white).groups.map(\.count), [1, 2, 2, 2, 7])
        XCTAssertEqual(c.projection.captureCount(of: .black).groups.map(\.count), [1, 2, 2, 1, 7])
        XCTAssertEqual(c.projection.captureCount(of: .white).lead, 3)
        c.tapSquare(.named("e4"))
        c.tapSquare(.named("d5"))
        XCTAssertEqual(c.projection.captureCount(of: .white).groups.map(\.count), [1, 2, 2, 2, 8])
        XCTAssertEqual(c.projection.captureCount(of: .white).lead, 4)
        XCTAssertEqual(c.projection.captureCount(of: .black).lead, 0)
    }
}
