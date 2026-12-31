import XCTest

/// The options of the start card: objects that show the next choice with every tap.
extension XCTestCase {
    func option(_ id: String, _ app: XCUIApplication) -> XCUIElement { app.buttons["option-\(id)"].firstMatch }

    func optionValue(_ id: String, _ app: XCUIApplication) -> String { option(id, app).value as? String ?? "" }

    func turnOption(_ id: String, to value: String, _ app: XCUIApplication, line: UInt = #line) {
        XCTAssertTrue(option(id, app).waitForExistence(timeout: 10), "the option \(id)", line: line)
        for _ in 0..<8 where optionValue(id, app) != value {
            option(id, app).tap()
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertEqual(optionValue(id, app), value, line: line)
    }
}
