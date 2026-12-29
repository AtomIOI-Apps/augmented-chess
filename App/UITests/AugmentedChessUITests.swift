import XCTest

/// Screenshot tour of every screen in the build, on sample data (`-demo`).
final class AugmentedChessUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// Switches tabs and verifies it worked. The iOS 26 tab bar sometimes ignores synthesized
    /// taps, so try a normal tap, then a coordinate tap, then a short press, and finally
    /// relaunch straight into the tab (`-startTab`).
    private func tapTab(_ name: String, rawValue: String) {
        let button = app.tabBars.buttons[name].firstMatch
        _ = button.waitForExistence(timeout: 3)
        let attempts: [(String, () -> Void)] = [
            ("tap", { button.tap() }),
            ("coordinate", { button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap() }),
            ("press", { button.press(forDuration: 0.2) }),
        ]
        for (how, action) in attempts {
            if button.exists { action() }
            if button.waitForExistence(timeout: 1), waitSelected(button) {
                print("tab \(name): switched via \(how)")
                return
            }
        }
        print("tab \(name): relaunching with -startTab \(rawValue)")
        app.terminate()
        app.launchArguments = ["-demo", "-startTab", rawValue]
        app.launch()
        _ = app.tabBars.buttons[name].waitForExistence(timeout: 10)
    }

    private func waitSelected(_ element: XCUIElement) -> Bool {
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            if element.isSelected { return true }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return element.isSelected
    }

    private func settle(_ seconds: TimeInterval = 1.2) { Thread.sleep(forTimeInterval: seconds) }

    func testScreenshotTour() {
        let play = app.buttons["playButton"]
        XCTAssertTrue(play.waitForExistence(timeout: 15), "Play hub should show")
        settle(1.5)
        shot("01-play")

        tapTab("Augments", rawValue: "augments")
        XCTAssertTrue(app.descendants(matching: .any)["augmentsTitle"].waitForExistence(timeout: 5))
        settle()
        shot("02-augments")
        app.buttons["tier-Gold"].tap()
        settle()
        shot("03-augments-gold")
        app.buttons["tier-Prismatic"].tap()
        settle()
        shot("03b-augments-prismatic")
        app.buttons["tier-All"].tap()
        settle(0.6)

        let card = app.buttons["card-ricochetBishops"].firstMatch
        // The grid is lazy: on a small phone this card isn't there until the list scrolls to it.
        for _ in 0..<5 where !(card.waitForExistence(timeout: 1) && card.isHittable) { app.swipeUp() }
        card.tap()
        XCTAssertTrue(app.staticTexts["detailTitle"].waitForExistence(timeout: 5), "Augment sheet should open")
        settle(1.6)
        shot("04-augment-detail")
        let close = app.buttons["closeSheet"]
        if close.exists { close.tap() } else { app.swipeDown() }
        settle(0.8)

        tapTab("History", rawValue: "history")
        settle(1.6)
        shot("05-history")

        tapTab("Profile", rawValue: "profile")
        settle(1.6)
        shot("06-profile")
        app.swipeUp()
        settle()
        shot("07-profile-scrolled")
        app.swipeDown()
        settle(0.6)

        let gear = app.buttons["profileSettings"]
        if gear.waitForExistence(timeout: 3) {
            gear.tap()
            settle(1.2)
            shot("08-settings")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            settle(0.8)
        }

        tapTab("Play", rawValue: "play")
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        hubModes(settle: settle)
    }
}

/// Fast targeted smoke test for branch slices (run via -only-testing:AugmentedChessUITests/LobbySmokeUITests).
final class LobbySmokeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testLobbySmoke() {
        let play = app.buttons["playButton"]
        XCTAssertTrue(play.waitForExistence(timeout: 15), "Play hub should show")
        Thread.sleep(forTimeInterval: 0.8)
        shot("01-play")

        hubModes(settle: { Thread.sleep(forTimeInterval: $0) })
        XCTAssertEqual(app.buttons.matching(identifier: "playButton").count, 1, "exactly one Play button")
    }
}

