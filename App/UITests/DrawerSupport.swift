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

        // The start panel stands in the bottom third (it is a little taller than that on a small phone),
        // and nothing is left of the old bar or the gear.
        let picker = app.buttons["seg-Casual"].firstMatch.frame
        let middle = (picker.minY + play.frame.maxY) / 2 / app.frame.height
        XCTAssertEqual(middle, 5.0 / 6, accuracy: 0.07, "the start panel is in the bottom third")
        XCTAssertFalse(app.tabBars.firstMatch.exists, "no bottom bar")
        XCTAssertFalse(app.buttons["settingsButton"].exists, "no gear")

        // Both buttons are where a right thumb is.
        let menu = app.buttons["menuButton"].firstMatch, profile = app.buttons["profileButton"].firstMatch
        XCTAssertGreaterThan(menu.frame.minX, app.frame.width * 0.75)
        XCTAssertGreaterThan(profile.frame.minX, app.frame.width / 2)
        XCTAssertLessThanOrEqual(profile.frame.maxX, menu.frame.minX, "the buttons do not overlap")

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
            ("profile", app.buttons["profileSettings"].firstMatch),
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
        profile.tap()
        XCTAssertTrue(app.buttons["menuButton"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(play.waitForNonExistence(timeout: 5) || !play.isHittable, "the picture opens the profile")
    }
}
