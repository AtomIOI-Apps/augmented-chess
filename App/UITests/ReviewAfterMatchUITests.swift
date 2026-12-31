import XCTest

/// The review goes on with the 3D board of the match before it. These matches leave that board with moves
/// played, a fallen king, the other side in front, or no 3D board at all.
final class ReviewAfterMatchUITests: ReviewUITestCase {
    /// The board then reports whether every piece stands where the position says.
    private static let reportsPlacement = ["-uiTestCards", "none"]

    private func assertPlaced(_ message: String, line: UInt = #line) {
        let placement = element("uiTestPlacement")
        XCTAssertTrue(waitForLabel(placement, timeout: 8) { $0 == "ok" },
                      "\(message): \(placement.exists ? placement.label : "no board")", line: line)
    }

    private func assertDrawn(_ message: String, framing: GardenSeat.Framing = .review, line: UInt = #line) {
        let board = element("board3D")
        XCTAssertTrue(board.waitForExistence(timeout: 12), "\(message): 3D board is mounted", line: line)
        XCTAssertTrue(waitUntil(timeout: 2) { squareContrast(on: board, framing: framing) >= Self.drawnContrast },
                      "\(message): board is drawn", line: line)
    }

    private func waitForMatch(line: UInt = #line) {
        XCTAssertTrue(waitForLabel(element("uiTestBoardReady"), timeout: 25) { $0 == "ready" }, "match is playable", line: line)
        Thread.sleep(forTimeInterval: 0.5)
    }

    /// Two squares of a move on the 3D board, seen from the side that plays it.
    private func play(_ from: String, _ to: String, black: Bool = false) {
        let board = element("board3D")
        for name in [from, to] {
            let codes = Array(name.utf8)
            let at = GardenSeat.squareCentre(file: Int(codes[0]) - 97, rank: Int(codes[1]) - 49, flipped: black)
            guard let p = GardenSeat.screenPoint(boardX: at.x, boardZ: at.z, size: board.frame.size) else {
                return XCTFail("no screen point for \(name)")
            }
            board.coordinate(withNormalizedOffset: CGVector(dx: p.x, dy: p.y)).tap()
            XCTAssertTrue(waitForLabel(element("uiTestLastTap"), timeout: 3) { $0 == name }, "tapped \(name)")
        }
        // The move lands and the board turns to the other player.
        Thread.sleep(forTimeInterval: 1.5)
    }

    func testAfterCheckmate() {
        launch(["-demo", "-uiTestMatch", "-uiTestDuel"] + Self.reportsPlacement)
        waitForMatch()
        play("f2", "f3")
        play("e7", "e5", black: true)
        play("g2", "g4")
        play("d8", "h4", black: true)

        XCTAssertTrue(element("resultTitle").waitForExistence(timeout: 20), "result screen appears after checkmate")
        shot("after-mate-1-result")
        tapReviewOnResult()
        let step = element("reviewStep")
        XCTAssertTrue(waitForLabel(step, timeout: 10) { $0 == "Checkmate" }, "review opens on the last step")
        assertPlaced("last position")
        assertDrawn("last position")
        shot("after-mate-2-end")

        app.buttons["reviewFirst"].firstMatch.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Start position" }, "first jumps to Start position")
        assertPlaced("start position")
        assertDrawn("start position")
        shot("after-mate-3-start")

        let forward = app.buttons["reviewForward"].firstMatch
        for move in 1...4 {
            let before = step.label
            forward.tap()
            XCTAssertTrue(waitForLabel(step) { $0 != before }, "forward plays move \(move)")
            Thread.sleep(forTimeInterval: 1)
            assertPlaced("after move \(move)")
        }
        shot("after-mate-4-moves")

        app.buttons["reviewClose"].firstMatch.tap()
        let again = app.buttons["playAgain"].firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 8), "closing returns to the result")
        XCTAssertTrue(waitUntil { again.isHittable }, "rematch can be tapped")
        shot("after-mate-5-result")
        again.tap()
        waitForMatch()
        assertPlaced("rematch")
        assertDrawn("rematch", framing: .match)
        shot("after-mate-6-rematch")
    }

    /// Black is to move, so the match shows Black's side in front and the review White's.
    func testAfterResigningAsBlack() {
        launch(["-demo", "-uiTestMatch", "-uiTestDuel"] + Self.reportsPlacement)
        waitForMatch()
        play("e2", "e4")
        shot("after-black-1-match")
        resignToReview()
        XCTAssertTrue(waitForLabel(element("reviewStep"), timeout: 10) { $0 == "Black resigned" }, "review opens")
        assertPlaced("last position")
        assertDrawn("last position")
        shot("after-black-2-review")
    }

    func testAfterFlatMatch() {
        openReviewFromResult(["-uiTestFlat"])
        XCTAssertTrue(waitForLabel(element("reviewStep"), timeout: 10) { $0 == "White resigned" }, "review opens")
        XCTAssertTrue(element("board2D").waitForExistence(timeout: 8), "review opens flat after a flat match")
        XCTAssertFalse(element("board3D").exists, "no 3D board behind the flat one")
        shot("after-flat-1-2d")
        let toggle = app.buttons["reviewBoardToggle"].firstMatch
        toggle.tap()
        assertDrawn("switched to 3D")
        shot("after-flat-2-3d")
        toggle.tap()
        XCTAssertTrue(element("board2D").waitForExistence(timeout: 8), "back to 2D")
        app.buttons["reviewClose"].firstMatch.tap()
        XCTAssertTrue(element("resultTitle").waitForExistence(timeout: 8), "closing returns to the result")
        shot("after-flat-3-result")
    }
}
