import XCTest

/// The first launch of a new player, against a server inside the app and with nothing saved.
final class SignUpUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ arguments: String...) {
        app.launchArguments = ["-uiTestSignUp", "-uiTestAccount"] + arguments
        app.launch()
        XCTAssertTrue(app.staticTexts["signUpTitle"].waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 1)
    }

    private func button(_ id: String, line: UInt = #line) -> XCUIElement {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15), "\(id) shows", line: line)
        XCTAssertTrue(button.isHittable, "\(id) can be tapped", line: line)
        XCTAssertGreaterThanOrEqual(button.frame.height, 44, line: line)
        return button
    }

    private func welcome(_ title: String, line: UInt = #line) {
        let text = app.staticTexts["signUpWelcome"]
        XCTAssertTrue(text.waitForExistence(timeout: 15), line: line)
        XCTAssertEqual(text.label, title, line: line)
        Thread.sleep(forTimeInterval: 1)
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testANewPlayerSignsUpAndPlays() {
        launch("-uiTestAccountSlow")
        shot("140-sign-up")
        _ = button("signUpGuest")
        button("signInWithApple").tap()
        XCTAssertTrue(app.descendants(matching: .any)["signUpWaiting"].waitForExistence(timeout: 3))
        shot("141-sign-up-waiting")
        welcome("Welcome, Alex")
        shot("142-sign-up-welcome")
        button("signUpPlay").tap()
        XCTAssertTrue(app.buttons["matchMenu"].firstMatch.waitForExistence(timeout: 40), "the first match opens")
        XCTAssertFalse(app.staticTexts["signUpWelcome"].exists)
    }

    func testAPlayerWithAnAccountGetsEverythingBack() {
        launch("-uiTestAccountReturning")
        button("signInWithApple").tap()
        let text = app.staticTexts["signUpWelcome"]
        XCTAssertTrue(text.waitForExistence(timeout: 15))
        XCTAssertTrue(text.label.hasPrefix("Welcome back, "), text.label)
        Thread.sleep(forTimeInterval: 1)
        shot("143-sign-up-returning")
        button("signUpContinue").tap()
        _ = button("playButton")
        goTo("settings", app)
        XCTAssertTrue(app.staticTexts["Everything is in your account."].waitForExistence(timeout: 15))
    }

    func testPlayingWithoutAnAccount() {
        launch()
        button("signUpGuest").tap()
        welcome("Welcome")
        shot("144-sign-up-guest")
        button("signUpLookAround").tap()
        _ = button("playButton")
        shot("145-sign-up-home")
        goTo("settings", app)
        XCTAssertTrue(app.buttons["signInWithApple"].waitForExistence(timeout: 15), "signing in is still possible")
    }

    func testTheServerIsOutOfReach() {
        launch("-uiTestAccountOffline")
        button("signInWithApple").tap()
        XCTAssertTrue(app.descendants(matching: .any)["signUpProblem"].waitForExistence(timeout: 15))
        shot("146-sign-up-problem")
        _ = button("signInWithApple")
        button("signUpGuest").tap()
        welcome("Welcome")
    }

    func testLargeText() {
        launch("-uiTestAccountOffline", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL")
        shot("147-sign-up-large-text")
        _ = button("signUpGuest")
        button("signInWithApple").tap()
        XCTAssertTrue(app.descendants(matching: .any)["signUpProblem"].waitForExistence(timeout: 15))
        shot("148-sign-up-large-text-problem")
        app.buttons["signUpGuest"].firstMatch.tap()
        welcome("Welcome")
        shot("149-sign-up-large-text-guest")
        _ = button("signUpPlay")
    }

    /// Everyone who has played before goes straight to the Play tab.
    func testNotForAPlayerWithAHistory() {
        app.launchArguments = ["-demo", "-uiTestAccount"]
        app.launch()
        XCTAssertTrue(app.buttons["playButton"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertFalse(app.staticTexts["signUpTitle"].exists)
    }
}
