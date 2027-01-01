import XCTest

/// The start card. At rest it offers only Local and Online; a touch opens it with the options, objects that
/// show the next choice with every tap, and the Play button.
extension XCTestCase {
    static let bot = "Against a bot", player = "Against a player"

    /// The start screen is there and can be used.
    func hubIsBack(_ app: XCUIApplication) -> Bool {
        let local = app.buttons["seg-Local"].firstMatch
        return local.exists && local.isHittable
    }

    func waitForHub(_ app: XCUIApplication, timeout: TimeInterval = 30, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while !hubIsBack(app), Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
        XCTAssertTrue(hubIsBack(app), "the start screen", line: line)
    }

    /// Opens Local against a bot or a second player. Returns the Play button.
    @discardableResult
    func openLocal(_ app: XCUIApplication, _ rival: String = XCTestCase.bot, line: UInt = #line) -> XCUIElement {
        waitForHub(app, line: line)
        app.buttons["seg-Local"].firstMatch.tap()
        let seat = app.buttons["seg-\(rival)"].firstMatch
        XCTAssertTrue(seat.waitForExistence(timeout: 5), "Local opens", line: line)
        // The card is still growing.
        Thread.sleep(forTimeInterval: 0.7)
        seat.tap()
        Thread.sleep(forTimeInterval: 0.5)
        let play = app.buttons["playButton"].firstMatch
        XCTAssertTrue(play.exists, "the Play button", line: line)
        return play
    }

    func option(_ id: String, _ app: XCUIApplication) -> XCUIElement { app.buttons["option-\(id)"].firstMatch }

    func optionValue(_ id: String, _ app: XCUIApplication) -> String { option(id, app).value as? String ?? "" }

    func turnOption(_ id: String, to value: String, _ app: XCUIApplication, line: UInt = #line) {
        if !option(id, app).exists { app.buttons["seg-Local"].firstMatch.tap() }
        XCTAssertTrue(option(id, app).waitForExistence(timeout: 10), "the option \(id)", line: line)
        for _ in 0..<8 where optionValue(id, app) != value {
            option(id, app).tap()
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertEqual(optionValue(id, app), value, line: line)
    }
}
