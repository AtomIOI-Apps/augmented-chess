import XCTest

/// Smoke test + screenshot tour: draft for both players, then 1. e4.
final class AugmentedChessUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-seed", "42"]
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testDraftThenFirstMove() {
        XCTAssertTrue(app.staticTexts["draftTitle"].waitForExistence(timeout: 10), "opening draft should show")
        shot("01-draft-white")
        app.buttons["pick-0"].tap()

        XCTAssertTrue(app.staticTexts["draftTitle"].waitForExistence(timeout: 5))
        shot("02-draft-black")
        app.buttons["pick-0"].tap()

        let e2 = app.buttons["sq-e2"]
        XCTAssertTrue(e2.waitForExistence(timeout: 5), "board should show after the draft")
        XCTAssertEqual(app.staticTexts["status"].label, "White to move")
        shot("03-board")

        e2.tap()
        shot("04-selected-e2")
        app.buttons["sq-e4"].tap()

        let status = app.staticTexts["status"]
        let blackToMove = NSPredicate(format: "label BEGINSWITH 'Black to move'")
        expectation(for: blackToMove, evaluatedWith: status)
        waitForExpectations(timeout: 5)
        shot("05-after-e4")
    }
}
