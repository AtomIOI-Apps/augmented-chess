import ChessCore
import XCTest
@testable import AppCore

/// The matches `EffectMatchUITests` films (`-uiTestCards pick-...`), played by the engine: the card can be
/// picked, the scripted answers are legal, and the card does its work on the turn the film expects.
@MainActor
final class PickedCardMatchTests: XCTestCase {
    private func match(_ name: String, picks card: AugmentID) throws -> MatchController {
        let c = MatchController(setup: try XCTUnwrap(MatchSetup.uiTestCards(name)), settings: GameSettings())
        try c.pickForTest(card)
        XCTAssertEqual(c.state[player: .white].augments.map(\.id), [card])
        XCTAssertFalse(c.state[player: .black].augments.contains { $0.id == card }, "one card, one clip")
        return c
    }

    /// The bot's move, as "a7a6".
    @discardableResult
    private func answer(_ c: MatchController, line: UInt = #line) throws -> String {
        let request = try XCTUnwrap(c.botSearchRequest(), line: line)
        let action = try XCTUnwrap(MatchController.searchBotAction(request), line: line)
        XCTAssertTrue(c.applyBotAction(action, for: request), line: line)
        guard case .move(let move) = action else { return "\(action)" }
        return "\(move.from)\(move.to)"
    }

    private func piece(_ c: MatchController, _ square: String) -> Piece? { c.state.position[.named(square)] }
    private func ghosts(_ c: MatchController) -> [String] { Square.all.filter { c.state.tiles[$0.index].kind == .ghost }.map(\.name) }

    func testAGhostStopsTheRookAndIsGoneAfterItsMove() throws {
        let c = try match("pick-cavalry", picks: PhantomCavalry.id)
        tapMove(c, "f3", "g5")
        XCTAssertEqual(ghosts(c), ["f3"])
        XCTAssertEqual(try answer(c), "f8f4", "f8f2 leads through the Ghost")
        XCTAssertEqual(ghosts(c), [])
        tapMove(c, "g5", "e6")
        XCTAssertEqual(ghosts(c), ["g5"])
        XCTAssertEqual(try answer(c), "a7a6")
    }

    func testAnHeirWalksToItsGoal() throws {
        let c = try match("pick-heir", picks: HeirApparent.id)
        XCTAssertEqual(Set(c.projection.squares.filter(\.isHeir).map(\.square.name)), ["c4", "f2"])
        tapMove(c, "c4", "c5")
        XCTAssertEqual(try answer(c), "a7a6")
        tapMove(c, "c5", "c6")
        XCTAssertEqual(piece(c, "c6")?.kind, .queen)
        XCTAssertEqual(try answer(c), "a6a5")
        XCTAssertEqual(piece(c, "c6")?.kind, .queen)
    }

    func testFourCapturesBringTheRookBack() throws {
        let c = try match("pick-toll", picks: NecromancersToll.id)
        for (i, move) in [("e4", "d5"), ("d5", "c6"), ("c6", "b7"), ("f3", "e5")].enumerated() {
            XCTAssertNil(piece(c, "a1"))
            tapMove(c, move.0, move.1)
            XCTAssertEqual(c.state[player: .white].augments[0].counter(NecromancersToll.soulsKey), (i + 1) % 4)
            if i == 3 { XCTAssertEqual(piece(c, "a1")?.kind, .rook) }
            XCTAssertEqual(try answer(c), ["a7a6", "a6a5", "h7h6", "h6h5"][i])
        }
        XCTAssertEqual(piece(c, "a1")?.kind, .rook)
    }

    func testTheSwapIsReadyAgainAfterFourTurns() throws {
        let c = try match("pick-swap", picks: VanguardSwap.id)
        func left() -> Int { c.state[player: .white].augments[0].cooldown }
        c.beginSwap()
        c.tapSquare(.named("d3"))
        c.tapSquare(.named("e3"))
        XCTAssertEqual(piece(c, "d3")?.kind, .bishop)
        XCTAssertEqual(piece(c, "e3")?.kind, .pawn)
        XCTAssertEqual(left(), 3)
        for (i, move) in [("h2", "h3"), ("a2", "a3"), ("b2", "b3")].enumerated() {
            try answer(c)
            tapMove(c, move.0, move.1)
            XCTAssertEqual(left(), 2 - i)
        }
        try answer(c)
        XCTAssertEqual(piece(c, "d3")?.kind, .bishop)
        XCTAssertEqual(piece(c, "e3")?.kind, .pawn)
    }

    func testTheNewPieceOnC3Moves() throws {
        let c = try match("pick-rebuild", picks: Recombobulator.id)
        for square in ["b5", "g5", "c3", "f3"] {
            XCTAssertTrue([.rook, .queen].contains(piece(c, square)?.kind), square)
        }
        XCTAssertEqual(c.projection.squares.filter { $0.piece?.color == .white && $0.piece?.kind == .pawn }.count, 7, "and a new Pawn")
        tapMove(c, "c3", "e3")
        XCTAssertNotNil(piece(c, "e3"))
        XCTAssertEqual(try answer(c), "a7a6")
    }

    func testTheFifthTurnIsTheDoubleOne() throws {
        let c = try match("pick-double", picks: DoubleTime.id)
        for move in [("h2", "h3"), ("a2", "a3"), ("c2", "c3"), ("b2", "b4")] {
            tapMove(c, move.0, move.1)
            XCTAssertNil(c.drawnStep)
            try answer(c)
        }
        tapMove(c, "f3", "g5")
        XCTAssertNotNil(c.drawnStep)
        c.takeBackFirstStep()
        tapMove(c, "f3", "g5")
        tapMove(c, "g5", "e6")
        XCTAssertEqual(c.lastStepEvents.count, 2)
        XCTAssertEqual(piece(c, "e6")?.kind, .knight)
        try answer(c)
        XCTAssertEqual(piece(c, "e6")?.kind, .knight, "the film ends with the Knight there")
    }
}
