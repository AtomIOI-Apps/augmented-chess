import XCTest
import ChessCore
@testable import AppCore

@MainActor
final class GameReviewDemoTests: XCTestCase {
    func testUITestReviewGameLoadsAndIsDeterministic() async throws {
        let expectedID = UUID(uuidString: "00000000-0000-0000-0000-000000000024")!

        let store1 = AppStore.demo()
        store1.addUITestReviewGame()
        let record1 = try XCTUnwrap(store1.matches.first)
        XCTAssertEqual(record1.id, expectedID)
        XCTAssertTrue(store1.archive.has(expectedID))
        XCTAssertNil(store1.missingMoves(of: record1))

        let loaded1 = await ReviewGame.load(store1.archive.file(for: expectedID), record: record1)
        guard case .success(let game1) = loaded1 else {
            XCTFail("Expected demo review game to load, got \(loaded1)")
            return
        }

        XCTAssertFalse(game1.isCut)
        XCTAssertTrue(game1.steps.contains { $0.kind == .draft })
        XCTAssertGreaterThan(game1.steps.count, 10)
        XCTAssertEqual(game1.steps.first?.kind, .start)
        XCTAssertEqual(game1.steps.last?.kind, .end)
        XCTAssertEqual(game1.steps.last?.text.spoken, "Black resigned")

        let store2 = AppStore.demo()
        store2.addUITestReviewGame()
        let record2 = try XCTUnwrap(store2.matches.first)
        let loaded2 = await ReviewGame.load(store2.archive.file(for: expectedID), record: record2)
        guard case .success(let game2) = loaded2 else {
            XCTFail("Expected second demo review game to load, got \(loaded2)")
            return
        }

        XCTAssertEqual(game1.steps.count, game2.steps.count)
        for (a, b) in zip(game1.steps, game2.steps) {
            XCTAssertEqual(a.id, b.id)
            XCTAssertEqual(a.kind, b.kind)
            XCTAssertEqual(a.number, b.number)
            XCTAssertEqual(a.mover, b.mover)
            XCTAssertEqual(a.text.text, b.text.text)
            XCTAssertEqual(a.text.spoken, b.text.spoken)
            XCTAssertEqual(a.text.cards, b.text.cards)
        }

        let review = GameReview(game1)
        XCTAssertTrue(review.isAtEnd)
        XCTAssertEqual(review.step.text.spoken, "Black resigned")
        review.first()
        XCTAssertTrue(review.isAtStart)
        review.forward()
        XCTAssertEqual(review.index, 1)
        review.go(to: 5)
        XCTAssertEqual(review.index, 5)
        review.last()
        XCTAssertTrue(review.isAtEnd)
    }
}
