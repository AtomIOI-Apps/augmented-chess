import XCTest

/// The account in Settings, against a server inside the app.
final class AccountUITests: XCTestCase {
    func testSignInAndOut() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-uiTestAccount", "-startTab", "settings"]
        app.launch()
        let signIn = app.buttons["signInWithApple"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 30))
        shot(app, "90-account-signed-out")
        signIn.tap()

        let synced = app.staticTexts["Everything is in your account."]
        XCTAssertTrue(synced.waitForExistence(timeout: 20))
        shot(app, "91-account-signed-in")

        app.buttons["accountDelete"].tap()
        XCTAssertTrue(app.alerts.buttons["Delete Account"].waitForExistence(timeout: 10))
        shot(app, "92-account-delete")
        app.alerts.buttons["Cancel"].tap()

        app.buttons["accountSignOut"].tap()
        let confirm = app.alerts.buttons["Sign Out"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        shot(app, "93-account-sign-out")
        confirm.tap()
        XCTAssertTrue(signIn.waitForExistence(timeout: 20))
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