/// Live 3D match tour (run via -only-testing:AugmentedChessUITests/LiveMatchUITests).
final class LiveMatchUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-uiTestMatch"]
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func settle(_ seconds: TimeInterval = 0.8) {
        Thread.sleep(forTimeInterval: seconds)
    }

    func testLiveMatch() {
        let board = app.descendants(matching: .any)["board3D"].firstMatch
        XCTAssertTrue(board.waitForExistence(timeout: 15), "3D board should appear")
        let lastTap = app.staticTexts["uiTestLastTap"].firstMatch
        XCTAssertTrue(lastTap.waitForExistence(timeout: 5), "uiTestLastTap should exist")
        let boardReady = app.staticTexts["uiTestBoardReady"].firstMatch
        if boardReady.waitForExistence(timeout: 5) {
            let readyDeadline = Date().addingTimeInterval(15)
            while Date() < readyDeadline && boardReady.label != "ready" {
                Thread.sleep(forTimeInterval: 0.1)
            }
            XCTAssertEqual(boardReady.label, "ready", "3D board templates should finish loading")
        }
        settle(0.8)
        shot("21-board-3d")

        // Verify skewed 3D touch sync across corners, rank 1/2/3 occlusion cases, and live 1. e4 via real taps.
        assertBoardTap(board, lastTapLabel: lastTap, file: 0, rank: 7, expected: "a8")
        assertBoardTap(board, lastTapLabel: lastTap, file: 7, rank: 7, expected: "h8")
        assertBoardTap(board, lastTapLabel: lastTap, file: 0, rank: 0, expected: "a1")
        assertBoardTap(board, lastTapLabel: lastTap, file: 7, rank: 0, expected: "h1")
        assertBoardTap(board, lastTapLabel: lastTap, file: 4, rank: 0, expected: "e1")
        assertBoardTap(board, lastTapLabel: lastTap, file: 4, rank: 2, expected: "e3")
        // Play 1. e4 directly by tapping e2 (behind e1 King) then e4 on the 3D board.
        assertBoardTap(board, lastTapLabel: lastTap, file: 4, rank: 1, expected: "e2")
        assertBoardTap(board, lastTapLabel: lastTap, file: 4, rank: 3, expected: "e4")
        settle(0.55)
        shot("22-after-move")

        // Wait up to 6 s for the bot's reply: Turn 2 begins.
        let turnPill = app.descendants(matching: .any)["turnPill"].firstMatch
        let deadline = Date().addingTimeInterval(6.0)
        while Date() < deadline {
            if turnPill.exists, turnPill.label.contains("Turn 2") { break }
            Thread.sleep(forTimeInterval: 0.15)
        }
        XCTAssertTrue(turnPill.label.contains("Turn 2"), "Real 3D board taps e2->e4 should advance to Turn 2, got: \(turnPill.label)")
        settle(0.9)
        shot("23-bot-replied")

        matchMenu(app, "boardView2D")
        let board2D = app.descendants(matching: .any)["board2D"].firstMatch
        XCTAssertTrue(board2D.waitForExistence(timeout: 5), "2D top-down board should appear")
        settle(0.6)
        shot("24-top-down")

        // Verify 2D Top-Down touch sync at opposite corners and center.
        assertBoard2DTap(board2D, lastTapLabel: lastTap, file: 0, rank: 7, expected: "a8")
        assertBoard2DTap(board2D, lastTapLabel: lastTap, file: 7, rank: 0, expected: "h1")
        assertBoard2DTap(board2D, lastTapLabel: lastTap, file: 4, rank: 3, expected: "e4")

        // Verify round-trip toggle back to 3D restores board3D.
        switchBoard(app)
        XCTAssertTrue(board.waitForExistence(timeout: 5), "3D board should reappear after toggling back")
        switchBoard(app)
        XCTAssertTrue(board2D.waitForExistence(timeout: 5), "2D board should reappear")

        resignLocalMatch(app)

        let resultTitle = app.descendants(matching: .any)["resultTitle"].firstMatch
        XCTAssertTrue(resultTitle.waitForExistence(timeout: 5), "MatchResultView should appear after resign")
        settle(1.0)
        shot("25-result")
    }
}

