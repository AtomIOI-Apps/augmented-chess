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

    private func tapTab(_ name: String) {
        let inBar = app.tabBars.buttons[name]
        if inBar.waitForExistence(timeout: 2) { inBar.tap() } else { app.buttons[name].firstMatch.tap() }
    }

    private func settle(_ seconds: TimeInterval = 1.2) { Thread.sleep(forTimeInterval: seconds) }

    func testScreenshotTour() {
        let playRanked = app.buttons["playRanked"]
        XCTAssertTrue(playRanked.waitForExistence(timeout: 15), "Play tab should show")
        settle(1.5)
        shot("01-play")

        tapTab("Augments")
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

        tapTab("History")
        settle(1.6)
        shot("05-history")

        tapTab("Profile")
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

        tapTab("Play")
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
