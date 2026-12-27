import XCTest

/// Slice 15f2: Game review flows from History and from the match result screen.
/// Run via -only-testing:AugmentedChessUITests/GameReviewUITests.
final class GameReviewUITests: XCTestCase {
    private static let reviewRowID = "historyRow-00000000-0000-0000-0000-000000000024"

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

    private func boardValue(_ board: XCUIElement) -> String {
        board.value as? String ?? ""
    }

    private func waitUntil(timeout: TimeInterval = 8, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return condition()
    }

    private func waitForLabel(
        _ element: XCUIElement,
        timeout: TimeInterval = 8,
        _ matches: (String) -> Bool
    ) -> Bool {
        waitUntil(timeout: timeout) { element.exists && matches(element.label) }
    }

    private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 8) -> Bool {
        waitUntil(timeout: timeout) { !element.exists }
    }

    private func scrollToAndTap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "element should exist", file: file, line: line)
        for _ in 0..<4 where !element.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(element.isHittable, "element should become hittable after scrolling", file: file, line: line)
        element.tap()
    }

    // MARK: - A. History walk

    func testHistoryWalk() {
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
        let last = app.buttons["reviewLast"].firstMatch
        let toggle = app.buttons["reviewBoardToggle"].firstMatch
        let close = app.buttons["reviewClose"].firstMatch

        first.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Start position" }, "first jumps to Start position")
        XCTAssertTrue(waitUntil { !first.isEnabled && !back.isEnabled }, "First and Back disabled at start")

        var records: [(label: String, board: String)] = []
        var previousLabel = step.label
        for idx in 1...3 {
            forward.tap()
            XCTAssertTrue(waitForLabel(step) { $0 != previousLabel }, "forward step \(idx) updates step label")
            previousLabel = step.label
            records.append((previousLabel, boardValue(board3D)))
        }

        back.tap()
        XCTAssertTrue(waitUntil {
            step.exists && step.label == records[1].label && boardValue(board3D) == records[1].board
        }, "back returns to step 2 label and board value")

        let move5 = app.buttons["reviewMove-5"].firstMatch
        XCTAssertTrue(move5.waitForExistence(timeout: 5), "move 5 pill exists")
        move5.tap()
        XCTAssertTrue(waitUntil { move5.isSelected && step.label != records[1].label },
                      "tapping reviewMove-5 selects it and updates step label")

        last.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Black resigned" }, "last jumps to end")

        toggle.tap()
        let board2D = element("board2D")
        XCTAssertTrue(board2D.waitForExistence(timeout: 8), "switches to 2D board")

        first.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Start position" }, "2D first jumps to Start position")
        for idx in 0..<3 {
            forward.tap()
            XCTAssertTrue(waitForLabel(step) { $0 == records[idx].label }, "2D forward \(idx + 1) matches 3D label")
        }
        back.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == records[1].label }, "2D back matches step 2 label")
        last.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Black resigned" }, "2D last jumps to end")

        close.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8), "closing returns to History row")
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
        launch(["-demo", "-uiTestMatch"])

        let menu = element("matchMenu")
        XCTAssertTrue(menu.waitForExistence(timeout: 15), "match menu appears")
        XCTAssertTrue(waitUntil(timeout: 15) { menu.isHittable }, "match menu becomes hittable")
        menu.tap()

        let resign = app.buttons["Resign"].firstMatch
        XCTAssertTrue(resign.waitForExistence(timeout: 8), "Resign menu option appears")
        resign.tap()

        let confirmResign = app.buttons["Resign Match"].firstMatch
        XCTAssertTrue(confirmResign.waitForExistence(timeout: 8), "Resign Match confirmation appears")
        confirmResign.tap()

        let resultTitle = element("resultTitle")
        XCTAssertTrue(resultTitle.waitForExistence(timeout: 15), "result screen appears after resignation")

        let reviewBtn = app.buttons["resultReview"].firstMatch
        XCTAssertTrue(reviewBtn.waitForExistence(timeout: 8), "Review button appears on result screen")
        reviewBtn.tap()

        let step = element("reviewStep")
        XCTAssertTrue(waitForLabel(step, timeout: 10) { $0 == "White resigned" }, "shows resignation end step")
        let board3D = element("board3D")
        XCTAssertTrue(board3D.waitForExistence(timeout: 12), "review 3D board appears")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "board3D").count, 1,
                       "exactly one 3D board is mounted")

        let close = app.buttons["reviewClose"].firstMatch
        close.tap()
        XCTAssertTrue(resultTitle.waitForExistence(timeout: 8), "returns to result title")
        XCTAssertTrue(app.buttons["resultHome"].firstMatch.waitForExistence(timeout: 8), "result Home button visible")
        XCTAssertTrue(waitUntilGone(board3D), "review 3D board is unmounted on close")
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

        let close = app.buttons["reviewClose"].firstMatch
        close.tap()
        XCTAssertTrue(waitUntilGone(card), "closing dismisses unavailable card")
    }
}
