import XCTest

/// Slice 15f2: Game review flows from History and from the match result screen.
/// Run via -only-testing:AugmentedChessUITests/GameReviewUITests.
final class GameReviewUITests: ReviewUITestCase {
    private static let reviewRowID = "historyRow-00000000-0000-0000-0000-000000000024"

    // MARK: - Helpers

    private func boardValue(_ board: XCUIElement) -> String {
        board.value as? String ?? ""
    }

    private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 8) -> Bool {
        waitUntil(timeout: timeout) { !element.exists }
    }

    private func scrollToAndTap(
        _ element: XCUIElement,
        shotBeforeTap: String? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "element should exist", file: file, line: line)
        for _ in 0..<4 where !element.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(element.isHittable, "element should become hittable after scrolling", file: file, line: line)
        if let shotBeforeTap {
            shot(shotBeforeTap)
        }
        element.tap()
    }

    private func waitFor3DSlide() {
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }

    private func assertControlsFitScreen(file: StaticString = #filePath, line: UInt = #line) {
        let screen = app.frame
        let ids = [
            "reviewFirst", "reviewBack", "reviewForward",
            "reviewLast", "reviewClose", "reviewBoardToggle", "reviewFlip", "reviewPlay"
        ]
        for id in ids {
            let control = app.buttons[id].firstMatch
            XCTAssertTrue(control.exists, "\(id) should exist", file: file, line: line)
            let frame = control.frame
            XCTAssertGreaterThanOrEqual(
                frame.minX, 0,
                "\(id) runs off left edge: \(frame)",
                file: file, line: line
            )
            XCTAssertLessThanOrEqual(
                frame.maxX, screen.maxX,
                "\(id) runs off right edge: \(frame) exceeds \(screen.maxX)",
                file: file, line: line
            )
            XCTAssertLessThanOrEqual(
                frame.maxY, screen.maxY,
                "\(id) runs off bottom edge: \(frame) exceeds \(screen.maxY)",
                file: file, line: line
            )
        }
        let step = element("reviewStep")
        let first = app.buttons["reviewFirst"].firstMatch
        XCTAssertTrue(step.exists, "reviewStep should exist", file: file, line: line)
        let stripGap = first.frame.minY - step.frame.maxY
        XCTAssertGreaterThanOrEqual(
            stripGap, 40,
            "bottom panel is only as tall as its content (gap \(stripGap))",
            file: file, line: line
        )
        XCTAssertLessThanOrEqual(
            stripGap, 90,
            "bottom panel is only as tall as its content (gap \(stripGap))",
            file: file, line: line
        )
    }

    // MARK: - A. History walk

    func testHistoryWalk() {
        launch(["-demo", "-uiTestReview", "-startTab", "history"])

        let row = app.buttons[Self.reviewRowID].firstMatch
        scrollToAndTap(row, shotBeforeTap: "review-history-row")

        let step = element("reviewStep")
        let board3D = element("board3D")
        XCTAssertTrue(waitForLabel(step, timeout: 10) { $0 == "Black resigned" }, "opens at end step")
        XCTAssertTrue(board3D.waitForExistence(timeout: 12), "3D review board appears")
        waitFor3DSlide()
        shot("review-end-3d")
        assertControlsFitScreen()

        let first = app.buttons["reviewFirst"].firstMatch
        let back = app.buttons["reviewBack"].firstMatch
        let forward = app.buttons["reviewForward"].firstMatch
        let last = app.buttons["reviewLast"].firstMatch
        let toggle = app.buttons["reviewBoardToggle"].firstMatch
        let close = app.buttons["reviewClose"].firstMatch

        first.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Start position" }, "first jumps to Start position")
        XCTAssertTrue(waitUntil { !first.isEnabled && !back.isEnabled }, "First and Back disabled at start")
        let move1 = app.buttons["reviewMove-1"].firstMatch
        XCTAssertTrue(waitUntil { move1.exists && move1.isHittable }, "strip scrolls back to the start")
        waitFor3DSlide()
        shot("review-start-3d")

        var records: [(label: String, board: String)] = []
        var previousLabel = step.label
        for idx in 1...3 {
            forward.tap()
            XCTAssertTrue(waitForLabel(step) { $0 != previousLabel }, "forward step \(idx) updates step label")
            previousLabel = step.label
            records.append((previousLabel, boardValue(board3D)))
        }
        waitFor3DSlide()
        shot("review-step3-3d")

        back.tap()
        XCTAssertTrue(waitUntil {
            step.exists && step.label == records[1].label && boardValue(board3D) == records[1].board
        }, "back returns to step 2 label and board value")

        let move5 = app.buttons["reviewMove-5"].firstMatch
        XCTAssertTrue(move5.waitForExistence(timeout: 5), "move 5 pill exists")
        move5.tap()
        XCTAssertTrue(waitUntil { move5.isSelected && step.label != records[1].label },
                      "tapping reviewMove-5 selects it and updates step label")
        waitFor3DSlide()
        shot("review-move5-3d")

        last.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Black resigned" }, "last jumps to end")

        toggle.tap()
        let board2D = element("board2D")
        XCTAssertTrue(board2D.waitForExistence(timeout: 8), "switches to 2D board")
        shot("review-end-2d")
        assertControlsFitScreen()
        let board2DFrame = board2D.frame
        XCTAssertLessThanOrEqual(
            board2DFrame.maxY, step.frame.minY,
            "2D board sits above bottom panel: board2D=\(board2DFrame), reviewStep=\(step.frame)"
        )
        XCTAssertGreaterThanOrEqual(
            board2DFrame.width, 300,
            "2D board keeps full width: \(board2DFrame)"
        )

        first.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Start position" }, "2D first jumps to Start position")
        shot("review-start-2d")
        for idx in 0..<3 {
            forward.tap()
            XCTAssertTrue(waitForLabel(step) { $0 == records[idx].label }, "2D forward \(idx + 1) matches 3D label")
        }
        shot("review-step3-2d")
        back.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == records[1].label }, "2D back matches step 2 label")
        last.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Black resigned" }, "2D last jumps to end")

        close.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8), "closing returns to History row")
    }

    /// The bar and the ratings arrive while the review is open; the keys are large and go on while held.
    func testRatingsAndControls() {
        launch(["-demo", "-uiTestReview", "-startTab", "history"])
        scrollToAndTap(app.buttons[Self.reviewRowID].firstMatch)
        let step = element("reviewStep"), bar = element("reviewEvaluation"), rating = element("reviewRating")
        XCTAssertTrue(waitForLabel(step, timeout: 10) { $0 == "Black resigned" }, "opens at end step")
        XCTAssertTrue(waitUntil { bar.exists && bar.value as? String == "White won" }, "the bar shows the result")

        app.buttons["reviewFirst"].firstMatch.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Start position" })
        XCTAssertFalse(rating.exists, "the start has no rating")
        let forward = app.buttons["reviewForward"].firstMatch
        forward.tap()
        XCTAssertTrue(waitForLabel(step) { $0 != "Start position" })
        // The first draft comes before the first move.
        if step.label == "Draft" { forward.tap() }
        XCTAssertTrue(waitUntil(timeout: 20) { rating.exists }, "the move is rated")
        XCTAssertTrue((bar.value as? String ?? "").contains("ahead") || bar.value as? String == "Even", "\(bar.value ?? "")")
        shot("review-rating-3d")

        // The shown move is rated first, also while the rest of the game is still open.
        // Two moves in a row can read the same, so the list tells when a step is done.
        let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'reviewMove-' AND isSelected == true")).firstMatch
        for _ in 0..<14 where !step.label.hasPrefix("Knight takes c7") {
            let before = selected.identifier
            forward.tap()
            XCTAssertTrue(waitUntil { selected.exists && selected.identifier != before }, "Forward leaves \(before)")
        }
        XCTAssertTrue(waitForLabel(rating, timeout: 40) { $0.hasPrefix("Blunder. Better was") }, "Nxc7+ gives the win away")
        let marked = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'reviewMove-' AND value == 'Blunder'"))
        XCTAssertTrue(waitUntil { marked.count > 0 }, "the list marks it")
        // What is on the screen is plain words, not notation such as "Nxc7+".
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'xc7'")).firstMatch.exists)
        waitFor3DSlide()
        shot("review-blunder-3d")

        let ids = ["reviewFirst", "reviewBack", "reviewPlay", "reviewForward", "reviewLast"]
        let frames = ids.map { app.buttons[$0].firstMatch.frame }
        for (id, frame) in zip(ids, frames) {
            XCTAssertGreaterThanOrEqual(frame.width, 56, id)
            XCTAssertGreaterThanOrEqual(frame.height, 48, id)
        }
        for (left, right) in zip(frames, frames.dropFirst()) {
            XCTAssertLessThan(right.minX - left.maxX, 8, "no gap to miss a key in")
        }
        let flip = app.buttons["reviewFlip"].firstMatch
        XCTAssertLessThan(flip.frame.maxY, step.frame.minY - 200, "the board is turned from the top bar")
        flip.tap()
        waitFor3DSlide()
        shot("review-flipped-3d")
        flip.tap()

        app.buttons["reviewFirst"].firstMatch.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Start position" })
        forward.press(forDuration: 2)
        XCTAssertTrue(waitUntil { selected.exists }, "a move is shown")
        let reached = Int(selected.identifier.dropFirst("reviewMove-".count)) ?? 0
        XCTAssertGreaterThan(reached, 2, "holding Forward goes on")
        app.buttons["reviewBoardToggle"].firstMatch.tap()
        XCTAssertTrue(element("board2D").waitForExistence(timeout: 8))
        shot("review-rating-2d")
        assertControlsFitScreen()
    }

    func testDraftStep() {
        launch(["-demo", "-uiTestReview", "-startTab", "history"])

        let row = app.buttons[Self.reviewRowID].firstMatch
        scrollToAndTap(row)

        let step = element("reviewStep")
        let board3D = element("board3D")
        XCTAssertTrue(waitForLabel(step, timeout: 10) { $0 == "Black resigned" }, "opens at end step")
        XCTAssertTrue(board3D.waitForExistence(timeout: 12), "3D review board appears")

        let first = app.buttons["reviewFirst"].firstMatch
        let forward = app.buttons["reviewForward"].firstMatch
        let toggle = app.buttons["reviewBoardToggle"].firstMatch

        first.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Start position" }, "first jumps to Start position")

        var foundDraft = false
        var previousLabel = step.label
        for _ in 0..<27 {
            if !forward.isEnabled { break }
            forward.tap()
            _ = waitForLabel(step, timeout: 5) { $0 != previousLabel }
            previousLabel = step.label
            if previousLabel == "Draft" {
                foundDraft = true
                break
            }
        }
        XCTAssertTrue(foundDraft, "found Draft step")
        waitFor3DSlide()
        shot("review-draft-3d")

        toggle.tap()
        let board2D = element("board2D")
        XCTAssertTrue(board2D.waitForExistence(timeout: 8), "switches to 2D board")
        shot("review-draft-2d")
    }

    // MARK: - B. Quick stepping

    func testQuickStepping() {
        launch(["-demo", "-uiTestReview", "-startTab", "history"])

        let row = app.buttons[Self.reviewRowID].firstMatch
        scrollToAndTap(row)

        let step = element("reviewStep")
        let board3D = element("board3D")
        XCTAssertTrue(waitForLabel(step, timeout: 10) { $0 == "Black resigned" }, "opens at end step")
        XCTAssertTrue(board3D.waitForExistence(timeout: 12), "3D review board appears")

        let first = app.buttons["reviewFirst"].firstMatch
        let back = app.buttons["reviewBack"].firstMatch
        let forward = app.buttons["reviewForward"].firstMatch

        first.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Start position" }, "jumps to start")
        let startBoard = boardValue(board3D)

        var records: [(label: String, board: String)] = []
        var previousLabel = step.label
        for idx in 1...5 {
            forward.tap()
            XCTAssertTrue(waitForLabel(step) { $0 != previousLabel }, "slow forward \(idx) updates label")
            previousLabel = step.label
            records.append((previousLabel, boardValue(board3D)))
        }

        first.tap()
        XCTAssertTrue(waitUntil {
            step.exists && step.label == "Start position" && boardValue(board3D) == startBoard
        }, "returns to start before burst")

        for _ in 0..<5 { forward.tap() }
        let target = records[4]
        XCTAssertTrue(waitUntil(timeout: 10) {
            step.exists && step.label == target.label && boardValue(board3D) == target.board
        }, "5 quick forwards settle on record 5")

        for _ in 0..<5 { back.tap() }
        XCTAssertTrue(waitUntil(timeout: 10) {
            step.exists && step.label == "Start position" && boardValue(board3D) == startBoard
        }, "5 quick backs settle on Start position")
    }

    // MARK: - C. Result to review

    func testResultToReview() {
        openReviewFromResult(shotBeforeTap: "review-result-button")
        let resultTitle = element("resultTitle")

        let step = element("reviewStep")
        XCTAssertTrue(waitForLabel(step, timeout: 10) { $0 == "White resigned" }, "shows resignation end step")
        let board3D = element("board3D")
        XCTAssertTrue(board3D.waitForExistence(timeout: 12), "review 3D board appears")
        let boardAppeared = Date()
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "board3D").count, 1,
                       "exactly one 3D board is mounted")
        RunLoop.current.run(until: boardAppeared.addingTimeInterval(1))
        shot("review-from-result-1s")
        RunLoop.current.run(until: boardAppeared.addingTimeInterval(4))
        shot("review-from-result-4s")
        RunLoop.current.run(until: boardAppeared.addingTimeInterval(9))
        shot("review-from-result-9s")

        let toggle = app.buttons["reviewBoardToggle"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "board toggle exists")
        toggle.tap()
        let board2D = element("board2D")
        XCTAssertTrue(board2D.waitForExistence(timeout: 8), "switches to 2D board")
        shot("review-from-result-2d")

        toggle.tap()
        XCTAssertTrue(board3D.waitForExistence(timeout: 12), "returns to 3D board")
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        shot("review-from-result-3d-again")

        let close = app.buttons["reviewClose"].firstMatch
        close.tap()
        XCTAssertTrue(resultTitle.waitForExistence(timeout: 8), "returns to result title")
        let resultHome = app.buttons["resultHome"].firstMatch
        XCTAssertTrue(resultHome.waitForExistence(timeout: 8), "result Home button visible")
        XCTAssertTrue(waitUntilGone(board3D), "review 3D board is unmounted on close")
        XCTAssertTrue(waitUntil(timeout: 8) { resultHome.isHittable }, "result Home button becomes hittable")
        shot("review-back-on-result")
    }

    // MARK: - D. Old game

    func testOldGameUnavailable() {
        launch(["-demo", "-startTab", "history"])

        let firstRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "historyRow-")).element(boundBy: 0)
        scrollToAndTap(firstRow)

        let card = element("reviewUnavailable")
        XCTAssertTrue(card.waitForExistence(timeout: 8), "unavailable card appears for old demo row")
        let message = app.staticTexts["This game was played before the app kept moves. Only the result is saved."].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5), "old-game unavailable message shown")
        shot("review-unavailable")

        let close = app.buttons["reviewClose"].firstMatch
        close.tap()
        XCTAssertTrue(waitUntilGone(card), "closing dismisses unavailable card")
    }
}
