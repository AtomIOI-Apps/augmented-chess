import ChessCore
import XCTest
@testable import AppCore

@MainActor
final class BoardPresentationTests: XCTestCase {
    private func match(_ name: String, confirm: Bool = false, fen: String? = nil) throws -> MatchController {
        var settings = GameSettings()
        settings.confirmMoves = confirm
        let setup = try XCTUnwrap(MatchSetup.uiTestCards(name, startFEN: fen))
        return MatchController(setup: setup, settings: settings)
    }

    private func tap(_ c: MatchController, _ squares: String...) {
        for square in squares { c.tapSquare(.named(square)) }
    }

    private func view(_ squares: [SquareView]?, _ name: String) -> SquareView? { squares?[Square.named(name).index] }

    func testCheckIsSpoken() {
        XCTAssertEqual(BoardSpeech.sixfold("Your", HUDProgress(value: 3, goal: 6)), "Your Sixfold flower: 3 of 6 checks")
        let check = CheckView(king: .named("e1"), color: .white, attackers: [.named("e8"), .named("f3")])
        XCTAssertEqual(BoardSpeech.checks([check], isMate: false), "Check. White king on e1, attacked from e8 and f3")
        XCTAssertEqual(BoardSpeech.checks([CheckView(king: .named("h8"), color: .black, attackers: [])], isMate: true),
                       "Checkmate. Black king on h8")
        XCTAssertEqual(BoardSpeech.checks([], isMate: false), "")
    }

    func testThePreviewMovesOnlyTheDrawing() throws {
        let c = try match("double")
        XCTAssertNil(c.previewSquares)
        let before = c.state
        tap(c, "g1", "f3")
        XCTAssertNil(view(c.previewSquares, "g1")?.piece)
        XCTAssertEqual(view(c.previewSquares, "f3")?.piece?.kind, .knight)
        XCTAssertEqual(c.state, before)
        XCTAssertNotNil(view(c.projection.squares, "g1")?.piece)

        c.takeBackFirstStep()
        XCTAssertNil(c.previewSquares)

        tap(c, "g1", "f3", "f3", "e5")
        XCTAssertNil(c.previewSquares, "the pair is played")
        XCTAssertEqual(c.lastStepEvents.count, 2)
        XCTAssertEqual(view(c.projection.squares, "e5")?.piece?.kind, .knight)
    }

    func testACapturedPieceIsNotDrawnDuringThePreview() throws {
        let c = try match("double", fen: "rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 1")
        tap(c, "e4", "d5")
        XCTAssertEqual(view(c.previewSquares, "d5")?.piece?.color, .white)
        XCTAssertNil(view(c.previewSquares, "e4")?.piece)
        XCTAssertEqual(view(c.projection.squares, "d5")?.piece?.color, .black)
    }

