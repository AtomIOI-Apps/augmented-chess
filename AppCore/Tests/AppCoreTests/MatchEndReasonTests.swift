import XCTest
import ChessCore
@testable import AppCore

/// Every way a match can end has its own words, on the result screen, in the history and in the review,
/// for the winner and for the loser.
@MainActor
final class MatchEndReasonTests: XCTestCase {
    private func give(_ c: MatchController, checks: Int, to color: PlayerColor = .white) {
        c.state[player: color].augments = [OwnedAugment(id: SixfoldCheck.id, stage: 0)]
        c.state.updateAugment(SixfoldCheck.id, owner: color) { $0.counters[SixfoldCheck.counterKey] = checks }
        c.refreshProjection()
    }

    private func progress(_ c: MatchController) -> Int? {
        c.hud(for: .white).pills.first { $0.id == SixfoldCheck.id }?.progress?.value
    }

    /// Ra1-a8 is mate and the sixth check at once: the card's own win is what the player played for.
    func testTheSixthCheckThatIsAlsoMateIsASixfoldWin() {
        for playsWhite in [true, false] {
            let c = vsBot(fen: mateFEN, white: playsWhite, rules: 3)
            give(c, checks: 5)
            if playsWhite { tapMove(c, "a1", "a8") } else { XCTAssertTrue(c.performBotActionIfNeeded()) }
            XCTAssertEqual(c.winnerColor, .white)
            XCTAssertEqual(c.matchResult, playsWhite ? .win : .loss)
            XCTAssertEqual(c.endReason, .sixfoldCheck, "plays White: \(playsWhite)")
            let store = AppStore(fileURL: nil)
            XCTAssertEqual(c.recordIfFinished(into: store)?.endReason, .sixfoldCheck)
            XCTAssertEqual(store.matches.first?.endReason.chip, "SIXFOLD CHECK")
            XCTAssertEqual(progress(c), 6, "the flower is full")
            XCTAssertEqual(c.projection.outcome?.reason, .augmentWin(SixfoldCheck.id))
            XCTAssertNil(c.kingFall)
            // What the referee compares stays the engine's.
            XCTAssertEqual(c.state.owned(SixfoldCheck.id, by: .white)?.counter(SixfoldCheck.counterKey), 5)
        }
    }

    /// A whole game: five checks, then a sixth that is mate. The review says what the result screen said;
    /// a record of an older version stays as it was.
    func testTheReviewOfASixthCheckThatIsMate() async throws {
        let setup = makeSetup(mode: .duel, style: .prismaticChaos)
        var config = makeConfig(setup, fen: "7k/8/6K1/8/8/8/8/1R6 w - - 0 1", drafts: true, rules: 3)
        config.augmentPool = [SixfoldCheck.id]
        let c = MatchController(setup: setup, settings: settings(), config: config)
        while c.state.draft != nil { c.pickDraft(slot: 0) }
        for _ in 0..<5 {
            for (from, to) in [("b1", "h1"), ("h8", "g8"), ("h1", "b1"), ("g8", "h8")] { tapMove(c, from, to) }
        }
        XCTAssertFalse(c.isFinished)
        XCTAssertEqual(progress(c), 5)
        tapMove(c, "b1", "b8")
        XCTAssertEqual(c.state.outcome?.reason, .checkmate)
        XCTAssertEqual(c.endReason, .sixfoldCheck)

        let store = AppStore(fileURL: nil)
        let record = try XCTUnwrap(c.recordIfFinished(into: store))
        for reason in [EndReason.sixfoldCheck, .checkmate] {
            var shown = record
            shown.endReason = reason
            let review = GameReview(try await ReviewGame.load(store.archive.file(for: record.id), record: shown).get())
            XCTAssertEqual(review.step.text.text, reason == .sixfoldCheck ? "Sixfold Check" : "Checkmate")
            XCTAssertEqual(review.projection.outcome?.reason, reason == .sixfoldCheck ? .augmentWin(SixfoldCheck.id) : .checkmate)
            review.back()
            XCTAssertEqual(review.step.text.text, "Rb8#")
        }
        let file = store.archive.file(for: record.id)
        let game = try await ReviewGame.load(file, record: record).get()
        XCTAssertEqual(GameReview(game, at: 3).index, 3, "opens where the player was")
        XCTAssertEqual(GameReview(game, at: 999).index, game.steps.count - 1)
        XCTAssertEqual(GameReview(game, at: -1).index, 0)

        // A mate that a draft brought about: its turn was counted before.
        var drafted = c.state
        drafted.log.append(.action(.white, .draftPick(slot: 0), elapsedMs: 0))
        XCTAssertEqual(c.engine.countingSixthCheck(drafted), drafted)
    }