/// Phase 6 Fast Flow: launch → Play hub → one tap → draft, and one tap from result to the next game.
final class FlowUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-flowTiming"]
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// In-app tap → intro-lifted time (ms), free of XCUITest polling overhead.
    /// In-app report "<total> appear=<ms> ready=<ms> <phases>" (see FlowTiming).
    private func inAppFlowReport(file: StaticString = #filePath, line: UInt = #line) -> (ms: Int, report: String)? {
        let t = app.staticTexts["flowTapToPlayableMs"].firstMatch
        guard t.waitForExistence(timeout: 5) else {
            XCTFail("flowTapToPlayableMs not in the tree", file: file, line: line)
            return nil
        }
        func total() -> Int? { t.label.split(separator: " ").first.flatMap { Int($0) } }
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline, total() == nil { Thread.sleep(forTimeInterval: 0.1) }
        guard let ms = total() else {
            XCTFail("flow timing label is '\(t.label)'", file: file, line: line)
            return nil
        }
        return (ms, t.label)
    }

    /// Puts the whole report into screenshot names, which the CI job log and the sheet index list
    /// (xcbeautify drops `print`). Split over several shots because file names are limited in length.
    private func shotReport(_ name: String, _ report: String?) {
        var chunks: [String] = []
        for entry in (report ?? "none").split(separator: " ").map(String.init) {
            if let last = chunks.last, last.count + entry.count < 110 {
                chunks[chunks.count - 1] = "\(last)_\(entry)"
            } else {
                chunks.append(entry)
            }
        }
        for (i, chunk) in chunks.enumerated() { shot("\(name)-\(i + 1)-\(chunk)") }
    }

    /// Takes the first offer until the draft overlay closes.
    private func clearDraft() {
        let draft = app.descendants(matching: .any)["draftOverlay"].firstMatch
        for _ in 0..<3 {
            let choose = app.buttons["draftChoose"].firstMatch
            guard choose.waitForExistence(timeout: 2) else { break }
            choose.tap()
            Thread.sleep(forTimeInterval: 0.9)
        }
        let gone = Date().addingTimeInterval(8)
        while draft.exists && Date() < gone { Thread.sleep(forTimeInterval: 0.2) }
    }

    /// Something the player can act on: the draft overlay, or the board HUD once the intro is down.
    private func waitForPlayable(timeout: TimeInterval) -> Bool {
        let draft = app.descendants(matching: .any)["draftOverlay"].firstMatch
        let intro = app.descendants(matching: .any)["matchIntro"].firstMatch
        let menu = app.buttons["matchMenu"].firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if draft.exists && !intro.exists { return true }
            if menu.exists && menu.isHittable && !intro.exists { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return false
    }

    func testOneTapToBoard() {
        let play = app.buttons["playButton"]
        XCTAssertTrue(play.waitForExistence(timeout: 15), "app opens on the Play hub")
        Thread.sleep(forTimeInterval: 1.5)   // warm: piece templates preload at launch
        shot("30-hub")
        let start = Date()
        play.tap()
        XCTAssertTrue(waitForPlayable(timeout: 6), "one tap reaches the draft or board")
        let wall = Date().timeIntervalSince(start)
        shot("31-first-playable")
        clearDraft()
        let timing = inAppFlowReport()
        print("FLOW tap-to-playable in-app=\(timing?.report ?? "n/a") xcuitest-wall=\(String(format: "%.2f", wall)) s")
        XCTAssertNotNil(timing, "in-app flow timing should be exposed")
        shotReport("34-timing", timing?.report)
        // 1.5 s is the warm on-device target (checked on device). The CI simulator renders
        // RealityKit in software; spec 6c bounds it at 8 s there.
        if let ms = timing?.ms { XCTAssertLessThanOrEqual(ms, 8_000, "tap Play → playable took \(ms) ms in-app: \(timing?.report ?? "")") }
    }

    func testResultToNextGameIsOneTap() {
        let play = app.buttons["playButton"]
        XCTAssertTrue(play.waitForExistence(timeout: 15), "hub")
        XCTAssertFalse(app.buttons["seg-Ranked"].exists, "Ranked is switched off")
        app.buttons["seg-Casual"].tap()
        Thread.sleep(forTimeInterval: 0.6)
        play.tap()
        XCTAssertTrue(waitForPlayable(timeout: 10), "casual match reaches draft/board")
        clearDraft()
        // The Resign menu path is covered by the screenshot tour; here we only need the result screen.
        let resign = app.buttons["uiTestResign"].firstMatch
        XCTAssertTrue(resign.waitForExistence(timeout: 8), "test resign control after draft")
        resign.tap()
        let next = app.buttons["playAgain"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 8), "result screen")
        XCTAssertTrue(next.label.contains("Rematch"), "casual result offers a rematch, got \(next.label)")
        Thread.sleep(forTimeInterval: 1.5) // the staged buttons fade in
        shot("32-result-next")
        next.tap()
        XCTAssertTrue(waitForPlayable(timeout: 8), "next match starts with one tap")
        shot("33-next-match")
        clearDraft()
        shotReport("35-next-timing", inAppFlowReport()?.report)
    }
}

