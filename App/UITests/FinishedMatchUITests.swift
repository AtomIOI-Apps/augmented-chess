import XCTest

/// Leaving the app on the result or in the review of a local match, and coming back to the same page.
final class FinishedMatchUITests: ReviewUITestCase {
    private func launchSaved(_ arguments: String..., flat: Bool) {
        launch(["-demo", "-uiTestSavedMatch"] + (flat ? ["-uiTestFlat"] : []) + arguments)
    }

    /// Nothing gets a chance to save: the process is killed.
    private func relaunch(flat: Bool) {
        app.terminate()
        launchSaved(flat: flat)
    }

    private func tap(_ id: String, line: UInt = #line) {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(waitUntil(timeout: 20) { button.exists && button.isHittable }, "\(id) can be tapped", line: line)
        button.tap()
    }

    private func assertResult(_ message: String, line: UInt = #line) {
        let title = element("resultTitle")
        XCTAssertTrue(title.waitForExistence(timeout: 20), "\(message): result", line: line)
        XCTAssertEqual(title.label, "DEFEAT", message, line: line)
        XCTAssertTrue(app.staticTexts["RESIGNED"].firstMatch.exists, message, line: line)
        XCTAssertTrue(waitUntil(timeout: 10) { self.app.buttons["resultHome"].firstMatch.isHittable }, "\(message): usable", line: line)
    }

    private func leaveAndReturn() {
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
    }

    private func comeBack(flat: Bool) {
        launchSaved("-uiTestSavedMatchReset", "-uiTestSavedMatchRanked", flat: flat)
        tap("continueMatch")
        resignLocalMatch(app)
        assertResult("after resigning")
        leaveAndReturn()
        assertResult("back from the home screen")
        relaunch(flat: flat)
        assertResult("after the app was closed")
        shot(flat ? "162-flat-result-again" : "160-result-again")

        tap("resultReview")
        let step = element("reviewStep")
        XCTAssertTrue(waitForLabel(step, timeout: 10) { $0 == "White resigned" }, "review opens")
        tap("reviewFirst")
        XCTAssertTrue(waitForLabel(step) { $0 == "Start position" })
        leaveAndReturn()
        XCTAssertTrue(waitForLabel(step) { $0 == "Start position" }, "back from the home screen")
        relaunch(flat: flat)
        XCTAssertTrue(waitForLabel(step, timeout: 20) { $0 == "Start position" }, "the review is back at its step")
        if flat {
            XCTAssertTrue(element("board2D").waitForExistence(timeout: 8))
        } else {
            let board = element("board3D")
            XCTAssertTrue(board.waitForExistence(timeout: 12))
            XCTAssertTrue(waitUntil(timeout: 5) { squareContrast(on: board) >= Self.drawnContrast }, "the board is drawn")
        }
        shot(flat ? "163-flat-review-again" : "161-review-again")
        tap("reviewClose")
        assertResult("closing the review")
    }

    func testBackOnTheBoardIn3D() {
        comeBack(flat: false)
        tap("resultHome")
        XCTAssertTrue(waitUntil(timeout: 10) { self.app.buttons["playButton"].firstMatch.isHittable }, "the hub")
        relaunch(flat: false)
        XCTAssertTrue(waitUntil(timeout: 20) { self.app.buttons["playButton"].firstMatch.isHittable }, "left for good")
        XCTAssertFalse(element("resultTitle").exists)
        XCTAssertFalse(app.buttons["continueMatch"].exists)
    }

    func testBackOnTheFlatBoardAndPlayAgain() {
        comeBack(flat: true)
        tap("playAgain")
        let menu = app.buttons["matchMenu"].firstMatch
        XCTAssertTrue(waitUntil(timeout: 25) { menu.exists && menu.isHittable }, "the next match")
        XCTAssertFalse(element("resultTitle").exists)
        relaunch(flat: true)
        XCTAssertTrue(waitUntil(timeout: 25) { menu.exists && menu.isHittable }, "the next match is the one that is kept")
        XCTAssertFalse(element("resultTitle").exists)
    }

    /// Ra1-a8 is the sixth check and mate.
    func testSixthCheckThatIsMate() {
        launch(["-demo", "-uiTestMatch", "-uiTestCards", "sixthmate"])
        XCTAssertTrue(waitForLabel(element("uiTestBoardReady"), timeout: 25) { $0 == "ready" }, "match is playable")
        Thread.sleep(forTimeInterval: 0.5)
        let board = element("board3D")
        for rank in [0, 7] {
            board.coordinate(withNormalizedOffset: normalizedBoardPoint(file: 0, rank: rank, in: board.frame)).tap()
            Thread.sleep(forTimeInterval: 0.6)
        }
        shot("164-sixth-check-mate")
        XCTAssertTrue(element("resultTitle").waitForExistence(timeout: 20), "result")
        XCTAssertEqual(element("resultTitle").label, "VICTORY!")
        XCTAssertTrue(app.staticTexts["SIXFOLD CHECK"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["CHECKMATE"].exists)
        Thread.sleep(forTimeInterval: 1.5)
        shot("165-sixth-check-result")
    }
}
