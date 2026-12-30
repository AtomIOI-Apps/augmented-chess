import XCTest

/// Swipes to the left and right: the modes on the start screen, the tiers of the library and its open cards.
final class SwipeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ arguments: [String] = []) {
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

    /// A finger at `y` (of the screen) that moves sideways by `dx` (of the screen's width).
    private func swipe(_ dx: CGFloat, y: CGFloat, slowly: Bool = false) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5 - dx / 2, dy: y))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5 + dx / 2, dy: y))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: slowly ? .slow : .default,
                   thenHoldForDuration: slowly ? 0.3 : 0)
    }

    func testSwipingTheModeCards() {
        launch()
        let casual = app.buttons["seg-Casual"].firstMatch, duel = app.buttons["seg-Friend Duel"].firstMatch
        XCTAssertTrue(casual.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 1)
        casual.tap()
        XCTAssertTrue(wait { casual.isSelected })
        let card = app.buttons["modeCard"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let y = card.frame.midY / app.frame.height, top = casual.frame.minY
        shot("swipe-01-casual")

        swipe(-0.6, y: y)
        XCTAssertTrue(wait { duel.isSelected }, "a swipe to the left shows Friend Duel")
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertFalse(app.buttons["sheetPlay"].exists, "a swipe does not open the setup")
        XCTAssertTrue(app.buttons["seg-Same phone"].exists || app.buttons["modeCard"].exists)
        shot("swipe-02-duel")
        if app.buttons["playButton"].exists {
            XCTAssertEqual(casual.frame.minY, top, accuracy: 1, "the switch stays where it is")
        }

        swipe(0.6, y: y)
        XCTAssertTrue(wait { casual.isSelected }, "a swipe to the right goes back")
        swipe(0.6, y: y)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(casual.isSelected, "there is nothing before Casual")

        swipe(-0.15, y: y, slowly: true)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(casual.isSelected, "a short pull falls back")
        XCTAssertTrue(app.buttons["playButton"].label.contains("Play"))
    }

    func testSwipingTheTiers() {
        launch(["-startTab", "augments"])
        func tier(_ name: String) -> XCUIElement { app.buttons["tier-\(name)"].firstMatch }
        XCTAssertTrue(tier("All").waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 1)
        shot("swipe-10-all")
        for name in ["Silver", "Gold", "Prismatic"] {
            swipe(-0.6, y: 0.6)
            XCTAssertTrue(wait { tier(name).isSelected }, "a swipe to the left shows \(name)")
            Thread.sleep(forTimeInterval: 0.7)
            XCTAssertFalse(app.staticTexts["detailTitle"].exists, "a swipe opens no card")
            shot("swipe-11-\(name)")
        }
        swipe(-0.6, y: 0.6)
        Thread.sleep(forTimeInterval: 0.7)
        XCTAssertTrue(tier("Prismatic").isSelected, "there is nothing after Prismatic")
        swipe(0.6, y: 0.6)
        XCTAssertTrue(wait { tier("Gold").isSelected }, "a swipe to the right goes back")
        tier("All").tap()
        XCTAssertTrue(wait { tier("All").isSelected }, "a tap goes to any tier")
        Thread.sleep(forTimeInterval: 0.7)

        // From far down the list the next tier starts at its top.
        app.swipeUp()
        app.swipeUp()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(tier("All").isHittable, "the list scrolls")
        shot("swipe-12-scrolled")
        swipe(-0.6, y: 0.6)
        let first = app.buttons["card-forwardMarch"].firstMatch
        // The menu button stands 12 pt below the top of the list, the first card 14 pt.
        let top = app.buttons["menuButton"].firstMatch.frame.minY + 2
        XCTAssertTrue(wait { first.exists && first.frame.minY >= 0 && first.frame.minY < 200 },
                      "Silver starts with its first card, not in the middle")
        Thread.sleep(forTimeInterval: 0.7)
        shot("swipe-13-from-below")
        XCTAssertEqual(first.frame.minY, top, accuracy: 3, "it rests where it came in, clear of the fade")
    }

    func testSwipingTheOpenCards() {
        launch(["-startTab", "augments"])
        let gold = app.buttons["tier-Gold"].firstMatch
        XCTAssertTrue(gold.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 1)
        gold.tap()
        Thread.sleep(forTimeInterval: 1)
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'card-'"))
        cards.element(boundBy: 0).tap()
        let title = app.staticTexts["detailTitle"].firstMatch
        let counter = app.descendants(matching: .any)["detailCounter"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertTrue(counter.label.hasPrefix("Card 1 of "), counter.label)
        let first = title.label
        Thread.sleep(forTimeInterval: 2)
        shot("swipe-20-card-1")

        swipe(-0.7, y: 0.4)
        XCTAssertTrue(wait { counter.label.hasPrefix("Card 2 of ") }, "a swipe to the left shows the next card")
        XCTAssertTrue(wait { title.exists && title.label != first })
        Thread.sleep(forTimeInterval: 2.5)
        shot("swipe-21-card-2")
        let part = app.staticTexts["loop.title"].firstMatch
        let shown = part.label
        XCTAssertTrue(wait(40) { part.label != shown }, "the player of the second card plays")

        swipe(0.7, y: 0.4)
        XCTAssertTrue(wait { counter.label.hasPrefix("Card 1 of ") && title.label == first }, "a swipe to the right goes back")
        app.buttons["closeSheet"].firstMatch.tap()
        XCTAssertTrue(wait { !title.exists }, "the page closes")
    }
}
