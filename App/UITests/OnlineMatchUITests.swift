import XCTest

/// Playing an online game, against the scripted friend of the in-app referee.
final class OnlineMatchUITests: XCTestCase {
    private var app = XCUIApplication()

    /// You play White; `friend` is what Alex does on its turns instead of moving.
    private func startMatch(_ friend: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-uiTestOnline", "-uiTestOnlineMatch"]
            + friend.map { "-uiTestOnlineFriend-\($0)" }
        app.launch()
        tap(app.buttons["seg-Friend Duel"])
        tap(app.buttons["seg-Online"])
        tap(app.buttons["createGame"])
        tap(app.buttons["createOnline"])
        appears(app.staticTexts["friendJoined"])
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func appears(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 30), "\(element)", file: file, line: line)
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        appears(element, file: file, line: line)
        element.tap()
    }

    private func wait(for element: XCUIElement, _ format: String, file: StaticString = #filePath, line: UInt = #line) {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [met], timeout: 30), .completed, "\(element) \(format)",
                       file: file, line: line)
    }

    private var status: XCUIElement { app.staticTexts["ownStatus"] }

    /// Locks the first card and waits for Alex to do the same.
    private func draft() {
        tap(app.buttons["draftCard-0"])
        wait(for: status, "label == 'Your Turn'")
    }

    private func move(_ from: (Int, Int), _ to: (Int, Int)) {
        let board = app.descendants(matching: .any)["board3D"].firstMatch
        appears(board)
        for (file, rank) in [from, to] {
            let at = GardenSeat.squareCentre(file: file, rank: rank)
            guard let p = GardenSeat.screenPoint(boardX: at.x, boardZ: at.z, size: board.frame.size) else {
                return XCTFail("no screen point for \(file) \(rank)")
            }
            board.coordinate(withNormalizedOffset: CGVector(dx: p.x, dy: p.y)).tap()
        }
    }

    private func firstMove() { move((4, 1), (4, 3)) }

    private func resign() {
        tap(app.buttons["matchMenu"].firstMatch)
        tap(app.buttons["Resign"].firstMatch)
        appears(app.staticTexts["Alex wins the game."])
        app.buttons["Resign"].firstMatch.tap()
    }

    private func result(_ title: String) {
        wait(for: app.staticTexts["resultTitle"], "exists == true AND label == '\(title)'")
    }

    func testStartDraftAndFirstMoveWithAnAnswer() {
        startMatch()
        shot("90-online-joined")
        tap(app.buttons["draftCard-0"])
        appears(app.descendants(matching: .any)["draftWaiting"].firstMatch)
        shot("91-online-draft-locked")
        wait(for: status, "label == 'Your Turn'")
        shot("92-online-your-turn")
        firstMove()
        wait(for: status, "label BEGINSWITH 'White'")
        wait(for: status, "label == 'Your Turn'")
        shot("93-online-answered")
    }

    func testDrawDeclinedThenAccepted() {
        startMatch(["offerDraw", "move", "offerDraw"])
        draft()
        firstMove()
        appears(app.buttons["declineDraw"])
        shot("94-online-draw-offered")
        app.buttons["declineDraw"].tap()
        wait(for: status, "label == 'Your Turn'")
        move((3, 1), (3, 2))
        tap(app.buttons["acceptDraw"])
        result("Draw")
        shot("95-online-draw")
    }

    func testReconnecting() {
        startMatch(["dropYou"])
        draft()
        firstMove()
        appears(app.staticTexts["Reconnecting…"])
        shot("96-online-reconnecting")
        wait(for: app.staticTexts["Reconnecting…"], "exists == false")
        wait(for: status, "label == 'Your Turn'")
    }

    func testLeavingIsAResignationInHistory() {
        startMatch()
        draft()
        tap(app.buttons["matchClose"])
        appears(app.buttons["Leave and resign"])
        shot("97-online-leave")
        app.buttons["Leave and resign"].tap()
        tap(app.tabBars.buttons["History"])
        appears(app.staticTexts["vs Alex"].firstMatch)
        shot("98-online-history")
    }

    func testWinAndYourRematch() {
        startMatch(["resign"])
        draft()
        firstMove()
        result("You won")
        shot("99-online-won")
        app.buttons["playAgain"].tap()
        appears(app.buttons["draftCard-0"])
    }

    func testLossAndAlexsRematch() {
        startMatch(["offerRematch"])
        draft()
        resign()
        result("You lost")
        appears(app.staticTexts["Alex wants a rematch"])
        shot("100-online-lost-rematch-wanted")
        app.buttons["playAgain"].tap()
        appears(app.buttons["draftCard-0"])
    }

    func testFriendLeft() {
        startMatch(["resign", "leave"])
        draft()
        firstMove()
        appears(app.staticTexts["Alex left"])
        XCTAssertFalse(app.buttons["playAgain"].isEnabled)
        shot("101-online-friend-left")
        app.buttons["resultHome"].tap()
        appears(app.buttons["createGame"])
    }
}