/// Slice 4b: augment draft overlay on the fixed UI-test match with drafts enabled.
final class DraftOverlayUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-uiTestMatch", "-uiTestDraft"]
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func settle(_ seconds: TimeInterval = 0.8) {
        Thread.sleep(forTimeInterval: seconds)
    }

    func testDraftPickClosesOverlay() {
        let overlay = app.otherElements["draftOverlay"]
        XCTAssertTrue(overlay.waitForExistence(timeout: 20), "draft overlay should open at match start")
        let card = app.buttons["draftCard-0"]
        XCTAssertTrue(card.waitForExistence(timeout: 5), "first draft card should be visible")
        settle()
        shot("20-draft")

        card.tap()
        settle()
        XCTAssertTrue(overlay.exists, "a tap on a card picks nothing")
        pickCard(0, app)
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: overlay)
        waitForExpectations(timeout: 10)
        settle()
        shot("20b-after-pick")

        XCTAssertTrue(app.buttons["ownCard-0"].firstMatch.waitForExistence(timeout: 5), "the picked card stands under the board")
        openMatchMenu(app)
        XCTAssertTrue(app.descendants(matching: .any)["augmentSlot-0"].firstMatch.waitForExistence(timeout: 5),
                      "the card is in the match menu")
        shot("26-menu-card")
    }

    /// Swipes only turn the page; "Choose" takes the card they end on.
    func testSwipesTurnThePageAndChooseTakesTheCardInTheMiddle() {
        app.terminate()
        app.launchArguments = ["-demo", "-uiTestMatch", "-uiTestSilver"]
        app.launch()
        let cards = (0..<3).map { app.buttons["draftCard-\($0)"].firstMatch }
        let row = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        func swipe(_ dx: CGFloat, to slot: Int) {
            row.withOffset(CGVector(dx: -dx / 2, dy: 0)).press(forDuration: 0.02, thenDragTo: row.withOffset(CGVector(dx: dx / 2, dy: 0)))
            let end = Date().addingTimeInterval(5)
            while !cards[slot].isSelected, Date() < end { Thread.sleep(forTimeInterval: 0.1) }
            XCTAssertTrue(cards[slot].isSelected, "card \(slot) is in the middle")
        }
        XCTAssertTrue(cards[0].waitForExistence(timeout: 20), "the draft offers cards")
        settle()
        shot("28-draft-first")
        swipe(-180, to: 1)
        settle()
        shot("28-draft-second")
        swipe(-180, to: 2)
        settle()
        shot("28-draft-last")
        swipe(180, to: 1)
        XCTAssertTrue(app.otherElements["draftOverlay"].exists, "swipes pick nothing")
        let name = String(cards[1].label.prefix { $0 != "," })
        XCTAssertEqual(app.buttons["draftChoose"].firstMatch.label, "Choose \(name)")
        reroll(1, app)
        shot("28-draft-rerolled")
        let taken = String(cards[1].label.prefix { $0 != "," })
        XCTAssertNotEqual(name, taken, "another card")
        XCTAssertFalse(app.buttons["draftReroll-1"].firstMatch.isEnabled, "one reroll for each card")
        pickCard(1, app)
        let own = app.buttons["ownCard-0"].firstMatch
        XCTAssertTrue(own.waitForExistence(timeout: 10))
        XCTAssertEqual(own.label, taken)
    }

    func testDraftAtTheLargestText() {
        app.terminate()
        app.launchArguments = ["-demo", "-uiTestMatch", "-uiTestDraft", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.buttons["draftChoose"].firstMatch.waitForExistence(timeout: 20))
        settle(1.5)
        shot("28-draft-large-text")
        XCTAssertTrue(app.frame.contains(app.buttons["draftChoose"].firstMatch.frame), "the button is on the screen")
    }

    /// The sheen of a Gold or Prismatic card must not stretch the card over its neighbour.
    func testEveryGoldCardPicksItself() { assertEveryCardPicksItself(style: "goldRush") }

    func testEveryPrismaticCardPicksItself() { assertEveryCardPicksItself(style: "prismaticChaos") }

    /// A small pool offers two cards, a larger one three.
    private func assertEveryCardPicksItself(style: String) {
        var slot = 0, offered = 2
        while slot < offered {
            offered = assertCardPicksItself(slot, style: style)
            slot += 1
        }
    }

    /// Opens a draft and picks one card; returns how many were offered. A test aims at the middle
    /// of the reported frame.
    private func assertCardPicksItself(_ slot: Int, style: String) -> Int {
        app.terminate()
        app.launchArguments = ["-demo", "-uiTestMatch", "-uiTestDraftStyle", style]
        app.launch()
        XCTAssertTrue(app.buttons["draftCard-1"].waitForExistence(timeout: 20), "the draft offers cards")
        settle()
        let cards = (0..<3).map { app.buttons["draftCard-\($0)"] }.filter(\.exists)
        for _ in 0..<4 {
            let frames = cards.map(\.frame)
            for (left, right) in zip(frames, frames.dropFirst()) {
                XCTAssertLessThanOrEqual(left.maxX, right.minX + 1, "cards reach over each other: \(frames)")
            }
            settle(0.4)
        }
        let name = String(cards[slot].label.prefix { $0 != "," })
        let overlay = app.otherElements["draftOverlay"]
        showCard(slot, app)
        shot("28-\(style)-\(slot)")
        pickCard(slot, app)
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: overlay)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed, "the draft closes")
        openMatchMenu(app)
        let owned = app.descendants(matching: .any)["augmentSlot-0"].firstMatch
        XCTAssertTrue(owned.waitForExistence(timeout: 5) && owned.label.hasPrefix(name),
                      "card \(slot), \(name), was chosen; the match has \(owned.exists ? owned.label : "none")")
        return cards.count
    }

    func testSilverRushOffersThreeSilverCards() {
        app.terminate()
        app.launchArguments = ["-demo", "-uiTestMatch", "-uiTestSilver"]
        app.launch()

        let overlay = app.otherElements["draftOverlay"]
        XCTAssertTrue(overlay.waitForExistence(timeout: 20), "draft overlay should open at match start")
        for slot in 0..<3 {
            let card = app.buttons["draftCard-\(slot)"]
            XCTAssertTrue(card.waitForExistence(timeout: 5), "Silver Rush should offer 3 cards")
            XCTAssertTrue(card.label.localizedCaseInsensitiveContains("silver"), "card \(slot): \(card.label)")
        }
        settle()
        shot("27-silver-draft")

        pickCard(0, app)
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: overlay)
        waitForExpectations(timeout: 10)

        let ready = app.staticTexts["uiTestBoardReady"]
        expectation(for: NSPredicate(format: "label == 'ready'"), evaluatedWith: ready)
        waitForExpectations(timeout: 20)
        let play = app.buttons["uiTestPlayE2E4"]
        XCTAssertTrue(play.isHittable, "board controls should be usable after the pick")
        play.tap()
        settle(2)
        shot("27b-silver-board")
    }
}