    func testACastlingPreviewTakesTheRookAlong() throws {
        let c = try match("double", fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQK2R w KQkq - 0 1")
        tap(c, "e1", "g1")
        XCTAssertEqual(view(c.previewSquares, "g1")?.piece?.kind, .king)
        XCTAssertEqual(view(c.previewSquares, "f1")?.piece?.kind, .rook)
        XCTAssertNil(view(c.previewSquares, "h1")?.piece)
        XCTAssertNil(view(c.previewSquares, "e1")?.piece)
    }

    func testConfirmTitles() throws {
        let c = try match("double", confirm: true)
        tap(c, "e2", "e4", "d2", "d4")
        XCTAssertEqual(c.pendingConfirmMove?.confirmTitle, "Play both moves?")
        let s = try match("swap", confirm: true)
        s.beginSwap()
        tap(s, "b1", "c1")
        XCTAssertEqual(s.pendingConfirmMove?.confirmTitle, "Swap these pieces?")
    }

    func testASwapIsNeverATapAbility() throws {
        let c = try match("swap")
        XCTAssertTrue(c.hud(for: .white).abilities.contains { $0.source == VanguardSwap.id })
        XCTAssertEqual(c.tapAbilities(for: .white), [])
        XCTAssertEqual(c.swapMarks, [])
        c.beginSwap()
        XCTAssertTrue(c.swapMarks.contains(.named("b1")))
        tap(c, "a1")
        XCTAssertEqual(c.swapMarks, [.named("b1")], "a2 is no partner: a Pawn may not enter the back rank")
        XCTAssertEqual(BoardSpeech.swap([.named("b1"), .named("a2")]), "Can be swapped: b1, a2")
        c.cancelSwap()
        XCTAssertEqual(c.swapMarks, [])
    }

    func testCracksOfTheOpponentsCard() throws {
        let c = try match("cracks")
        XCTAssertEqual(c.projection.squares.filter(\.isCracked).count, 4)
        XCTAssertTrue(BoardSpeech.marks(c.projection.squares).hasPrefix("Cracked: "))
        let theirs = c.engine.projection(c.state, viewer: .black)
        XCTAssertEqual(theirs.squares.filter(\.isCracked), c.projection.squares.filter(\.isCracked))
    }

    func testHeirsAndShields() throws {
        let squares = try match("marks").projection.squares
        XCTAssertEqual(view(squares, "c2")?.isHeir, true)
        XCTAssertEqual(view(squares, "c2")?.hasRing, false)
        XCTAssertEqual(view(squares, "a1")?.hasRing, true)
        XCTAssertNil(view(squares, "a1")?.shieldTurnsLeft)
        XCTAssertEqual(view(squares, "f1")?.shieldTurnsLeft, 4)
        XCTAssertEqual(view(squares, "f1")?.hasRing, false)
        XCTAssertEqual(BoardSpeech.marks(squares),
                       "Heir on c2. Heir on f2. Shield on f1 back in 4 turns. Shield on h1 back in 4 turns")
    }

    func testTheOtherFixedMatches() throws {
        let collapse = try match("collapse")
        let group = ["d1", "e1", "d8", "e8"]
        XCTAssertEqual(Set(collapse.projection.squares.filter(\.isCracked).map(\.square.name)), Set(group))
        tap(collapse, "a2", "a3")
        let reply = try XCTUnwrap(collapse.setup.scenario?.reply(in: collapse.engine.legalActions(collapse.state, for: .black)))
        var fallen = collapse.state
        try collapse.engine.apply(reply, by: .black, to: &fallen)
        for name in group { XCTAssertNil(fallen.position[.named(name)], name) }
        XCTAssertFalse(fallen.isOver)

        let tactics = try match("tactics")
        tap(tactics, "e1", "g1")
        XCTAssertEqual(view(tactics.previewSquares, "f1")?.piece?.kind, .rook)

        let heir = try match("heir")
        heir.updateSettings({ var s = GameSettings(); s.autoQueen = false; return s }())
        tap(heir, "c5", "c6")
        XCTAssertNotNil(heir.pendingPromotion)

        let toll = try match("toll")
        tap(toll, "e4", "d5")
        XCTAssertEqual(view(toll.projection.squares, "h1")?.piece?.kind, .rook)

        let black = try match("black")
        XCTAssertEqual(black.projection.sideToMove, .white)
        XCTAssertEqual(view(black.projection.squares, "c4")?.isHeir, true)

        let rebuild = try match("rebuild")
        let offered = try XCTUnwrap(rebuild.draftOnScreen).offers.map(\.definition.id)
        XCTAssertEqual(Set(offered), [Recombobulator.id, GlassCannon.id])
        for offer in try XCTUnwrap(rebuild.draftOnScreen).offers {
            let picked = try match("rebuild")
            let shown = try XCTUnwrap(picked.draftOnScreen).offers.first { $0.definition.id == offer.definition.id }
            var state = picked.state
            try picked.engine.apply(.draftPick(slot: 0), by: .black, to: &state)
            try picked.engine.apply(.draftPick(slot: try XCTUnwrap(shown).slot), by: .white, to: &state)
            XCTAssertEqual(state[player: .white].augments.map(\.id), [offer.definition.id])
        }
    }

    func testAnHeirThatHasJustMovedIsTaken() throws {
        let c = try match("marks")
        tap(c, "c2", "c4")
        XCTAssertEqual(view(c.projection.squares, "c4")?.isHeir, true)
        XCTAssertTrue(c.performBotActionIfNeeded())
        XCTAssertEqual(view(c.projection.squares, "c4")?.piece?.color, .black)
        XCTAssertEqual(view(c.projection.squares, "c4")?.isHeir, false)
    }

    func testTheTablesRimIsBelowTheFirstRank() throws {
        for size in [CGSize(width: 375, height: 667), CGSize(width: 402, height: 874)] {
            let rim = try XCTUnwrap(GardenSeat.rimY(size: size)) * Double(size.height)
            let square = try XCTUnwrap(GardenSeat.screenPoint(boardX: 0, boardZ: 0.48, size: size)).y * Double(size.height)
            XCTAssertGreaterThan(rim, square + 10)
        }
    }

    func testFixedMatchesShowTheirCardsAndPlainOnesNoMarks() throws {
        XCTAssertEqual(try match("hud").augmentSlots(for: .white).count, 3)
        XCTAssertNil(MatchSetup.uiTestCards("unknown"))
        let plain = MatchController(setup: .uiTest, settings: GameSettings())
        XCTAssertEqual(plain.augmentSlots(for: .white), [])
        XCTAssertEqual(BoardSpeech.marks(plain.projection.squares), "")
        XCTAssertFalse(plain.projection.squares.contains(where: \.hasRing))
    }
}
