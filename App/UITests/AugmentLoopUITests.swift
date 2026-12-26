import XCTest

/// The looping player on a card's page. The film tests are meant for a run that films the screen; they are not
/// part of the default run: -only-testing:AugmentedChessUITests/AugmentLoopUITests.
final class AugmentLoopUITests: XCTestCase {
    private var app: XCUIApplication!

    /// In the order of the catalog, so the film only scrolls down.
    private static let cards = [
        "forwardMarch", "flankGuard", "sanctuaryTiles", "bountyHunter", "quickCastling", "twinStep", "sidestep",
        "crossover", "reinforcements", "knightlyMajesty", "ricochetBishops", "phantomCavalry", "heirApparent", "necromancersToll",
        "vanguardSwap", "ascendedMonarch", "sixfoldCheck", "recombobulator", "doubleTime", "shatteredBoard", "glassCannon",
    ]

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private var title: XCUIElement { app.staticTexts["loop.title"] }
    private var player: XCUIElement { app.descendants(matching: .any)["augmentLoop"].firstMatch }

    private func wait(_ seconds: TimeInterval, until done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !done() {
            guard Date() < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return true
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func openCatalog() {
        app.launchArguments = ["-demo", "-startTab", "augments"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["augmentsTitle"].waitForExistence(timeout: 20), "the catalog opens")
    }

    private func open(_ card: String) {
        let button = app.buttons["card-\(card)"].firstMatch
        let height = app.frame.height
        // The grid is lazy, and the tab bar covers its lower end.
        for _ in 0..<14 where !(button.exists && button.frame.midY < height - 150) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(button.exists, "no card \(card)")
        button.tap()
        XCTAssertTrue(app.staticTexts["detailTitle"].waitForExistence(timeout: 5), "the page of \(card) opens")
        XCTAssertTrue(player.waitForExistence(timeout: 5), "\(card) has a player")
    }

    private func close() {
        app.buttons["closeSheet"].tap()
        XCTAssertTrue(wait(5) { !app.staticTexts["detailTitle"].exists }, "the page closes")
    }

    func testPlayerLoopsHoldsAndCloses() {
        openCatalog()
        open("sanctuaryTiles")
        shot("loop-open")
        // Not the player's own frame: it counts the part of the board that is clipped away.
        XCTAssertLessThanOrEqual(title.frame.maxY, app.frame.maxY - 8, "the title is visible without scrolling")
        XCTAssertLessThanOrEqual(app.buttons["loop.all"].frame.maxY, app.frame.maxY - 8, "the chips are visible without scrolling")
        // The loop runs on while the test looks, so nothing here may depend on which part is up first.
        let first = title.label
        XCTAssertTrue(wait(40) { title.label != first }, "the title changes by itself")
        XCTAssertTrue(wait(90) { title.label == "Selected" }, "the first part comes around")
        shot("loop-all")

        app.buttons["loop.part.use"].tap()
        XCTAssertTrue(wait(5) { title.label == "Used" }, "the chip shows its part")
        let end = Date().addingTimeInterval(8)
        while Date() < end {
            XCTAssertEqual(title.label, "Used", "the chip holds its part")
            Thread.sleep(forTimeInterval: 0.4)
        }
        XCTAssertTrue(app.buttons["loop.part.use"].isSelected)
        shot("loop-held")

        app.buttons["loop.all"].tap()
        // That All starts from the beginning is checked in EffectLoopTests; a slow Mac can miss it here.
        XCTAssertTrue(wait(40) { title.label != "Used" }, "All releases the part")
        XCTAssertTrue(wait(90) { title.label == "Selected" }, "All goes through the other parts")
        XCTAssertTrue(wait(40) { title.label != "Selected" }, "All goes on by itself")
        close()
    }

    func testTheDraftHasNoPlayer() {
        app.launchArguments = ["-demo", "-uiTestMatch", "-uiTestDraft"]
        app.launch()
        let info = app.buttons["draftInfo-0"]
        XCTAssertTrue(info.waitForExistence(timeout: 25), "the draft offers cards")
        XCTAssertTrue(wait(8) { info.isHittable })
        info.tap()
        XCTAssertTrue(app.staticTexts["detailTitle"].waitForExistence(timeout: 5), "the page opens over the draft")
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertFalse(player.exists, "no second 3D board on top of a match")
    }

    // MARK: Film

    func testFilmFirstCards() { film(Self.cards[0..<7]) }
    func testFilmMiddleCards() { film(Self.cards[7..<14]) }
    func testFilmLastCards() { film(Self.cards[14..<21]) }

    private func film(_ cards: ArraySlice<String>) {
        openCatalog()
        for card in cards {
            open(card)
            let first = title.label
            XCTAssertTrue(wait(40) { title.label != first }, "\(card) plays")
            shot("loop-\(card)")
            XCTAssertTrue(wait(120) { title.label == first }, "\(card) comes around")
            close()
        }
    }
}