/// Slice 7d: the big moments on a scripted ranked win (`-uiTestMate`). Moments are photographed in
/// bursts and never asserted: a slow simulator may miss them.
/// Run via -only-testing:AugmentedChessUITests/BigMomentsUITests.
final class BigMomentsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-uiTestMatch", "-uiTestMate"]
        app.launch()
    }

    /// Screen, not `app`, so a burst doesn't wait for an accessibility snapshot between shots.
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func burst(_ name: String, count: Int = 3, every seconds: TimeInterval = 0.2) {
        for i in 1...count {
            shot("\(name)-\(i)")
            Thread.sleep(forTimeInterval: seconds)
        }
    }

    private func waitForLabel(_ element: XCUIElement, timeout: TimeInterval, _ matches: (String) -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists && matches(element.label) { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return false
    }

    private func waitForBoard(_ message: String) {
        let ready = app.staticTexts["uiTestBoardReady"].firstMatch
        XCTAssertTrue(waitForLabel(ready, timeout: 25) { $0 == "ready" }, message)
    }

    /// Next Match shows the intro first: wait until the old board's "ready" is gone, then for the new one.
    private func waitForNextBoard() {
        let ready = app.staticTexts["uiTestBoardReady"].firstMatch
        _ = waitForLabel(ready, timeout: 2) { $0 != "ready" }
        waitForBoard("next match becomes playable")
        let menu = app.buttons["matchMenu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5) && menu.isHittable, "match menu usable in the next match")
    }

    private func waitForReply() {
        let pill = app.descendants(matching: .any)["turnPill"].firstMatch
        XCTAssertTrue(waitForLabel(pill, timeout: 15) { $0.contains("Turn 2") }, "scripted reply is played")
        Thread.sleep(forTimeInterval: 0.9)
    }

    private func assertVictory() {
        let title = app.descendants(matching: .any)["resultTitle"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 15), "result screen after the checkmate")
        XCTAssertEqual(title.label, "VICTORY!")
    }

    func testMateOn3DBoard() {
        let board = app.descendants(matching: .any)["board3D"].firstMatch
        XCTAssertTrue(board.waitForExistence(timeout: 15), "3D board should appear")
        waitForBoard("scripted match is playable")
        let lastTap = app.staticTexts["uiTestLastTap"].firstMatch
        let frame = board.frame
        func point(_ file: Int, _ rank: Int) -> XCUICoordinate {
            board.coordinate(withNormalizedOffset: normalizedBoardPoint(file: file, rank: rank, in: frame))
        }
        let f7 = point(5, 6)
        let f8 = point(5, 7)

        assertBoardTap(board, lastTapLabel: lastTap, file: 7, rank: 4, expected: "h5")
        f7.tap()
        burst("40-check")
        waitForReply()

        assertBoardTap(board, lastTapLabel: lastTap, file: 5, rank: 6, expected: "f7")
        f8.tap()
        // Runs on into the ceremony: confetti and the staged entrance.
        burst("41-topple", count: 8)
        assertVictory()
        Thread.sleep(forTimeInterval: 3)
        shot("43-win-final")

        let next = app.buttons["playAgain"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 8), "Next Match button")
        next.tap()
        waitForNextBoard()
        Thread.sleep(forTimeInterval: 0.8)
        shot("44-after-mate-next")
    }

    func testMateOn2DBoard() {
        waitForBoard("scripted match is playable")
        switchBoard(app)
        let board = app.descendants(matching: .any)["board2D"].firstMatch
        XCTAssertTrue(board.waitForExistence(timeout: 5), "2D board should appear")
        Thread.sleep(forTimeInterval: 0.8)
        let lastTap = app.staticTexts["uiTestLastTap"].firstMatch

        assertBoard2DTap(board, lastTapLabel: lastTap, file: 7, rank: 4, expected: "h5")
        assertBoard2DTap(board, lastTapLabel: lastTap, file: 5, rank: 6, expected: "f7")
        waitForReply()
        assertBoard2DTap(board, lastTapLabel: lastTap, file: 5, rank: 6, expected: "f7")
        board.coordinate(withNormalizedOffset: CGVector(dx: 5.5 / 8, dy: 0.5 / 8)).tap()
        burst("45-topple-2d", count: 6)
        assertVictory()
    }
}

