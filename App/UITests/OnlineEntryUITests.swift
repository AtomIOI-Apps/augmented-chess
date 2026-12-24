import XCTest

/// The way into an online game, against the in-app referee.
final class OnlineEntryUITests: XCTestCase {
    private var app = XCUIApplication()

    private func launch(_ extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-uiTestOnline"] + extra
        app.launch()
        let friendDuel = app.buttons["seg-Friend Duel"]
        XCTAssertTrue(friendDuel.waitForExistence(timeout: 30))
        friendDuel.tap()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func appears(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 20), "\(element)", file: file, line: line)
    }

    private func chooseOnline() {
        let online = app.buttons["seg-Online"]
        appears(online)
        online.tap()
        appears(app.buttons["createGame"])
    }

    func testCreateAGameAndTheFriendJoins() {
        launch()
        chooseOnline()
        shot("80-online-play")
        app.buttons["createGame"].tap()
        appears(app.buttons["createOnline"])
        shot("81-online-create")
        app.buttons["createOnline"].tap()
        appears(app.staticTexts["gameCode"])
        shot("82-online-code")
        app.buttons["copyCode"].tap()
        appears(app.staticTexts["codeCopied"])
        shot("83-online-copied")
        appears(app.staticTexts["friendJoined"])
        shot("84-online-joined")
    }

    func testJoinWithACode() {
        launch(["-uiTestOnlineJoin"])
        chooseOnline()
        app.buttons["joinWithCode"].tap()
        let field = app.textFields["codeField"]
        appears(field)
        shot("85-online-join")
        field.tap()
        // The code of the stand-in referee's open game (checked by an AppCore test).
        field.typeText("x2wm2b2c")
        app.buttons["joinGame"].tap()
        appears(app.staticTexts["friendJoined"])
        shot("86-online-you-joined")
    }

    func testAWrongCodeKeepsTheText() {
        launch()
        chooseOnline()
        app.buttons["joinWithCode"].tap()
        let field = app.textFields["codeField"]
        appears(field)
        field.tap()
        field.typeText("aaaaaaaa")
        app.buttons["joinGame"].tap()
        appears(app.staticTexts["codeError"])
        XCTAssertEqual(field.value as? String, "AAAA-AAAA")
        shot("87-online-wrong-code")
    }

    func testAUsedCode() {
        launch(["-uiTestOnlineUsed"])
        chooseOnline()
        app.buttons["joinWithCode"].tap()
        let field = app.textFields["codeField"]
        appears(field)
        field.tap()
        field.typeText("k7qf2m9x")
        app.buttons["joinGame"].tap()
        appears(app.staticTexts["codeError"])
        shot("94-online-used-code")
    }

    func testRejoinCardAndLeave() {
        launch(["-uiTestOnlineRejoin"])
        let leave = app.buttons["leaveMatch"]
        appears(leave)
        XCTAssertFalse(app.buttons["playButton"].isEnabled)
        shot("88-online-rejoin")
        leave.tap()
        let confirm = app.alerts.buttons["Leave and lose"]
        appears(confirm)
        shot("89-online-leave")
        confirm.tap()
        XCTAssertTrue(leave.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["playButton"].isEnabled)
        shot("90-online-left")
    }

    func testServerUnreachable() {
        launch(["-uiTestOnlineOffline"])
        chooseOnline()
        app.buttons["createGame"].tap()
        app.buttons["createOnline"].tap()
        appears(app.alerts.buttons["Try again"])
        shot("91-online-unreachable")
    }

    func testAnOldAppIsAskedToUpdate() {
        launch(["-uiTestOnlineOutdated"])
        chooseOnline()
        app.buttons["createGame"].tap()
        app.buttons["createOnline"].tap()
        appears(app.alerts.buttons["Update the app"])
        shot("92-online-update")
    }

    func testSamePhoneStillStarts() {
        launch()
        chooseOnline()
        app.buttons["seg-Same phone"].tap()
        let start = app.buttons["playButton"]
        appears(start)
        XCTAssertTrue(start.label.contains("Start Duel"), start.label)
        shot("93-online-same-phone")
        start.tap()
        let draft = app.descendants(matching: .any)["draftOverlay"].firstMatch
        let menu = app.buttons["matchMenu"].firstMatch
        let deadline = Date().addingTimeInterval(30)
        while !draft.exists && !menu.exists && Date() < deadline { _ = menu.waitForExistence(timeout: 0.5) }
        XCTAssertTrue(draft.exists || menu.exists, "the pass and play match opens")
    }
}