    func testAMateBeforeTheSixthCheckStaysACheckmate() {
        for checks in [0, 4] {
            let c = vsBot(fen: mateFEN, rules: 3)
            give(c, checks: checks)
            tapMove(c, "a1", "a8")
            XCTAssertEqual(c.endReason, .checkmate, "\(checks) checks before")
            XCTAssertNotNil(c.kingFall)
        }
        // The card of the one who was mated.
        let other = vsBot(fen: mateFEN, rules: 3)
        give(other, checks: 5, to: .black)
        tapMove(other, "a1", "a8")
        XCTAssertEqual(other.endReason, .checkmate)
    }

    func testASixthCheckWithoutMate() {
        let c = vsBot(fen: "6k1/8/8/8/8/8/8/R5K1 w - - 0 1", rules: 3)
        give(c, checks: 5)
        tapMove(c, "a1", "a8")
        XCTAssertEqual(c.endReason, .sixfoldCheck)
        XCTAssertEqual(progress(c), 6)
    }

    func testEveryEndingForBothSides() {
        let endings: [(OutcomeReason, Bool, EndReason)] = [
            (.kingCaptured, true, .kingCaptured), (.checkmate, true, .checkmate), (.timeout, true, .timeout),
            (.augmentWin(SixfoldCheck.id), true, .sixfoldCheck),
            (.stalemate, false, .stalemate), (.noLegalAction, false, .stalemate), (.maxPlies, false, .moveLimit),
            (.threefoldRepetition, false, .repetition), (.fiftyMoveRule, false, .fiftyMoves),
            (.insufficientMaterial, false, .insufficientMaterial), (.timeoutInsufficientMaterial, false, .timeoutDraw),
        ]
        for (reason, hasWinner, expected) in endings {
            for white in [true, false] {
                let c = vsBot(white: white, rules: 3)
                c.state.finish(winner: hasWinner ? .white : nil, reason: reason)
                c.refreshProjection()
                let store = AppStore(fileURL: nil)
                let record = c.recordIfFinished(into: store)
                XCTAssertEqual(record?.endReason, expected, "\(reason)")
                XCTAssertEqual(record?.result, !hasWinner ? .draw : white ? .win : .loss, "\(reason)")
            }
        }
        for white in [true, false] {
            let resigned = vsBot(white: white, rules: 3)
            resigned.resign()
            XCTAssertEqual(resigned.endReason, .resignation)
            XCTAssertEqual(resigned.matchResult, .loss)
        }
        // No two endings share their words.
        XCTAssertEqual(Set(EndReason.allCases.map(\.chip)).count, EndReason.allCases.count)
        XCTAssertEqual(Set(EndReason.allCases.map { OnlineMatchCopy.subtitle($0, timeControl: .untimed) }).count,
                       EndReason.allCases.count)
        for reason in EndReason.allCases {
            let coded = try? JSONDecoder().decode(MatchRecord.self, from: JSONEncoder().encode(makeRecord(reason)))
            XCTAssertEqual(coded?.endReason, reason, "kept in the history")
        }
    }
}
