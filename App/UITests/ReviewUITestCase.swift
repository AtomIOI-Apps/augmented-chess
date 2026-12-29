import XCTest

/// Shared steps of the review tests. It has no tests of its own: subclasses would run them again.
class ReviewUITestCase: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    func launch(_ args: [String]) {
        app = XCUIApplication()
        app.launchArguments = args
        app.launch()
    }

    func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    func waitUntil(timeout: TimeInterval = 8, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return condition()
    }

    func waitForLabel(
        _ element: XCUIElement,
        timeout: TimeInterval = 8,
        _ matches: (String) -> Bool
    ) -> Bool {
        waitUntil(timeout: timeout) { element.exists && matches(element.label) }
    }

    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// From a cold launch to the Review button of a match resigned before its first move.
    func openReviewFromResult(shotBeforeTap: String? = nil) {
        launch(["-demo", "-uiTestMatch"])

        let menu = element("matchMenu")
        XCTAssertTrue(menu.waitForExistence(timeout: 15), "match menu appears")
        XCTAssertTrue(waitUntil(timeout: 15) { menu.isHittable }, "match menu becomes hittable")
        menu.tap()

        let resign = app.buttons["Resign"].firstMatch
        XCTAssertTrue(resign.waitForExistence(timeout: 8), "Resign menu option appears")
        resign.tap()

        let confirmResign = app.buttons["Resign Match"].firstMatch
        XCTAssertTrue(confirmResign.waitForExistence(timeout: 8), "Resign Match confirmation appears")
        confirmResign.tap()

        XCTAssertTrue(element("resultTitle").waitForExistence(timeout: 15), "result screen appears after resignation")
        tapReviewOnResult(shotBeforeTap: shotBeforeTap)
    }

    func tapReviewOnResult(shotBeforeTap: String? = nil) {
        let reviewBtn = app.buttons["resultReview"].firstMatch
        XCTAssertTrue(reviewBtn.waitForExistence(timeout: 8), "Review button appears on result screen")
        XCTAssertTrue(waitUntil(timeout: 8) { reviewBtn.isHittable }, "Review button becomes hittable")
        if let shotBeforeTap { shot(shotBeforeTap) }
        reviewBtn.tap()
    }
}
