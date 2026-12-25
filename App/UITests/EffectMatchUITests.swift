import XCTest

/// Card effects in matches a player starts himself: no gallery, no frozen moments. `-fxReport` only makes
/// readable what the 3D board draws (see EffectReport); `-flowTiming` adds the resign control.
/// Nothing is asked of the app while a clip runs, so a film of the run shows it at its real speed.
final class EffectMatchUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true   // a film without effects shows the whole match too
        app = XCUIApplication()
    }

    private func launch(_ arguments: [String]) {
        app.launchArguments = ["-demo", "-fxReport"] + arguments
        app.launch()
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// Pictures also mark the moments of a film: the manifest has the time of each.
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    // MARK: Report

    private func report() -> [String: String] {
        let probe = app.staticTexts["effectReport"].firstMatch
        guard probe.exists else { return [:] }
        return Dictionary(probe.label.split(separator: " ").map {
            let pair = $0.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            return (pair[0], pair.count > 1 ? pair[1] : "")
        }, uniquingKeysWith: { $1 })
    }

    private func names(_ key: String) -> [String] { (report()[key] ?? "").split(separator: ",").map(String.init) }

    private func wait(_ timeout: TimeInterval, _ what: String, line: UInt = #line, until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if done() { return }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date() < deadline
        shot("failed-line-\(line)")
        XCTFail("\(what); effects report: \(report())", line: line)
    }

    private func assertRunning(board: Int, _ when: String, line: UInt = #line) {
        wait(20, "3D board \(board) stands \(when)", line: line) { report()["board"] == "\(board)" }
        wait(8, "effects run \(when)", line: line) { report()["starts"] == "1" }
    }

    /// The clip ran, and nothing cut it off before `seconds`.
    private func assertPlayed(_ clip: String, atLeast seconds: Double, line: UInt = #line) {
        wait(5, "\(clip) plays for \(seconds) s", line: line) {
            names("played").contains { $0.hasPrefix(clip + "@") && (Double($0.dropFirst(clip.count + 1)) ?? 0) >= seconds }
        }
    }

    // MARK: Steps

    private func tapPlay() {
        let play = app.buttons["playButton"]
        XCTAssertTrue(play.waitForExistence(timeout: 15), "Play hub")
        app.buttons["seg-Casual"].tap()
        Thread.sleep(forTimeInterval: 3)   // the piece models load at launch
        play.tap()
    }

    /// The setup sheet, as a player uses it.
    private func tapPlay(style: String, side: String) {
        XCTAssertTrue(app.buttons["playButton"].waitForExistence(timeout: 15), "Play hub")
        app.buttons["seg-Casual"].tap()
        Thread.sleep(forTimeInterval: 3)
        app.buttons["modeCard"].firstMatch.tap()
        XCTAssertTrue(app.buttons["sheetPlay"].waitForExistence(timeout: 5), "setup sheet")
        let draft = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", style)).firstMatch
        for _ in 0..<3 where !draft.isHittable { app.swipeUp() }
        draft.tap()
        let seat = app.buttons["seg-\(side)"].firstMatch
        for _ in 0..<3 where !seat.isHittable { app.swipeUp() }
        seat.tap()
        app.buttons["sheetPlay"].firstMatch.tap()
    }

    private func leaveMatch() {
        app.buttons["matchClose"].firstMatch.tap()
        let leave = app.buttons["Leave Match"].firstMatch
        XCTAssertTrue(leave.waitForExistence(timeout: 5), "leave dialog")
        leave.tap()
    }

    /// Offers are random in a normal match: rerolls, then new matches, until the card is there.
    /// Returns which board that is.
    private func openMatch(offering card: String, style: String) -> Int {
        let offered = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'draftCard-' AND label CONTAINS %@", card)).firstMatch
        for board in 1...6 {
            tapPlay(style: style, side: "White")
            waitForDraft()
            for slot in 0..<3 where !offered.exists {
                let reroll = app.buttons["draftReroll-\(slot)"].firstMatch
                guard reroll.exists, reroll.isEnabled else { continue }
                reroll.tap()
                Thread.sleep(forTimeInterval: 1.2)
            }
            if offered.exists { return board }
            app.buttons["draftCard-0"].firstMatch.tap()
            wait(15, "the draft closes") { !element("draftOverlay").exists }
            leaveMatch()
        }
        XCTFail("\(card) was never offered")
        return 0
    }

    private func waitForDraft(line: UInt = #line) {
        let card = app.buttons["draftCard-0"].firstMatch
        wait(30, "a draft opens", line: line) { card.exists && card.isHittable && !element("matchIntro").exists }
        Thread.sleep(forTimeInterval: 0.8)
    }

    /// Takes a card (by name, else the first) and checks that the board plays its pick and shows its look.
    @discardableResult
    private func pick(_ card: String? = nil, film: String, line: UInt = #line) -> String {
        waitForDraft(line: line)
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'draftCard-'"))
        let button = card.map { cards.matching(NSPredicate(format: "label CONTAINS %@", $0)).firstMatch } ?? cards.firstMatch
        XCTAssertTrue(button.exists, "\(card ?? "a card") is offered", line: line)
        let title = button.label.lowercased().filter { !$0.isWhitespace }
        shot("\(film)-pick-tap")
        // Below the card's info button, where a finger goes: on Gold and Prismatic cards a tap on the element misses.
        let info = app.buttons[button.identifier.replacingOccurrences(of: "Card", with: "Info")].firstMatch
        print("card \(button.identifier): frame \(button.frame), info button \(info.frame), window \(app.frame)")
        info.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: -40, dy: 90)).tap()
        Thread.sleep(forTimeInterval: 6)
        shot("\(film)-look")
        var shown = ""
        wait(3, "the look or pick of '\(title)' was on the board", line: line) {
            let seen = names("looks") + names("played")
            shown = seen.compactMap { $0.split(whereSeparator: { ":@".contains($0) }).first.map(String.init) }
                .first { $0.hasPrefix("own.") && title.contains($0.dropFirst(4).lowercased()) } ?? ""
            return !shown.isEmpty
        }
        let waits = names("played").contains { $0.hasPrefix("\(shown):waiting") }
        // The shortest pick (Sidestep) is 0.7 s long; the report counts from frame to frame, so allow three frames.
        assertPlayed("\(shown):\(waits ? "waiting" : "pick")", atLeast: 0.65, line: line)
        return shown
    }

    private func tapSquare(_ file: Int, _ rank: Int) {
        let board = element("board3D")
        board.coordinate(withNormalizedOffset: normalizedBoardPoint(file: file, rank: rank, in: board.frame)).tap()
    }

    private func move(_ from: (Int, Int), _ to: (Int, Int)) {
        tapSquare(from.0, from.1)
        Thread.sleep(forTimeInterval: 0.6)
        tapSquare(to.0, to.1)
    }

    private func throughTheFlatBoard(film: String, board: Int, shows look: String, line: UInt = #line) {
        app.buttons["cameraToggle"].firstMatch.tap()
        XCTAssertTrue(element("board2D").waitForExistence(timeout: 5), "2D board", line: line)
        Thread.sleep(forTimeInterval: 1)
        shot("\(film)-2D")
        app.buttons["cameraToggle"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 2)
        shot("\(film)-back-in-3D")
        assertRunning(board: board, "after 2D to 3D", line: line)
        wait(5, "\(look) is back after 2D to 3D", line: line) { names("looks").contains(look) }
    }

    // MARK: Matches started by a tap

    func testFirstMatchAfterLaunch() {
        launch([])
        tapPlay()
        assertRunning(board: 1, "in the first match after launch")
        pick(film: "60-first")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1.5)
        app.activate()
        XCTAssertTrue(element("board3D").waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        shot("60-first-back-from-home")
        assertRunning(board: 1, "back from the home screen")
    }

    /// The bot opens the game: its move must not cut off what the draft brought.
    func testPickAsBlackIsNotCutOff() {
        launch([])
        tapPlay(style: "Silver Rush", side: "Black")
        pick(film: "61-black")
    }

    func testRematch() {
        launch(["-flowTiming"])
        tapPlay()
        waitForDraft()
        app.buttons["draftCard-0"].firstMatch.tap()
        wait(15, "the draft closes") { !element("draftOverlay").exists }
        app.buttons["uiTestResign"].firstMatch.tap()
        let again = app.buttons["playAgain"].firstMatch
        wait(12, "result screen") { again.exists && again.isHittable }
        Thread.sleep(forTimeInterval: 1.5)
        again.tap()
        pick(film: "62-rematch")
        assertRunning(board: 1, "in a rematch")
    }

    func testLeaveAndStartAnotherMatch() {
        launch([])
        tapPlay()
        waitForDraft()
        app.buttons["draftCard-0"].firstMatch.tap()
        wait(15, "the draft closes") { !element("draftOverlay").exists }
        leaveMatch()
        tapPlay()
        pick(film: "63-second")
        assertRunning(board: 2, "in the second match")
    }

    /// The bot answers at full speed: neither the pick nor the first use may be cut off by its move.
    func testFlankGuardInANormalMatch() {
        launch([])
        let board = openMatch(offering: "Flank Guard", style: "Silver Rush")
        XCTAssertEqual(pick("Flank Guard", film: "64-flank"), "own.flankGuard")
        throughTheFlatBoard(film: "64-flank", board: board + 1, shows: "own.flankGuard")
        shot("64-flank-use-tap")
        move((0, 0), (0, 2))
        Thread.sleep(forTimeInterval: 4)
        shot("64-flank-after-use")
        assertPlayed("own.flankGuard:use", atLeast: 0.4)
    }

    // MARK: Fixed matches, so the offers are known

    private func openFixedMatch(_ tier: String) {
        launch(["-uiTestMatch", "-uiTest\(tier)"])
        waitForDraft()
    }

    /// Offers: Reinforcements (rerolled: Twin Step), Forward March, Flank Guard.
    func testTwinStepPickLookAndUse() {
        openFixedMatch("Silver")
        app.buttons["draftReroll-0"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.2)
        XCTAssertEqual(pick("Twin Step", film: "65-twin"), "own.twinStep")
        app.buttons["twinStepPill"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.6)
        shot("65-twin-use-tap")
        move((3, 1), (3, 2))
        Thread.sleep(forTimeInterval: 0.6)
        move((4, 1), (4, 2))
        Thread.sleep(forTimeInterval: 4)
        shot("65-twin-after-use")
        assertPlayed("own.twinStep:use", atLeast: 0.4)
    }

    /// Gold: the Queen's first Knight jump.
    func testKnightlyMajestyPickLookAndUse() {
        openFixedMatch("Gold")
        XCTAssertEqual(pick("Knightly Majesty", film: "66-gold"), "own.knightlyMajesty")
        shot("66-gold-use-tap")
        move((3, 0), (4, 2))
        Thread.sleep(forTimeInterval: 4)
        shot("66-gold-after-use")
        assertPlayed("own.knightlyMajesty:use", atLeast: 0.6)
    }

    /// Prismatic: the King's first step of two squares.
    func testAscendedMonarchPickLookAndUse() {
        openFixedMatch("Prismatic")
        XCTAssertEqual(pick("Ascended Monarch", film: "67-prismatic"), "own.ascendedMonarch")
        move((4, 1), (4, 3))
        Thread.sleep(forTimeInterval: 6)
        shot("67-prismatic-use-tap")
        move((4, 0), (4, 2))
        Thread.sleep(forTimeInterval: 4)
        shot("67-prismatic-after-use")
        assertPlayed("own.ascendedMonarch:use", atLeast: 0.7)
    }
}
