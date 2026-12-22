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
        app.buttons["tier-All"].tap()
        settle(0.6)

        let card = app.buttons["card-ricochetBishops"].firstMatch
        if card.waitForExistence(timeout: 3) { card.tap() } else { app.descendants(matching: .any)["card-ricochetBishops"].firstMatch.tap() }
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

    private func normalizedBoardPoint(
        file: Int,
        rank: Int,
        pitchDeg: Double,
        distance: Double,
        aspect: Double
    ) -> CGVector {
        let lookAtZ = 0.04
        let pitch = pitchDeg * .pi / 180.0
        let camY = distance * sin(pitch)
        let camZ = lookAtZ + distance * cos(pitch)
        let fwdY = -sin(pitch)
        let fwdZ = -cos(pitch)
        let upY = cos(pitch)
        let upZ = -sin(pitch)
        let tanHalfY = tan(20.0 * .pi / 180.0)
        let tanHalfX = tanHalfY * aspect

        let x = (Double(file) - 3.5) * 0.12
        let z = (3.5 - Double(rank)) * 0.12
        let dy = -camY
        let dz = z - camZ
        let cx = x
        let cy = dy * upY + dz * upZ
        let cz = dy * fwdY + dz * fwdZ
        let ndcX = (cx / cz) / tanHalfX
        let ndcY = (cy / cz) / tanHalfY
        return CGVector(dx: (ndcX + 1.0) * 0.5, dy: (1.0 - ndcY) * 0.5)
    }

    private func assertBoardTap(
        _ board: XCUIElement,
        lastTapLabel: XCUIElement,
        file: Int,
        rank: Int,
        expected: String,
        pitchDeg: Double,
        distance: Double
    ) {
        let frame = board.frame
        let aspect = Double(frame.width / max(frame.height, 1))
        let norm = normalizedBoardPoint(
            file: file,
            rank: rank,
            pitchDeg: pitchDeg,
            distance: distance,
            aspect: aspect
        )
        board.coordinate(withNormalizedOffset: norm).tap()
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline && lastTapLabel.label != expected {
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertEqual(
            lastTapLabel.label,
            expected,
            "Tap at \(expected) (pitch=\(pitchDeg), norm=\(norm), frame=\(frame)) hit \(lastTapLabel.label)"
        )
    }

    private func assertBoard2DTap(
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
        assertBoardTap(board, lastTapLabel: lastTap, file: 0, rank: 7, expected: "a8", pitchDeg: 57, distance: 3.68)
        assertBoardTap(board, lastTapLabel: lastTap, file: 7, rank: 7, expected: "h8", pitchDeg: 57, distance: 3.68)
        assertBoardTap(board, lastTapLabel: lastTap, file: 0, rank: 0, expected: "a1", pitchDeg: 57, distance: 3.68)
        assertBoardTap(board, lastTapLabel: lastTap, file: 7, rank: 0, expected: "h1", pitchDeg: 57, distance: 3.68)
        assertBoardTap(board, lastTapLabel: lastTap, file: 4, rank: 0, expected: "e1", pitchDeg: 57, distance: 3.68)
        assertBoardTap(board, lastTapLabel: lastTap, file: 4, rank: 2, expected: "e3", pitchDeg: 57, distance: 3.68)
        // Play 1. e4 directly by tapping e2 (behind e1 King) then e4 on the 3D board.
        assertBoardTap(board, lastTapLabel: lastTap, file: 4, rank: 1, expected: "e2", pitchDeg: 57, distance: 3.68)
        assertBoardTap(board, lastTapLabel: lastTap, file: 4, rank: 3, expected: "e4", pitchDeg: 57, distance: 3.68)
        settle(0.55)
        shot("22-after-move")

        // Wait up to 6 s for bot reply (Thinking... disappears and Turn 2 begins).
        let thinking = app.staticTexts["Thinking..."].firstMatch
        let turnPill = app.descendants(matching: .any)["turnPill"].firstMatch
        let deadline = Date().addingTimeInterval(6.0)
        while Date() < deadline {
            let stillThinking = thinking.exists
            let label = turnPill.exists ? turnPill.label : ""
            if !stillThinking && label.contains("Turn 2") {
                break
            }
            Thread.sleep(forTimeInterval: 0.15)
        }
        XCTAssertFalse(thinking.exists, "Bot should finish thinking within 6s")
        XCTAssertTrue(turnPill.label.contains("Turn 2"), "Real 3D board taps e2->e4 should advance to Turn 2, got: \(turnPill.label)")
        settle(0.9)
        shot("23-bot-replied")

        let cameraToggle = app.buttons["cameraToggle"].firstMatch
        XCTAssertTrue(cameraToggle.waitForExistence(timeout: 5), "cameraToggle should exist")
        cameraToggle.tap()
        let board2D = app.descendants(matching: .any)["board2D"].firstMatch
        XCTAssertTrue(board2D.waitForExistence(timeout: 5), "2D top-down board should appear")
        settle(0.6)
        shot("24-top-down")

        // Verify 2D Top-Down touch sync at opposite corners and center.
        assertBoard2DTap(board2D, lastTapLabel: lastTap, file: 0, rank: 7, expected: "a8")
        assertBoard2DTap(board2D, lastTapLabel: lastTap, file: 7, rank: 0, expected: "h1")
        assertBoard2DTap(board2D, lastTapLabel: lastTap, file: 4, rank: 3, expected: "e4")

        // Verify round-trip toggle back to 3D restores board3D.
        cameraToggle.tap()
        XCTAssertTrue(board.waitForExistence(timeout: 5), "3D board should reappear after toggling back")
        cameraToggle.tap()
        XCTAssertTrue(board2D.waitForExistence(timeout: 5), "2D board should reappear")

        let menu = app.buttons["matchMenu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "matchMenu should exist")
        menu.tap()

        let resignMenu = app.buttons["Resign"].firstMatch
        XCTAssertTrue(resignMenu.waitForExistence(timeout: 5), "Resign menu item should exist")
        resignMenu.tap()

        let confirmResign = app.buttons["Resign Match"].firstMatch
        XCTAssertTrue(confirmResign.waitForExistence(timeout: 5), "Resign confirmation should appear")
        confirmResign.tap()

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
    /// In-app report "<total> appear=<ms> ready=<ms>" (see FlowTiming).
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

    /// Takes the first offer until the draft overlay closes.
    private func clearDraft() {
        let draft = app.descendants(matching: .any)["draftOverlay"].firstMatch
        for _ in 0..<3 {
            let card = app.buttons["draftCard-0"].firstMatch
            guard card.waitForExistence(timeout: 2) else { break }
            card.tap()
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
        // Name carries the numbers into the CI sheet index.
        shot("34-timing-\((timing?.report ?? "none").replacingOccurrences(of: " ", with: "_"))")
        // 1.5 s is the warm on-device target (checked on device). The CI simulator renders
        // RealityKit in software; spec 6c bounds it at 8 s there.
        if let ms = timing?.ms { XCTAssertLessThanOrEqual(ms, 8_000, "tap Play → playable took \(ms) ms in-app") }
    }

    func testResultToNextGameIsOneTap() {
        let play = app.buttons["playButton"]
        XCTAssertTrue(play.waitForExistence(timeout: 15), "hub")
        app.buttons["seg-Ranked"].tap()
        Thread.sleep(forTimeInterval: 0.6)
        play.tap()
        XCTAssertTrue(waitForPlayable(timeout: 10), "ranked match reaches draft/board")
        clearDraft()
        let menu = app.buttons["matchMenu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 8), "match menu after draft")
        let resign = app.buttons["Resign"].firstMatch
        for _ in 0..<3 where !resign.exists {
            menu.tap()
            _ = resign.waitForExistence(timeout: 3)
        }
        // The menu animates open; tap only once the item has a valid hit point.
        let ready = Date().addingTimeInterval(3)
        while !resign.isHittable && Date() < ready { Thread.sleep(forTimeInterval: 0.1) }
        // SwiftUI menu items can report an invalid activation point while visible; tap the frame.
        if resign.isHittable { resign.tap() } else { resign.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        let confirm = app.buttons["Resign Match"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "resign confirmation")
        confirm.tap()
        let next = app.buttons["playAgain"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 8), "result screen")
        XCTAssertTrue(next.label.contains("Next Match"), "ranked result offers the next match, got \(next.label)")
        shot("32-result-next")
        next.tap()
        XCTAssertTrue(waitForPlayable(timeout: 8), "next match starts with one tap")
        shot("33-next-match")
        clearDraft()
        shot("35-next-timing-\((inAppFlowReport()?.report ?? "none").replacingOccurrences(of: " ", with: "_"))")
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
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: overlay)
        waitForExpectations(timeout: 10)
        settle()
        shot("20b-after-pick")

        let slot = app.descendants(matching: .any)["augmentSlot-0"]
        XCTAssertTrue(slot.waitForExistence(timeout: 5), "owned augment slot should appear in the bottom HUD")
        settle(0.4)
        shot("26-hud-slots")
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
        app.buttons["seg-Ranked"].tap()
        settle(0.8)
        XCTAssertTrue(app.buttons["playButton"].label.contains("Ranked"), "Play button follows the mode")
        shot("09-hub-ranked")

        app.buttons["seg-Casual"].tap()
        settle(0.8)
        shot("11-hub-casual")
        let card = app.buttons["modeCard"]
        XCTAssertTrue(card.waitForExistence(timeout: 3), "Casual mode card")
        card.tap()
        XCTAssertTrue(app.buttons["sheetPlay"].waitForExistence(timeout: 5), "Setup sheet opens")
        settle(1.0)
        shot("13-setup-sheet")
        app.buttons["closeSheet"].tap()
        settle(0.8)

        app.buttons["seg-Friend Duel"].tap()
        settle(0.8)
        shot("12-hub-duel")
    }
}
