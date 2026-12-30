import XCTest

/// The draft shows one card at a time: a dot brings a card to the middle, "Choose" picks it.
extension XCTestCase {
    private func draftElement(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.buttons[id].firstMatch }

    /// A real touch: over the flat board XCTest calls a button in plain sight not hittable.
    private func touch(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    /// Brings a card to the middle. Cards that have just come up ignore taps for a moment.
    func showCard(_ slot: Int, _ app: XCUIApplication, line: UInt = #line) {
        let card = draftElement(app, "draftCard-\(slot)"), dot = draftElement(app, "draftDot-\(slot)")
        XCTAssertTrue(card.waitForExistence(timeout: 25), "card \(slot) is offered", line: line)
        guard !card.isSelected else { return }
        XCTAssertTrue(dot.waitForExistence(timeout: 5), "card \(slot) has a dot", line: line)
        touch(dot)
        let end = Date().addingTimeInterval(5)
        while !card.isSelected, Date() < end { Thread.sleep(forTimeInterval: 0.1) }
        XCTAssertTrue(card.isSelected, "card \(slot) is in the middle", line: line)
        // A tap just before "Choose" would hold it back.
        Thread.sleep(forTimeInterval: 0.6)
    }

    func pickCard(_ slot: Int, _ app: XCUIApplication, line: UInt = #line) {
        showCard(slot, app, line: line)
        let choose = draftElement(app, "draftChoose")
        XCTAssertTrue(choose.waitForExistence(timeout: 5), "the draft has its button", line: line)
        touch(choose)
    }

    /// The slot of the card whose name contains `name`.
    func draftSlot(named name: String, _ app: XCUIApplication) -> Int? {
        (0..<3).first {
            let card = draftElement(app, "draftCard-\($0)")
            return card.exists && String(card.label.prefix { $0 != "," }).localizedCaseInsensitiveContains(name)
        }
    }

    func pickCard(named name: String, _ app: XCUIApplication, line: UInt = #line) {
        XCTAssertTrue(draftElement(app, "draftCard-0").waitForExistence(timeout: 25), "a draft is open", line: line)
        guard let slot = draftSlot(named: name, app) else { return XCTFail("\(name) is not offered", line: line) }
        pickCard(slot, app, line: line)
    }

    /// Rerolls a card; false when its reroll is used up.
    @discardableResult
    func reroll(_ slot: Int, _ app: XCUIApplication, line: UInt = #line) -> Bool {
        showCard(slot, app, line: line)
        let button = draftElement(app, "draftReroll-\(slot)")
        guard button.waitForExistence(timeout: 5), button.isEnabled else { return false }
        touch(button)
        Thread.sleep(forTimeInterval: 1.2)
        return true
    }
}
