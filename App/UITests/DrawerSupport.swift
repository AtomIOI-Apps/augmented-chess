import XCTest

/// The drawer behind the button at the top right, the only way between the main screens.
extension XCTestCase {
    private func whenHittable(_ element: XCUIElement, line: UInt) -> XCUIElement {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(element) appears", line: line)
        let deadline = Date().addingTimeInterval(5)
        while !element.isHittable && Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
        XCTAssertTrue(element.isHittable, "\(element) can be tapped", line: line)
        return element
    }

    func openDrawer(_ app: XCUIApplication, line: UInt = #line) {
        whenHittable(app.buttons["menuButton"].firstMatch, line: line).tap()
        _ = whenHittable(app.buttons["menu-play"].firstMatch, line: line)
        // It is still sliding in.
        Thread.sleep(forTimeInterval: 0.6)
    }

    func waitForDrawerToClose(_ app: XCUIApplication, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: app.buttons["menu-play"].firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 8), .completed, "the drawer closes", line: line)
    }

    /// `screen` is an `AppTab`: play, augments, history, profile or settings.
    func goTo(_ screen: String, _ app: XCUIApplication, line: UInt = #line) {
        openDrawer(app, line: line)
        whenHittable(app.buttons["menu-\(screen)"].firstMatch, line: line).tap()
        waitForDrawerToClose(app, line: line)
    }
}

final class DrawerUITests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testDrawerReachesEveryScreen() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()
        let play = app.buttons["playButton"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 1)
        shot(app, "130-start")

        // The start panel rests at the bottom and leaves the gate free, and nothing is left of the old bar
        // or the gear.
        let picker = app.buttons["seg-Bot"].firstMatch.frame
        XCTAssertGreaterThan(picker.minY, app.frame.height * 0.7, "the start panel leaves the gate free")
        XCTAssertGreaterThan(play.frame.maxY, app.frame.height * 0.9, "and rests at the bottom")
        XCTAssertFalse(app.tabBars.firstMatch.exists, "no bottom bar")
        XCTAssertFalse(app.buttons["settingsButton"].exists, "no gear")

        // The picture is the only button there, where a right thumb is.
        XCTAssertGreaterThan(app.buttons["menuButton"].firstMatch.frame.minX, app.frame.width * 0.75)
        XCTAssertFalse(app.buttons["profileButton"].exists)

        openDrawer(app)
        shot(app, "131-drawer")
        XCTAssertGreaterThan(app.buttons["menu-play"].firstMatch.frame.minX, app.frame.width * 0.15, "it opens on the right")
        XCTAssertTrue(app.buttons["menu-play"].isSelected)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()
        waitForDrawerToClose(app)
        XCTAssertTrue(play.isHittable, "a tap beside the drawer closes it")

        openDrawer(app)
        app.buttons["menu-history"].firstMatch.swipeRight()
        waitForDrawerToClose(app)
        XCTAssertTrue(play.isHittable, "a swipe closes the drawer and picks nothing")

        for (screen, element) in [
            ("augments", app.descendants(matching: .any)["augmentsTitle"].firstMatch),
            ("history", app.buttons["seg-All"].firstMatch),
            ("profile", app.textFields["username"].firstMatch),
            ("settings", app.staticTexts["Confirm before moving"].firstMatch),
        ] {
            goTo(screen, app)
            XCTAssertTrue(element.waitForExistence(timeout: 8), "\(screen) shows")
            XCTAssertFalse(app.tabBars.firstMatch.exists, "no bottom bar on \(screen)")
            Thread.sleep(forTimeInterval: 0.8)
            shot(app, "132-\(screen)")
        }
        goTo("play", app)
        XCTAssertTrue(play.waitForExistence(timeout: 5) && play.isHittable)
        openDrawer(app)
        app.buttons["menuPlayer"].firstMatch.tap()
        waitForDrawerToClose(app)
        XCTAssertTrue(app.buttons["menuButton"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(play.waitForNonExistence(timeout: 5) || !play.isHittable, "the player in the drawer opens the profile")
    }
}