extension XCTestCase {
    /// Walks the Play hub's three modes and the setup sheet, with screenshots.
    func hubModes(settle: (TimeInterval) -> Void) {
        let app = XCUIApplication()
        func shot(_ name: String) {
            let a = XCTAttachment(screenshot: app.screenshot())
            a.name = name
            a.lifetime = .keepAlways
            add(a)
        }
        XCTAssertFalse(app.buttons["seg-Ranked"].exists, "Ranked is switched off")

        app.buttons["seg-Casual"].tap()
        settle(0.8)
        XCTAssertTrue(app.buttons["playButton"].label.contains("Pip"), "A new player starts against the lowest bot")
        shot("11-hub-casual")
        let card = app.buttons["modeCard"]
        XCTAssertTrue(card.waitForExistence(timeout: 3), "Casual mode card")
        card.tap()
        XCTAssertTrue(app.buttons["sheetPlay"].waitForExistence(timeout: 5), "Setup sheet opens")
        settle(1.0)
        shot("13-setup-sheet")
        // Pip is the first card, so the row cannot centre it: neither a tap nor a scroll may land on Nell.
        app.buttons["bot-nell"].tap()
        settle(0.8)
        app.buttons["bot-pip"].tap()
        settle(0.8)
        let nell = app.buttons["bot-nell"].frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let right = origin.withOffset(CGVector(dx: nell.midX, dy: nell.midY))
        let left = origin.withOffset(CGVector(dx: nell.midX - 110, dy: nell.midY))
        right.press(forDuration: 0.05, thenDragTo: left)
        settle(0.8)
        left.press(forDuration: 0.05, thenDragTo: right)
        settle(0.8)
        app.buttons["closeSheet"].tap()
        settle(0.8)
        XCTAssertTrue(app.buttons["playButton"].label.contains("Pip"), "The picked bot stays picked after a scroll")

        app.buttons["seg-Friend Duel"].tap()
        settle(0.8)
        shot("12-hub-duel")
    }

