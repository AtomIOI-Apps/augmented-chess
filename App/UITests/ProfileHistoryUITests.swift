import XCTest

/// The profile (username and picture) and the numbers and filters of the history.
final class ProfileHistoryUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ arguments: [String]) {
        app.launchArguments = ["-demo"] + arguments
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func wait(_ seconds: TimeInterval = 6, until done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !done() {
            guard Date() < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return true
    }

    private func swipe(_ dx: CGFloat, y: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5 - dx / 2, dy: y))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5 + dx / 2, dy: y)))
    }

    func testUsernameAndPicture() {
        launch(["-startTab", "profile", "-uiTestPhoto"])
        let field = app.textFields["username"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        XCTAssertEqual(field.value as? String, "Rowan")
        Thread.sleep(forTimeInterval: 1)
        shot("140-profile")

        func erase() {
            // At the right end, so that the caret stands behind the whole name.
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 24))
        }
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        shot("141-profile-typing")
        field.typeText(" the Bold and Brave\n")
        XCTAssertTrue(wait { (field.value as? String)?.count == 18 }, "a name has at most 18 characters")
        erase()
        field.typeText("\n")
        XCTAssertTrue(wait { (field.value as? String)?.hasPrefix("Rowan the") == true }, "an empty name goes back to the old one")
        erase()
        field.typeText("Robin\n")
        XCTAssertTrue(wait { !self.app.keyboards.firstMatch.exists })

        let picture = app.descendants(matching: .any)["profilePicture"].firstMatch
        let queen = app.buttons["picture-queen"].firstMatch, photo = app.buttons["picture-photo"].firstMatch
        XCTAssertTrue(app.buttons["picture-pawnie"].firstMatch.isSelected, "Pawnie is the first picture")
        if !queen.isHittable { app.swipeUp() }
        queen.tap()
        XCTAssertTrue(wait { queen.isSelected && picture.label.contains("queen") })
        shot("142-profile-queen")
        photo.tap()
        XCTAssertTrue(wait { photo.isSelected && !queen.isSelected && picture.label.contains("your photo") })
        shot("143-profile-photo")

        // The same name and picture everywhere, and no name in Settings.
        openDrawer(app)
        XCTAssertTrue(app.buttons["menuPlayer"].firstMatch.label.contains("Robin"))
        shot("144-drawer-photo")
        app.buttons["menu-settings"].firstMatch.tap()
        waitForDrawerToClose(app)
        XCTAssertTrue(app.staticTexts["Confirm before moving"].firstMatch.waitForExistence(timeout: 8))
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["About & Licenses"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields.count, 0, "the name is set in the profile only")
        shot("145-settings-end")
        goTo("play", app)
        XCTAssertTrue(app.buttons["profileButton"].firstMatch.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 1)
        shot("146-start-photo")
    }

    func testStatsAndSwipingTheHistory() {
        launch(["-startTab", "history"])
        func filter(_ name: String) -> XCUIElement { app.buttons["seg-\(name)"].firstMatch }
        XCTAssertTrue(filter("All").waitForExistence(timeout: 15))
        let chosen = app.descendants(matching: .any)["chosenAugments"].firstMatch
        XCTAssertTrue(chosen.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        shot("150-history-all")

        for name in ["Casual", "Duel"] {
            swipe(-0.6, y: 0.6)
            XCTAssertTrue(wait { filter(name).isSelected }, "a swipe to the left shows \(name)")
            Thread.sleep(forTimeInterval: 0.8)
            XCTAssertTrue(filter(name).exists, "a swipe opens no match")
            shot("151-history-\(name)")
        }
        swipe(-0.6, y: 0.6)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(filter("Duel").isSelected, "there is nothing after Duel")
        swipe(0.6, y: 0.6)
        XCTAssertTrue(wait { filter("Casual").isSelected }, "a swipe to the right goes back")
        filter("All").tap()
        XCTAssertTrue(wait { filter("All").isSelected })
        Thread.sleep(forTimeInterval: 0.8)

        let all = app.buttons["allChosenAugments"].firstMatch
        XCTAssertTrue(all.exists)
        all.tap()
        XCTAssertTrue(wait { all.label == "Show fewer" })
        Thread.sleep(forTimeInterval: 0.6)
        shot("152-history-all-augments")
    }
}
