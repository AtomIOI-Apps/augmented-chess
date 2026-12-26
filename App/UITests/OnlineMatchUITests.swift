import XCTest

/// Playing an online game, against the scripted friend of the in-app referee.
final class OnlineMatchUITests: XCTestCase {
    private var app = XCUIApplication()

    /// You play White; `friend` is what Alex does on its turns instead of moving.
    private func startMatch(_ friend: [String] = [], extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-uiTestOnline", "-uiTestOnlineMatch"]
            + friend.map { "-uiTestOnlineFriend-\($0)" } + extra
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

    /// Cards that have just come up ignore taps for a moment.
    private func pickFirstCard() {
        let card = app.buttons["draftCard-0"]
        appears(card)
        Thread.sleep(forTimeInterval: 0.8)
        card.tap()
    }

    /// Locks the first card and waits for Alex to do the same.
    private func draft() {
        pickFirstCard()
        wait(for: status, "label == 'Your Turn'")
        draftGone()
    }

    /// The picked card flies to its slot; until it has, the overlay takes the taps.
    private func draftGone() {
        wait(for: app.descendants(matching: .any)["draftOverlay"].firstMatch, "exists == false")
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
        shot("110-online-joined")
        pickFirstCard()
        appears(app.descendants(matching: .any)["draftWaiting"].firstMatch)
        shot("111-online-draft-locked")
        wait(for: status, "label == 'Your Turn'")
        draftGone()
        shot("112-online-your-turn")
        firstMove()
        wait(for: status, "label BEGINSWITH 'White'")
        wait(for: status, "label == 'Your Turn'")
        shot("113-online-answered")
    }

    /// Online each player sees only his own card come in; what Alex took is simply there.
    func testOnlyYourOwnPickPlaysOnline() {
        startMatch(extra: ["-fxReport"])
        draft()
        Thread.sleep(forTimeInterval: 5)
        let report = app.staticTexts["effectReport"].firstMatch.label
        print("effects online: \(report)")
        shot("114-online-after-the-draft")
        let played = report.components(separatedBy: "played=").last ?? ""
        XCTAssertTrue(report.contains("starts=1"), report)
        XCTAssertTrue(played.hasPrefix("own."), report)
        XCTAssertTrue(report.contains("other."), "Alex's card is on the board: \(report)")
        XCTAssertFalse(played.contains("other."), report)
        firstMove()
        wait(for: status, "label BEGINSWITH 'White'")
        wait(for: status, "label == 'Your Turn'")
    }

    /// The cover is still fading over the first draft: a tap must reach the card, not the cover.
    func testPickWhileTheCoverFades() {
        startMatch(extra: ["-uiTestSlowCover"])
        let fade = app.staticTexts["coverFade"]
        let card = app.buttons["draftCard-0"]
        appears(card)
        // The card's own entrance is over by now; the slowed fade is not.
        Thread.sleep(forTimeInterval: 1)
        shot("122-online-cover-fading")
        XCTAssertEqual(fade.label, "fading", "proves nothing unless the cover still fades at the tap")
        card.tap()
        XCTAssertEqual(fade.label, "fading", "the tap was held back until the fade was over")

        let waiting = app.descendants(matching: .any)["draftWaiting"].firstMatch
        let deadline = Date().addingTimeInterval(10)
        var locked = false
        while !locked && Date() < deadline {
            locked = waiting.exists || (status.exists && status.label == "Your Turn")
            if !locked { Thread.sleep(forTimeInterval: 0.1) }
        }
        XCTAssertTrue(locked, "the tap during the fade never reached the card")
    }

    func testDrawDeclinedThenAccepted() {
        startMatch(["offerDraw", "move", "offerDraw"])
        draft()
        firstMove()
        appears(app.buttons["declineDraw"])
        shot("114-online-draw-offered")
        app.buttons["declineDraw"].tap()
        wait(for: status, "label == 'Your Turn'")
        move((3, 1), (3, 2))
        tap(app.buttons["acceptDraw"])
        result("Draw")
        shot("115-online-draw")
    }

    func testReconnecting() {
        startMatch(["dropYou"])
        draft()
        firstMove()
        appears(app.staticTexts["Reconnecting…"])
        shot("116-online-reconnecting")
        wait(for: app.staticTexts["Reconnecting…"], "exists == false")
        wait(for: status, "label == 'Your Turn'")
    }

    func testLeavingIsAResignationInHistory() {
        startMatch()
        draft()
        tap(app.buttons["matchClose"])
        appears(app.buttons["Leave and resign"])
        shot("117-online-leave")
        app.buttons["Leave and resign"].tap()
        tap(app.tabBars.buttons["History"])
        appears(app.staticTexts["vs Alex"].firstMatch)
        shot("118-online-history")
    }

    func testWinAndYourRematch() {
        startMatch(["resign"])
        draft()
        firstMove()
        result("You won")
        shot("119-online-won")
        app.buttons["playAgain"].tap()
        appears(app.buttons["draftCard-0"])
    }

    func testLossAndAlexsRematch() {
        startMatch(["offerRematch"])
        draft()
        resign()
        result("You lost")
        appears(app.staticTexts["Alex wants a rematch"])
        shot("120-online-lost-rematch-wanted")
        app.buttons["playAgain"].tap()
        appears(app.buttons["draftCard-0"])
    }

    func testFriendLeft() {
        startMatch(["resign", "leave"])
        draft()
        firstMove()
        appears(app.staticTexts["Alex left"])
        XCTAssertFalse(app.buttons["playAgain"].isEnabled)
        shot("121-online-friend-left")
        app.buttons["resultHome"].tap()
        appears(app.buttons["createGame"])
    }
}
