import XCTest

/// Screenshot tour of every screen in the build, on sample data (`-demo`).
final class AugmentedChessUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// Switches tabs and verifies it worked. The iOS 26 tab bar sometimes ignores synthesized
    /// taps, so try a normal tap, then a coordinate tap, then a short press, and finally
    /// relaunch straight into the tab (`-startTab`).
    private func tapTab(_ name: String, rawValue: String) {
        let button = app.tabBars.buttons[name].firstMatch
        _ = button.waitForExistence(timeout: 3)
        let attempts: [(String, () -> Void)] = [
            ("tap", { button.tap() }),
            ("coordinate", { button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap() }),
            ("press", { button.press(forDuration: 0.2) }),
        ]
        for (how, action) in attempts {
            if button.exists { action() }
            if button.waitForExistence(timeout: 1), waitSelected(button) {
                print("tab \(name): switched via \(how)")
                return
            }
        }
        print("tab \(name): relaunching with -startTab \(rawValue)")
        app.terminate()
        app.launchArguments = ["-demo", "-startTab", rawValue]
        app.launch()
        _ = app.tabBars.buttons[name].waitForExistence(timeout: 10)
    }

    private func waitSelected(_ element: XCUIElement) -> Bool {
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            if element.isSelected { return true }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return element.isSelected
    }

    private func settle(_ seconds: TimeInterval = 1.2) { Thread.sleep(forTimeInterval: seconds) }

    func testScreenshotTour() {
        let playRanked = app.buttons["playRanked"]
        XCTAssertTrue(playRanked.waitForExistence(timeout: 15), "Play tab should show")
        settle(1.5)
        shot("01-play")

        tapTab("Augments", rawValue: "augments")
        XCTAssertTrue(app.descendants(matching: .any)["augmentsTitle"].waitForExistence(timeout: 5))
        settle()
        shot("02-augments")
        app.buttons["tier-Gold"].tap()
        settle()
        shot("03-augments-gold")
        app.buttons["tier-All"].tap()
        settle(0.6)

        let card = app.buttons["card-ricochetBishops"].firstMatch
        if card.waitForExistence(timeout: 3) { card.tap() } else { app.descendants(matching: .any)["card-ricochetBishops"].firstMatch.tap() }
        XCTAssertTrue(app.staticTexts["detailTitle"].waitForExistence(timeout: 5), "Augment sheet should open")
        settle(1.6)
        shot("04-augment-detail")
        let close = app.buttons["closeSheet"]
        if close.exists { close.tap() } else { app.swipeDown() }
        settle(0.8)

        tapTab("History", rawValue: "history")
        settle(1.6)
        shot("05-history")

        tapTab("Profile", rawValue: "profile")
        settle(1.6)
        shot("06-profile")
        app.swipeUp()
        settle()
        shot("07-profile-scrolled")
        app.swipeDown()
        settle(0.6)

        let gear = app.buttons["profileSettings"]
        if gear.waitForExistence(timeout: 3) {
            gear.tap()
            settle(1.2)
            shot("08-settings")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            settle(0.8)
        }

        tapTab("Play", rawValue: "play")
        XCTAssertTrue(playRanked.waitForExistence(timeout: 5))
        playRanked.tap()
        XCTAssertTrue(app.staticTexts["searching"].waitForExistence(timeout: 5), "Ranked search should start")
        settle(1.4)
        shot("09-lobby-searching")
        XCTAssertTrue(app.staticTexts["opponentFound"].waitForExistence(timeout: 8), "Opponent should be found")
        settle(1.0)
        shot("10-opponent-found")

        app.buttons["seg-Casual"].tap()
        settle(1.4)
        shot("11-casual")
        app.buttons["seg-Friend Duel"].tap()
        settle(1.2)
        shot("12-friend-duel")
    }
}

/// Fast targeted smoke test for branch slices (run via -only-testing:AugmentedChessUITests/LobbySmokeUITests).
final class LobbySmokeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testLobbySmoke() {
        let playRanked = app.buttons["playRanked"]
        XCTAssertTrue(playRanked.waitForExistence(timeout: 15), "Play tab should show")
        Thread.sleep(forTimeInterval: 0.8)
        shot("01-play")

        playRanked.tap()
        XCTAssertTrue(app.staticTexts["searching"].waitForExistence(timeout: 5), "Ranked search should start")
        Thread.sleep(forTimeInterval: 0.8)
        shot("09-lobby-searching")

        app.buttons["seg-Casual"].tap()
        Thread.sleep(forTimeInterval: 0.8)
        shot("11-casual")

        app.buttons["seg-Friend Duel"].tap()
        Thread.sleep(forTimeInterval: 0.8)
        shot("12-friend-duel")
    }
}
