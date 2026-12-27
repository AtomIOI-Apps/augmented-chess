import XCTest

/// Slice 15f: Game review flows from the result screen and from History.
/// Run via -only-testing:AugmentedChessUITests/GameReviewUITests.
final class GameReviewUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    private func launch(_ args: [String]) {
        app = XCUIApplication()
        app.launchArguments = args
        app.launch()
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func waitForLabel(
        _ element: XCUIElement,
        timeout: TimeInterval = 8,
        _ matches: (String) -> Bool
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists && matches(element.label) { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return false
    }

    private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 8) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !element.exists { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return false
    }

    private func scrollToAndTap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "element should exist", file: file, line: line)
        for _ in 0..<4 where !element.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(element.isHittable, "element should become hittable after scrolling", file: file, line: line)
        element.tap()
    }

    private func playScriptedMateToResult() {
        let board = element("board3D")
        XCTAssertTrue(board.waitForExistence(timeout: 15), "3D board should appear")
        let ready = app.staticTexts["uiTestBoardReady"].firstMatch
        XCTAssertTrue(waitForLabel(ready, timeout: 25) { $0 == "ready" }, "scripted match becomes playable")
        let lastTap = app.staticTexts["uiTestLastTap"].firstMatch
        assertBoardTap(board, lastTapLabel: lastTap, file: 7, rank: 4, expected: "h5")
        Thread.sleep(forTimeInterval: 0.35)
        assertBoardTap(board, lastTapLabel: lastTap, file: 5, rank: 6, expected: "f7")
        let title = element("resultTitle")
        XCTAssertTrue(title.waitForExistence(timeout: 15), "result screen after checkmate")
    }

    // MARK: - Cases

    func testResultReviewStepThrough() {
        launch(["-demo", "-uiTestMatch", "-uiTestMate", "-uiTestFastTransitions"])
        playScriptedMateToResult()

        let reviewBtn = app.buttons["resultReview"].firstMatch
        XCTAssertTrue(reviewBtn.waitForExistence(timeout: 5), "Review button appears when archive exists")
        reviewBtn.tap()

        let counter = element("reviewStepCounter")
        let caption = element("reviewCaption")
        XCTAssertTrue(waitForLabel(counter, timeout: 10) { $0 == "Start" }, "review opens at Start")
        XCTAssertTrue(element("board3D").waitForExistence(timeout: 12), "3D board loads in review")

        let forward = app.buttons["reviewForward"].firstMatch
        let back = app.buttons["reviewBack"].firstMatch
        let first = app.buttons["reviewFirst"].firstMatch
        let last = app.buttons["reviewLast"].firstMatch

        // Step forward through all 7 half-moves to checkmate (within 10-tap burst limit).
        for step in 1...7 {
            forward.tap()
            XCTAssertTrue(waitForLabel(counter) { $0 == "Move \(step) / 7" }, "counter reaches step \(step)")
        }
        XCTAssertTrue(waitForLabel(caption) { $0.contains("Qxf7#") && $0.contains("Checkmate") },
                      "checkmate caption shown at final move")

        back.tap()
        XCTAssertTrue(waitForLabel(counter) { $0 == "Move 6 / 7" }, "back snaps to step 6")

        first.tap()
        XCTAssertTrue(waitForLabel(counter) { $0 == "Start" }, "first jumps to Start")

        last.tap()
        XCTAssertTrue(waitForLabel(counter) { $0 == "Move 7 / 7" }, "last jumps to end")

        let movePill = app.buttons["reviewMove-2"].firstMatch
        if movePill.waitForExistence(timeout: 3) && movePill.isHittable {
            movePill.tap()
            XCTAssertTrue(waitForLabel(counter) { $0 == "Move 2 / 7" }, "tapping move pill jumps to step 2")
        }

        app.buttons["reviewFlip"].firstMatch.tap()
        XCTAssertTrue(counter.exists, "review stays responsive after flip")

        let boardToggle = app.buttons["reviewBoardToggle"].firstMatch
        boardToggle.tap()
        XCTAssertTrue(element("board2D").waitForExistence(timeout: 8), "switches to 2D board")
        boardToggle.tap()
        XCTAssertTrue(element("board3D").waitForExistence(timeout: 12), "switches back to 3D board")

        let close = app.buttons["reviewClose"].firstMatch
        close.tap()
        XCTAssertTrue(waitUntilGone(close), "closing review dismisses the screen")
    }

    func testHistorySavedGameReview() {
        launch(["-demo", "-uiTestMatch", "-uiTestMate", "-uiTestFastTransitions"])
        playScriptedMateToResult()

        let home = app.buttons["resultHome"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 5), "Home button on result screen")
        home.tap()

        let historyTab = app.tabBars.buttons["History"].firstMatch
        XCTAssertTrue(historyTab.waitForExistence(timeout: 8), "History tab visible after returning Home")
        historyTab.tap()

        let topRow = app.buttons["historyRow-0"].firstMatch
        scrollToAndTap(topRow)

        let counter = element("reviewStepCounter")
        XCTAssertTrue(waitForLabel(counter, timeout: 10) { $0 == "Start" }, "saved History game opens at Start")

        app.buttons["reviewForward"].firstMatch.tap()
        XCTAssertTrue(waitForLabel(counter) { $0 == "Move 1 / 7" }, "steps forward from History review")
        app.buttons["reviewBack"].firstMatch.tap()
        XCTAssertTrue(waitForLabel(counter) { $0 == "Start" }, "steps back from History review")

        let close = app.buttons["reviewClose"].firstMatch
        close.tap()
        XCTAssertTrue(waitUntilGone(close), "closes History review")
    }

    func testHistoryUnsavedGameShowsUnavailable() {
        launch(["-demo", "-startTab", "history"])

        let firstDemoRow = app.buttons["historyRow-0"].firstMatch
        scrollToAndTap(firstDemoRow)

        let card = element("reviewUnavailable")
        XCTAssertTrue(card.waitForExistence(timeout: 8), "unavailable card appears for demo row")
        let message = app.staticTexts["Moves for this game weren't saved."].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5), "plain missing-moves message shown")

        let close = app.buttons["reviewClose"].firstMatch
        close.tap()
        XCTAssertTrue(waitUntilGone(card), "closes unavailable card back to History")
    }
}
