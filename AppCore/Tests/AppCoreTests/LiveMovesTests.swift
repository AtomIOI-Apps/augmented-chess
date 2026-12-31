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

    /// For someone who cannot read notation: the piece, the square, and what happened, in words.
    func testMovesInPlainWords() {
        let match = duel(augments: false)
        play(match, "e2e4", "d7d5", "e4d5", "d8d5", "b1c3", "d5e5")
        XCTAssertEqual(match.moves.map(\.text.plain), ["Pawn to e4", "Pawn to d5", "Pawn takes Pawn on d5", "Queen takes Pawn on d5",
                                                       "Knight to c3", "Queen to e5, check"])
        XCTAssertEqual(match.moves[3].text.steps, [MoveStep(piece: .queen, square: "d5", taken: .pawn, isBlocked: false,
                                                            isCastling: false, promotion: nil)])
        XCTAssertEqual(match.moves.last?.text.call, .check)

        let castles = duel(augments: false)
        play(castles, "g1f3", "a7a6", "g2g3", "a6a5", "f1g2", "a5a4", "e1g1")
        XCTAssertEqual(castles.moves.last?.text.plain, "King castles")
        XCTAssertEqual(MoveStep(piece: .pawn, square: "b8", taken: .knight, isBlocked: false, isCastling: false, promotion: .queen).plain,
                       "Pawn takes Knight on b8, becomes a Queen")
        XCTAssertEqual(MoveStep(piece: .rook, square: "e5", taken: nil, isBlocked: true, isCastling: false, promotion: nil).plain,
                       "Rook blocked by a shield on e5")
        XCTAssertEqual(MoveText(text: "Swap a1–b1+", spoken: "", call: .check).plain, "Swap a1–b1, check")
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

    /// The whole way, from the open first draft to the trail behind the last one.
    func testThePathOfAMatch() throws {
        let match = duel(augments: true)
        func stop(_ id: String) throws -> PathStop { try XCTUnwrap(match.path.stops.first { $0.id == id }, id) }
        XCTAssertEqual(match.path.stops.map(\.id), ["draft-0"] + (1...7).map { "turn-\($0)" } + ["draft-1"]
                       + (8...14).map { "turn-\($0)" } + ["draft-2"] + (15...18).map { "turn-\($0)" })
        XCTAssertEqual(try stop("draft-0").progress, .current)
        XCTAssertEqual(match.path.lookout, "draft-0")
        XCTAssertTrue(match.path.stops.dropFirst().allSatisfy { $0.progress == .ahead }, "nothing is played yet")

        match.pickDraft(slot: 0)
        match.pickDraft(slot: 1)
        guard case .draft(_, let picks, _) = try stop("draft-0").kind else { return XCTFail() }
        XCTAssertEqual(picks, [PlayerColor.white, .black].flatMap { match.state[player: $0].augments.map(\.id) }, "White's stands first, like White's moves")
        XCTAssertEqual(try stop("draft-0").progress, .done)
        XCTAssertEqual(try stop("turn-1").progress, .current)
        XCTAssertEqual(match.path.lookout, "draft-1")
        XCTAssertEqual(try stop("draft-1").kind, .draft(tier: match.state.tierPattern[1], picks: [], turnsLeft: 7))
        XCTAssertEqual(try stop("draft-2").kind, .draft(tier: match.state.tierPattern[2], picks: [], turnsLeft: 14))

        play(match, "e2e4", "e7e5", "g1f3")
        guard case .turn(1, let white, let black) = try stop("turn-1").kind else { return XCTFail() }
        XCTAssertEqual([white, black].map { $0.map(\.text.text) }, [["e4"], ["e5"]])
        XCTAssertEqual(try stop("turn-1").progress, .done)
        XCTAssertEqual(try stop("turn-2").progress, .current)
        XCTAssertEqual(try stop("draft-1").kind, .draft(tier: match.state.tierPattern[1], picks: [], turnsLeft: 6))

        match.resign()
        XCTAssertEqual(match.path.stops.map(\.id), ["draft-0", "turn-1", "turn-2"], "nothing is ahead of a finished match")
        XCTAssertEqual(match.path.lookout, "turn-2")
    }

    func testThePathOfClassicChess() {
        let match = duel(augments: false)
        XCTAssertEqual(match.path.stops.map(\.id), (1...21).map { "turn-\($0)" })
        XCTAssertEqual(match.path.lookout, "turn-3")
        play(match, "e2e4", "e7e5")
        XCTAssertEqual(match.path.stops.last?.id, "turn-22")
        XCTAssertEqual(match.path.lookout, "turn-4")
    }

    func testWords() {
        XCTAssertEqual([1, 3].map(AugmentCountdown.inBar), ["Draft next", "Draft in 3"])
        XCTAssertEqual([AugmentTier.silver, .gold, .prismatic, nil].map(PathCopy.sign), ["Silver", "Gold", "Prismatic", "Augment"])
        XCTAssertEqual(PathCopy.spoken(.gold, 3), "Gold Augment in 3 turns")
        XCTAssertEqual(PathCopy.spoken(.prismatic, 1), "Prismatic Augment after this turn")
        XCTAssertEqual(PathCopy.spoken(nil, 0), "Augment now")
    }
}
