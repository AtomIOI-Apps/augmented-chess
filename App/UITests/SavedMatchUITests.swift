import XCTest

/// A local match is on the board again after the app was killed, and on the Play tab after it was left.
/// `-uiTestSavedMatch` keeps it in a file of its own, so the player's match is never touched.
final class SavedMatchUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    // MARK: Helpers

    private func launch(_ arguments: String...) {
        app.launchArguments = ["-demo", "-uiTestSavedMatch"] + (flat ? ["-uiTestFlat"] : []) + arguments
        app.launch()
    }

    /// The top-down board instead of the 3D one.
    private var flat = false

    /// Nothing gets a chance to save: the process is killed.
    private func relaunch() {
        app.terminate()
        launch()
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func wait(_ timeout: TimeInterval, _ what: String, line: UInt = #line, until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if done() { return }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date() < deadline
        shot("failed-line-\(line)")
        XCTFail(what, line: line)
    }

    private func tap(_ id: String, line: UInt = #line) {
        let button = app.buttons[id].firstMatch
        wait(15, "\(id) can be tapped", line: line) { button.exists && button.isHittable }
        button.tap()
    }

    private var position: String {
        let probe = app.staticTexts["uiTestPosition"].firstMatch
        return probe.exists ? probe.label : ""
    }

    /// Casual as White with cards, up to the first draft.
    private func startMatch() {
        tap("seg-Casual")
        Thread.sleep(forTimeInterval: 2)   // the piece models load at launch
        tap("modeCard")
        XCTAssertTrue(app.buttons["sheetPlay"].waitForExistence(timeout: 5), "setup sheet")
        let seat = app.buttons["seg-White"].firstMatch
        for _ in 0..<3 where !seat.isHittable { app.swipeUp() }
        seat.tap()
        tap("sheetPlay")
        waitForDraft()
    }

    private func waitForDraft(line: UInt = #line) {
        let card = app.buttons["draftCard-0"].firstMatch
        // Over the flat board XCTest calls a card in plain sight not hittable; `pickCard` sends a real touch.
        wait(30, "the draft is open", line: line) {
            card.exists && (flat || card.isHittable) && !element("matchIntro").exists
        }
        Thread.sleep(forTimeInterval: 1.2)
    }

    private var offers: [String] { (0..<3).map { app.buttons["draftCard-\($0)"].firstMatch.label } }

    private func tapSquare(_ file: Int, _ rank: Int) {
        if flat {
            let square = CGVector(dx: (Double(file) + 0.5) / 8, dy: (Double(7 - rank) + 0.5) / 8)
            return element("board2D").coordinate(withNormalizedOffset: square).tap()
        }
        let board = element("board3D")
        board.coordinate(withNormalizedOffset: normalizedBoardPoint(file: file, rank: rank, in: board.frame)).tap()
    }

    private func pickCard() {
        let card = app.buttons["draftCard-0"].firstMatch
        if flat {
            card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        } else {
            card.tap()
        }
    }

    /// Picks a card, plays e4 and waits for the bot. Returns the position.
    private func playOneTurn() -> String {
        pickCard()
        // Well before the draft's own 30 seconds are over: the touch must have picked the card.
        wait(flat ? 10 : 20, "the draft closes") { !element("draftOverlay").exists }
        Thread.sleep(forTimeInterval: 2)
        let start = position
        tapSquare(4, 1)
        Thread.sleep(forTimeInterval: 0.6)
        tapSquare(4, 3)
        wait(30, "both sides have moved") { position != start && position.contains(" w ") }
        return position
    }

    private func assertBoard(_ expected: String, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(20)
        while position.isEmpty, Date() < deadline {
            XCTAssertFalse(element("matchIntro").exists, "no card before a match that goes on", line: line)
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTAssertFalse(element("matchIntro").exists, "no card before a match that goes on", line: line)
        XCTAssertEqual(position, expected, line: line)
        wait(10, "the board can be used", line: line) { app.buttons["matchMenu"].firstMatch.isHittable }
    }

    private func assertAsks(_ text: String, line: UInt = #line) {
        let alert = app.alerts["Start a new match?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "asks first", line: line)
        XCTAssertTrue(alert.staticTexts[text].exists, alert.debugDescription, line: line)
    }

    // MARK: Tests

    func testKilledMatchIsBackOnTheBoard() {
        launch("-uiTestSavedMatchReset")
        startMatch()
        let before = playOneTurn()
        relaunch()
        assertBoard(before)
        shot("150-board-after-relaunch")
        // It goes on: White moves again.
        Thread.sleep(forTimeInterval: 1)
        tapSquare(3, 1)
        Thread.sleep(forTimeInterval: 0.6)
        tapSquare(3, 2)
        wait(10, "the next move is played") { position != before }
    }

    func testKilledMatchIsBackOnTheFlatBoard() {
        flat = true
        launch("-uiTestSavedMatchReset")
        startMatch()
        let before = playOneTurn()
        relaunch()
        assertBoard(before)
        XCTAssertTrue(element("board2D").exists, "the top-down board")
        XCTAssertFalse(element("board3D").exists)
        shot("155-flat-board-after-relaunch")
        Thread.sleep(forTimeInterval: 1)
        tapSquare(3, 1)
        Thread.sleep(forTimeInterval: 0.6)
        tapSquare(3, 2)
        wait(10, "the next move is played") { position != before }
    }

    func testKilledDraftHasTheSameOffers() {
        launch("-uiTestSavedMatchReset")
        startMatch()
        let first = offers
        tap("draftReroll-1")
        wait(5, "another card") { offers != first }
        Thread.sleep(forTimeInterval: 1)
        let before = offers
        relaunch()
        waitForDraft()
        shot("151-draft-after-relaunch")
        XCTAssertEqual(offers, before)
        XCTAssertTrue(app.buttons["draftReroll-0"].firstMatch.exists, "the other cards still have theirs")
        XCTAssertFalse(app.buttons["draftReroll-1"].firstMatch.exists, "a used reroll stays used")
    }

    func testLeftMatchWaitsOnPlay() {
        launch("-uiTestSavedMatchReset")
        startMatch()
        let before = playOneTurn()
        matchMenu(app, "matchClose")
        XCTAssertTrue(element("continueMatchCard").waitForExistence(timeout: 5), "the match waits")
        wait(5, "the hub is back") { app.buttons["playButton"].isHittable }
        Thread.sleep(forTimeInterval: 0.6)
        shot("152-continue-card")

        // It was left, so a new launch opens on Play.
        relaunch()
        XCTAssertTrue(app.buttons["continueMatch"].waitForExistence(timeout: 15))
        tap("continueMatch")
        assertBoard(before)

        matchMenu(app, "matchClose")
        wait(5, "the hub is back") { app.buttons["playButton"].isHittable }
        tap("playButton")
        let name = element("continueMatchCard").label
        XCTAssertTrue(name.contains("Match vs"), name)
        XCTAssertTrue(app.alerts["Start a new match?"].waitForExistence(timeout: 5), "asks first")
        Thread.sleep(forTimeInterval: 0.5)
        shot("153-replace-casual")
        let dropped = app.alerts.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'will be dropped.'"))
        XCTAssertEqual(dropped.count, 1)
        app.alerts.buttons["Cancel"].firstMatch.tap()
        tap("playButton")
        app.alerts.buttons["Continue match"].firstMatch.tap()
        assertBoard(before)

        matchMenu(app, "matchClose")
        wait(5, "the hub is back") { app.buttons["playButton"].isHittable }
        tap("playButton")
        app.alerts.buttons["Start new"].firstMatch.tap()
        waitForDraft()
        XCTAssertNotEqual(position, before, "a new match")
    }

    func testReplacingARankedMatchSaysThatItIsLost() {
        launch("-uiTestSavedMatchReset", "-uiTestSavedMatchRanked")
        XCTAssertTrue(app.buttons["continueMatch"].waitForExistence(timeout: 15))
        tap("playButton")
        assertAsks("Your match vs Elena will count as a resignation.")
        Thread.sleep(forTimeInterval: 0.5)
        shot("154-replace-ranked")
        app.alerts.buttons["Start new"].firstMatch.tap()
        wait(20, "the new match opens") { app.buttons["matchMenu"].firstMatch.exists }
    }
}
