import XCTest

/// Classic chess, picked on the start screen: no draft, no cards, for a bot and for a friend online.
final class ClassicChessUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func launch(_ arguments: [String] = []) {
        app.launchArguments = ["-demo"] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["seg-Classic Chess"].firstMatch.waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 1)
    }

    private func appears(_ element: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 20), "\(element)", line: line)
    }

    func testABotMatchWithoutAugments() {
        launch()
        shot("classic-01-augmented")
        app.buttons["seg-Classic Chess"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.6)
        let card = app.buttons["modeCard"].firstMatch
        XCTAssertTrue(card.label.contains("Classic Chess"), card.label)
        shot("classic-02-chosen")

        card.tap()
        appears(app.buttons["sheetPlay"])
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertFalse(app.staticTexts["Draft Style"].exists, "there is nothing to draft")
        shot("classic-03-setup")
        app.buttons["sheetPlay"].tap()

        appears(app.buttons["matchMenu"])
        Thread.sleep(forTimeInterval: 4)
        XCTAssertFalse(app.otherElements["draftOverlay"].exists, "no draft at the start")
        shot("classic-04-match")
        openMatchMenu(app)
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertFalse(app.staticTexts["Your augments"].exists)
        shot("classic-05-menu")
    }

    func testAFriendOnlineWithoutAugments() {
        launch(["-uiTestOnline"])
        app.buttons["seg-Classic Chess"].firstMatch.tap()
        app.buttons["seg-Friend Duel"].firstMatch.tap()
        appears(app.buttons["seg-Online"])
        app.buttons["seg-Online"].tap()
        appears(app.buttons["createGame"])
        Thread.sleep(forTimeInterval: 0.6)
        shot("classic-10-friend")
        app.buttons["createGame"].tap()
        appears(app.buttons["createOnline"])
        Thread.sleep(forTimeInterval: 0.6)
        shot("classic-11-create")
        app.buttons["createOnline"].tap()
        appears(app.staticTexts["friendJoined"])
        XCTAssertTrue(app.staticTexts["friendJoined"].label.localizedCaseInsensitiveContains("Classic Chess"))
        shot("classic-12-joined")
        appears(app.buttons["matchMenu"])
        Thread.sleep(forTimeInterval: 4)
        XCTAssertFalse(app.otherElements["draftOverlay"].exists)
        shot("classic-13-online-match")
    }
}
