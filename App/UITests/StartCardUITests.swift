import XCTest

/// The start card: everything about the next game in one place.
final class StartCardUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ arguments: [String] = []) {
        app.launchArguments = ["-demo", "-uiTestOnline"] + arguments
        app.launch()
        XCTAssertTrue(seat("Local").waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 1)
    }

    private func seat(_ title: String) -> XCUIElement { app.buttons["seg-\(title)"].firstMatch }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// At rest the arch and the gate are in view; the card grows only when it is touched.
    func testTheCardStartsSmall() {
        launch()
        let small = seat("Local").frame
        XCTAssertTrue(seat("Online").exists)
        XCTAssertFalse(option("game", app).exists, "no options at rest")
        XCTAssertFalse(app.buttons["playButton"].exists, "and nothing to start")
        XCTAssertEqual(small.midY, app.frame.height * 5 / 6, accuracy: 4, "in the middle of the lowest third")
        shot("start-00-small")

        seat("Local").tap()
        XCTAssertTrue(option("game", app).waitForExistence(timeout: 5), "a touch opens the card")
        Thread.sleep(forTimeInterval: 0.8)
        shot("start-00-open")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        XCTAssertTrue(option("game", app).waitForNonExistence(timeout: 5), "a tap on the garden closes it")
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(seat("Local").frame.minY, small.minY, accuracy: 1)

        seat("Online").tap()
        XCTAssertTrue(app.buttons["createGame"].waitForExistence(timeout: 5), "straight to an online game")
        Thread.sleep(forTimeInterval: 0.8)
        app.buttons["startLess"].firstMatch.tap()
        XCTAssertTrue(option("game", app).waitForNonExistence(timeout: 5), "the handle closes it")
    }

    func testEveryOptionIsOnTheCard() {
        launch()
        openLocal(app)
        let top = seat("Local").frame.minY
        for (id, values) in [("game", ["Classic Chess", "Augmented"]), ("draft", ["Classic Ladder", "Silver Rush"]),
                             ("time", ["1+0 Bullet", "Untimed", "15+10 Rapid"]),
                             ("side", ["White side", "Random side", "Black side"])] {
            for value in values {
                turnOption(id, to: value, app)
                Thread.sleep(forTimeInterval: 0.4)
                shot("start-01-\(id)-\(value)")
            }
        }
        // A flick goes back or forward.
        let time = option("time", app)
        let from = time.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 40, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.1)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(optionValue("time", app), "10+0 Rapid", "a flick to the right goes back")
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: -40, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.1)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(optionValue("time", app), "15+10 Rapid", "a flick to the left goes on")

        turnOption("game", to: "Classic Chess", app)
        XCTAssertTrue(option("draft", app).waitForNonExistence(timeout: 3), "there is nothing to draft")

        seat(Self.player).tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(optionValue("game", app), "Classic Chess", "one choice for bots and friends")
        XCTAssertFalse(option("side", app).exists)
        turnOption("turnBoard", to: "Board stays", app)
        shot("start-02-same-phone")
        XCTAssertEqual(seat("Local").frame.minY, top, accuracy: 1, "the card stays where it is")

        seat("Online").tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.buttons["createGame"].exists && app.buttons["joinWithCode"].isHittable)
        turnOption("time", to: "10+0 Rapid", app)
        shot("start-03-online")
        seat("Local").tap()
        XCTAssertTrue(seat(Self.player).waitForExistence(timeout: 5))
        XCTAssertTrue(seat(Self.player).isSelected, "the last opponent is remembered")
        seat("Online").tap()
        Thread.sleep(forTimeInterval: 1)
        app.buttons["createGame"].tap()
        XCTAssertTrue(app.staticTexts["onlineGame"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["onlineGame"].label, "Classic Chess · 10+0 Rapid")
        shot("start-04-create")
    }

    func testNamesOnOnePhone() {
        launch()
        openLocal(app, Self.player)
        let black = app.textFields["blackName"].firstMatch
        XCTAssertTrue(black.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        black.tap()
        black.typeText("Mia")
        Thread.sleep(forTimeInterval: 0.6)
        shot("start-10-typing")
        XCTAssertTrue(black.isHittable, "the keyboard does not cover the name")
        black.typeText("\n")
        // The card comes down with the keyboard, then the options come back.
        XCTAssertTrue(option("game", app).waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        app.buttons["swapSides"].tap()
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(app.textFields["whiteName"].firstMatch.value as? String, "Mia")
        shot("start-11-swapped")
        app.buttons["playButton"].tap()
        XCTAssertTrue(app.buttons["matchMenu"].firstMatch.waitForExistence(timeout: 30))
    }
}