    // MARK: - Board taps

    /// Middle of a square on the 3D board, as a fraction of the board view (White at the bottom).
    func normalizedBoardPoint(file: Int, rank: Int, in frame: CGRect) -> CGVector {
        let at = GardenSeat.squareCentre(file: file, rank: rank)
        guard let p = GardenSeat.screenPoint(boardX: at.x, boardZ: at.z, size: frame.size) else {
            XCTFail("no screen point for file \(file) rank \(rank) in \(frame)")
            return CGVector(dx: 0.5, dy: 0.5)
        }
        return CGVector(dx: p.x, dy: p.y)
    }

    func assertBoardTap(
        _ board: XCUIElement,
        lastTapLabel: XCUIElement,
        file: Int,
        rank: Int,
        expected: String
    ) {
        let frame = board.frame
        let norm = normalizedBoardPoint(file: file, rank: rank, in: frame)
        board.coordinate(withNormalizedOffset: norm).tap()
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline && lastTapLabel.label != expected {
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertEqual(
            lastTapLabel.label,
            expected,
            "Tap at \(expected) (norm=\(norm), frame=\(frame)) hit \(lastTapLabel.label)"
        )
    }

    func assertBoard2DTap(
        _ board: XCUIElement,
        lastTapLabel: XCUIElement,
        file: Int,
        rank: Int,
        expected: String
    ) {
        let norm = CGVector(
            dx: (Double(file) + 0.5) / 8.0,
            dy: (Double(7 - rank) + 0.5) / 8.0
        )
        board.coordinate(withNormalizedOffset: norm).tap()
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline && lastTapLabel.label != expected {
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertEqual(
            lastTapLabel.label,
            expected,
            "2D tap at \(expected) (norm=\(norm), frame=\(board.frame)) hit \(lastTapLabel.label)"
        )
    }
}
