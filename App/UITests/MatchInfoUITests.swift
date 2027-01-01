import XCTest

/// What a running match tells at a glance: the other player's cards, the turns until the next
/// draft, and the moves on the path of the match. With pictures of each on both boards.
final class MatchInfoUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
    }

    private func open(_ options: String...) {
        app.launchArguments = ["-demo", "-uiTestMatch"] + options
        app.launch()
        waitFor("uiTestBoardReady", "label == 'ready'", timeout: 30)
        Thread.sleep(forTimeInterval: 0.6)
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func waitFor(_ id: String, _ format: String, timeout: TimeInterval = 15, line: UInt = #line) {
        let item = element(id)
        let met = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND \(format)"), object: item)
        XCTAssertEqual(XCTWaiter.wait(for: [met], timeout: timeout), .completed,
                       "\(id): \(format), not \(item.exists ? item.label : "there")", line: line)
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// Bar, path, cards and board: nothing lies on anything else.
    private func assertClear(_ ids: [String], line: UInt = #line) {
        let frames = ids.filter { element($0).exists }.map { (id: $0, frame: element($0).frame) }
        for (index, one) in frames.enumerated() {
            XCTAssertTrue(app.frame.contains(one.frame), "\(one.id) is cut off", line: line)
            for other in frames[(index + 1)...] {
                XCTAssertFalse(one.frame.insetBy(dx: 0.5, dy: 0.5).intersects(other.frame), "\(one.id) lies on \(other.id)", line: line)
            }
        }
    }

    func testTheOtherPlayersCards() {
        open("-uiTestCards", "foe")
        let parts = ["hudTop", "foeCard-0", "foeCard-1", "foeCard-2", "ownCard-0", "matchMenu"]
        for id in parts.dropFirst().dropLast(2) { XCTAssertTrue(app.buttons[id].firstMatch.isHittable, "\(id) is in view") }
        assertClear(parts)
        shot("info-foe-cards-3d")
        app.buttons["foeCard-1"].firstMatch.tap()
        XCTAssertTrue(element("augmentRules").waitForExistence(timeout: 8), "a tap opens the rules")
        Thread.sleep(forTimeInterval: 0.6)
        shot("info-foe-card-rules")
        app.buttons["boardView2D"].firstMatch.tap()
        XCTAssertTrue(element("board2D").waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 0.8)
        assertClear(parts + ["board2D"])
        shot("info-foe-cards-2d")
    }

    /// A match with real drafts: chosen augments, moves, blank turns and the next augment on one path.
    func testThePathOfTheMatch() {
        open("-uiTestCards", "pick-swap")
        XCTAssertTrue(element("draftOverlay").waitForExistence(timeout: 15))
        pickCard(0, app)
        waitFor("path-draft-0", "label ENDSWITH 'chosen'")
        XCTAssertTrue(app.buttons["foeCard-0"].firstMatch.waitForExistence(timeout: 10), "the other player's pick")
        waitFor("path-draft-1", "label == 'Gold Augment in 7 turns'")
        assertNextAugmentInView()
        assertClear(["hudTop", "matchPath", "foeCard-0", "matchMenu"])
        Thread.sleep(forTimeInterval: 1)
        shot("path-1-after-the-draft")
        play("a2", "a3")
        waitFor("path-draft-1", "label == 'Gold Augment in 6 turns'", timeout: 25)
        Thread.sleep(forTimeInterval: 1.5)
        assertNextAugmentInView()
        shot("path-2-one-turn")
        play("b2", "b3")
        waitFor("path-draft-1", "label == 'Gold Augment in 5 turns'", timeout: 25)
        play("c3", "a2")
        waitFor("path-draft-1", "label == 'Gold Augment in 4 turns'", timeout: 25)
        Thread.sleep(forTimeInterval: 1.5)
        assertNextAugmentInView()
        shot("path-3-three-turns")

        app.buttons["matchPathOpen"].firstMatch.tap()
        XCTAssertTrue(app.buttons["movesDone"].firstMatch.waitForExistence(timeout: 8), "the list of all moves")
        Thread.sleep(forTimeInterval: 0.6)
        shot("path-4-move-list")
        app.buttons["movesDone"].firstMatch.tap()
        matchMenu(app, "menuMoves")
        XCTAssertTrue(app.buttons["movesDone"].firstMatch.waitForExistence(timeout: 8), "also from the menu")
    }

    func testAPrismaticAugmentAhead() {
        open("-uiTestCards", "pick-rebuild", "-uiTestFlat")
        XCTAssertTrue(element("draftOverlay").waitForExistence(timeout: 15))
        pickCard(0, app)
        waitFor("path-draft-1", "label == 'Prismatic Augment in 7 turns'")
        Thread.sleep(forTimeInterval: 2)
        assertNextAugmentInView()
        shot("path-5-prismatic")
        element("matchPath").swipeLeft()
        Thread.sleep(forTimeInterval: 1)
        shot("path-6-looking-ahead")
    }

    private func assertNextAugmentInView(line: UInt = #line) {
        let bar = element("matchPath").frame, next = element("path-draft-1").frame
        XCTAssertTrue(bar.insetBy(dx: -1, dy: -1).contains(next), "\(next) in \(bar)", line: line)
    }

    func testMovesWithoutCards() {
        open("-uiTestCards", "captured", "-uiTestFlat")
        XCTAssertFalse(element("path-draft-0").exists)
        assertClear(["hudTop", "matchPath", "capturesTop", "capturesBottom", "board2D", "matchMenu"])
        shot("info-classic")
    }

    private func play(_ from: String, _ to: String) {
        let board = element("board3D")
        for name in [from, to] {
            let codes = Array(name.utf8)
            let at = GardenSeat.squareCentre(file: Int(codes[0]) - 97, rank: Int(codes[1]) - 49)
            guard let p = GardenSeat.screenPoint(boardX: at.x, boardZ: at.z, size: board.frame.size) else {
                return XCTFail("no screen point for \(name)")
            }
            board.coordinate(withNormalizedOffset: CGVector(dx: p.x, dy: p.y)).tap()
        }
    }
}
