import ChessCore
import MatchLink
import XCTest
@testable import AppCore

@MainActor
final class LiveMovesTests: XCTestCase {
    private func duel(augments: Bool, clock: TimeControl = .untimed) -> MatchController {
        var setup = MatchSetup(mode: .duel, opponent: nil, opponentName: "Mira", playerName: "Player", timeControl: clock,
                               draftStyle: .classic, playedWhite: true, augmentsEnabled: augments)
        setup.seed = 7
        return MatchController(setup: setup, settings: GameSettings())
    }

    private func play(_ match: MatchController, _ squares: String...) {
        for pair in squares {
            match.tapSquare(.named(String(pair.prefix(2))))
            match.tapSquare(.named(String(pair.suffix(2))))
        }
    }

    func testTheListGrowsWithTheMatch() {
        let match = duel(augments: false)
        XCTAssertEqual(match.moves, [])
        play(match, "f2f3", "e7e5", "g2g4")
        XCTAssertEqual(match.moves.map(\.text.text), ["f3", "e5", "g4"])
        XCTAssertEqual(match.moves.map(\.number), [1, 1, 2])
        XCTAssertEqual(match.moves.map(\.mover), [.white, .black, .white])
        XCTAssertNil(match.turnsUntilDraft, "classic chess has no augments")
        play(match, "d8h4")
        XCTAssertEqual(match.moves.last?.text.text, "Qh4#")
        let rows = LiveMoveRow.rows(match.moves)
        XCTAssertEqual(rows.map { [$0.white?.text.text, $0.black?.text.text] }, [["f3", "e5"], ["g4", "Qh4#"]])
    }

    func testDraftsAndTheTurnsUntilTheNext() throws {
        let match = duel(augments: true)
        XCTAssertNil(match.turnsUntilDraft, "the first draft is open")
        match.pickDraft(slot: 0)
        XCTAssertEqual(match.moves, [], "one pick is no news for the other player")
        match.pickDraft(slot: 0)
        XCTAssertEqual(match.moves.count, 1)
        XCTAssertTrue(match.moves[0].isDraft)
        XCTAssertEqual(match.moves[0].text.cards.count, 2)
        XCTAssertEqual(match.turnsUntilDraft, 7)
        let steps = ["a2a3", "a7a6", "b2b3", "b7b6", "c2c3", "c7c6", "d2d3", "d7d6", "e2e3", "e7e6", "f2f3", "f7f6", "g2g3"]
        for (index, step) in steps.enumerated() {
            play(match, step)
            XCTAssertEqual(match.moves.count, index + 2, step)
            XCTAssertEqual(match.turnsUntilDraft, 7 - (index + 1) / 2, step)
        }
        XCTAssertEqual(match.turnsUntilDraft, 1, "the draft comes after this turn")
        play(match, "g7g6")
        XCTAssertNotNil(match.state.draft)
        XCTAssertNil(match.turnsUntilDraft)
        XCTAssertEqual(LiveMoveRow.rows(match.moves).count, 8)
    }

    /// A saved match and a rejoined one bring the whole list back, as it was.
    func testAMatchThatGoesOnHasItsMoves() throws {
        let match = duel(augments: true)
        match.pickDraft(slot: 0)
        match.pickDraft(slot: 0)
        play(match, "e2e4", "e7e5", "g1f3")
        let saved = match.savedMatch()
        let again = try JSONDecoder().decode(SavedMatch.self, from: JSONEncoder().encode(saved)).makeController(settings: GameSettings())
        XCTAssertEqual(again.moves, match.moves)
        XCTAssertEqual(again.moves.count, 4)
        play(again, "b8c6")
        XCTAssertEqual(again.moves.last?.text.text, "Nc6")
        XCTAssertEqual(again.moves.count, 5)
    }

    func testAFlagFallIsNoMove() {
        let match = duel(augments: false, clock: TimeControl(minutes: 1, increment: 0))
        play(match, "e2e4")
        match.tick(elapsedMs: 61_000)
        XCTAssertTrue(match.isFinished)
        XCTAssertEqual(match.moves.map(\.text.text), ["e4"])
    }

    /// The live list and the review of the same game say the same.
    func testTheReviewReadsTheSame() throws {
        let store = AppStore(fileURL: nil)
        let match = duel(augments: true)
        match.pickDraft(slot: 1)
        match.pickDraft(slot: 1)
        play(match, "e2e4", "d7d5", "e4d5", "d8d5", "b1c3", "d5e6")
        match.resign()
        let record = try XCTUnwrap(match.recordIfFinished(into: store))
        let review = try ReviewGame(match.archivedGame(), record: record)
        XCTAssertEqual(review.steps.filter { $0.mover != nil }.map(\.text), match.moves.filter { !$0.isDraft }.map(\.text))
        XCTAssertEqual(match.moves.map(\.text.text).suffix(2), ["Nc3", "Qe6+"])
    }

    func testWords() {
        XCTAssertEqual([1, 3].map(AugmentCountdown.short), ["Augments next", "Augments in 3"])
        XCTAssertEqual([1, 3].map(AugmentCountdown.inBar), ["Draft next", "Draft in 3"])
        XCTAssertEqual([1, 3].map(AugmentCountdown.spoken), ["New augments after this turn", "New augments in 3 turns"])
    }
}
