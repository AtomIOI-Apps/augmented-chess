import XCTest

/// The top bar, the menu and the actions of a match, with pictures of each.
final class MatchMenuUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
    }

    private func open(_ options: String...) {
        app.launchArguments = ["-demo", "-uiTestMatch"] + options
        app.launch()
        let ready = app.staticTexts["uiTestBoardReady"].firstMatch
        let playable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label == 'ready'"), object: ready)
        XCTAssertEqual(XCTWaiter.wait(for: [playable], timeout: 25), .completed, "the match is playable")
        Thread.sleep(forTimeInterval: 0.8)
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func waitForLabel(_ id: String, _ label: String, line: UInt = #line) {
        let item = element(id)
        let met = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label == %@", label), object: item)
        XCTAssertEqual(XCTWaiter.wait(for: [met], timeout: 15), .completed,
                       "\(id) is \(item.exists ? item.label : "missing"), not \(label)", line: line)
    }

    func testMenuWithCards() {
        open("-uiTestCards", "hud")
        for slot in 0..<3 {
            let card = app.buttons["ownCard-\(slot)"].firstMatch
            XCTAssertTrue(card.isHittable, "card \(slot) is in view during the match")
            XCTAssertLessThanOrEqual(card.frame.maxY, element("matchMenu").frame.minY)
        }
        waitForLabel("turnStatus", "Your turn")
        shot("15g1-own-turn")

        openMatchMenu(app)
        for slot in 0..<3 { XCTAssertTrue(element("augmentSlot-\(slot)").exists, "row \(slot)") }
        shot("15g1-menu-three-cards")
        element("augmentSlot-0").tap()
        XCTAssertTrue(element("augmentRules").waitForExistence(timeout: 5), "a tap shows the rules")
        Thread.sleep(forTimeInterval: 0.6)
        shot("15g1-menu-rules")
        closeMatchMenu(app)
        app.buttons["ownCard-1"].firstMatch.tap()
        XCTAssertTrue(element("augmentRules").waitForExistence(timeout: 8), "a card in the match opens its rules")
        Thread.sleep(forTimeInterval: 0.6)
        shot("15g1-card-rules")
        app.buttons["boardView2D"].firstMatch.tap()
        XCTAssertTrue(element("board2D").waitForExistence(timeout: 8), "2D board")
        Thread.sleep(forTimeInterval: 0.8)
        shot("15g1-flat")
        matchMenu(app, "boardView3D")
        XCTAssertTrue(element("board3D").waitForExistence(timeout: 8), "3D board")
    }

    func testEveryWayOutOfTheMenu() {
        open("-uiTestDuel")
        matchMenu(app, "menuBoardSettings")
        XCTAssertTrue(app.navigationBars["Board Settings"].waitForExistence(timeout: 8), "opens once the menu has closed")
        shot("15g1-board-settings")
        app.buttons["Done"].firstMatch.tap()

        matchMenu(app, "menuOfferDraw")
        XCTAssertTrue(app.buttons["Accept Draw"].firstMatch.waitForExistence(timeout: 8), "Offer draw asks")
        shot("15g1-offer-draw")
        app.buttons["Decline"].firstMatch.tap()

        matchMenu(app, "menuResign")
        XCTAssertTrue(app.buttons["Resign Match"].firstMatch.waitForExistence(timeout: 8), "Resign asks")
        shot("15g1-resign")
        app.buttons["Cancel"].firstMatch.tap()

        matchMenu(app, "matchClose")
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element("matchMenu"))
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 8), .completed, "Leave closes the match at once")
    }

    func testFullestTopBar() {
        open("-uiTestLongNames")
        waitForLabel("turnStatus", "Maximiliana's turn, White")
        shot("15g1-long-names-1h")
        let screen = app.frame, bar = element("hudTop").frame
        XCTAssertTrue(screen.contains(bar), "\(bar) in \(screen)")
        XCTAssertLessThanOrEqual(element("playerTop").frame.maxX, element("playerBottom").frame.minX)
    }

    func testMenuAtTheLargestText() {
        open("-uiTestCards", "hud", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL")
        openMatchMenu(app)
        shot("15g1-menu-large-text")
    }
}
