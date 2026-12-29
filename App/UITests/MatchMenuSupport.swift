import XCTest

/// The match menu, as every UI test uses it. Board switches in the middle of a clip go through the
/// hidden test control instead: opening the menu takes too long there.
extension XCTestCase {
    private func menuTap(_ element: XCUIElement, line: UInt) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), "\(element) appears", line: line)
        let deadline = Date().addingTimeInterval(10)
        while !element.isHittable && Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
        XCTAssertTrue(element.isHittable, "\(element) can be tapped", line: line)
        element.tap()
    }

    func openMatchMenu(_ app: XCUIApplication, line: UInt = #line) {
        menuTap(app.buttons["matchMenu"].firstMatch, line: line)
        XCTAssertTrue(app.buttons["menuResign"].firstMatch.waitForExistence(timeout: 8), "the match menu opens", line: line)
        // The sheet is still on its way up.
        Thread.sleep(forTimeInterval: 0.6)
    }

    /// Opens the menu and picks one of its buttons.
    func matchMenu(_ app: XCUIApplication, _ id: String, line: UInt = #line) {
        openMatchMenu(app, line: line)
        menuTap(app.buttons[id].firstMatch, line: line)
    }

    /// By the board that is up already: that changes nothing and closes the menu.
    func closeMatchMenu(_ app: XCUIApplication, line: UInt = #line) {
        let flat = app.buttons["boardView2D"].firstMatch
        menuTap(flat.isSelected ? flat : app.buttons["boardView3D"].firstMatch, line: line)
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: flat)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 8), .completed, "the match menu closes", line: line)
        Thread.sleep(forTimeInterval: 0.3)
    }

    func resignLocalMatch(_ app: XCUIApplication, line: UInt = #line) {
        matchMenu(app, "menuResign", line: line)
        let confirm = app.buttons["Resign Match"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 8), "Resign asks first", line: line)
        confirm.tap()
    }

    /// Between the 3D and the flat board, by the hidden test control.
    func switchBoard(_ app: XCUIApplication, line: UInt = #line) {
        menuTap(app.buttons["uiTestSwitchBoard"].firstMatch, line: line)
    }

    /// The card in a slot of the player's own list; leaves the menu closed.
    func ownAugment(_ index: Int, _ app: XCUIApplication, line: UInt = #line) -> String {
        openMatchMenu(app, line: line)
        let row = app.descendants(matching: .any)["augmentSlot-\(index)"].firstMatch
        let label = row.waitForExistence(timeout: 5) ? row.label : "none"
        closeMatchMenu(app, line: line)
        return label
    }
}
