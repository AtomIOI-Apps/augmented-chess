import XCTest

/// Pictures of the new cards on both boards, from fixed matches (`-uiTestCards`). The 3D board
/// reports whether every piece stands on the square the position says.
final class CardBoardUITests: XCTestCase {
    private var app: XCUIApplication!
    private var flipped = false

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
    }

    // MARK: Helpers

    private func open(_ match: String, _ options: String..., flipped: Bool = false, waits: Bool = true) {
        self.flipped = flipped
        app.launchArguments = ["-demo", "-uiTestMatch", "-uiTestCards", match] + options
        app.launch()
        if waits { waitFor("uiTestBoardReady", "label == 'ready'") }
        pause(0.5)
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func waitFor(_ id: String, _ format: String, timeout: TimeInterval = 25, line: UInt = #line) {
        // An XCTest expectation looks once a second; most states are there at once.
        let predicate = NSPredicate(format: format), item = element(id), end = Date().addingTimeInterval(timeout)
        while true {
            let there = item.exists
            if there || format.hasPrefix("exists"), predicate.evaluate(with: item) { return }
            guard Date() < end else { break }
            pause(0.1)
        }
        XCTFail("\(id): \(format), not \(item.exists ? item.label : "there")", line: line)
    }

    private func pause(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func burst(_ name: String, count: Int) {
        for i in 1...count { shot("\(name)-\(i)") }
    }

    /// Every piece on the 3D board stands where the position says.
    private func assertPlaced(line: UInt = #line) {
        waitFor("uiTestPlacement", "label == 'ok'", timeout: 6, line: line)
    }

    private func tap(_ squares: String...) {
        for name in squares {
            let codes = Array(name.utf8)
            let file = Int(codes[0]) - 97, rank = Int(codes[1]) - 49
            let flat = element("board2D")
            if flat.exists {
                let x = flipped ? 7 - file : file, y = flipped ? rank : 7 - rank
                flat.coordinate(withNormalizedOffset: CGVector(dx: (Double(x) + 0.5) / 8, dy: (Double(y) + 0.5) / 8)).tap()
            } else {
                let board = element("board3D")
                let at = GardenSeat.squareCentre(file: file, rank: rank, flipped: flipped)
                guard let p = GardenSeat.screenPoint(boardX: at.x, boardZ: at.z, size: board.frame.size) else {
                    return XCTFail("no screen point for \(name)")
                }
                board.coordinate(withNormalizedOffset: CGVector(dx: p.x, dy: p.y)).tap()
            }
            waitFor("uiTestLastTap", "label == '\(name)'", timeout: 2)
        }
    }

    private func press(_ id: String) {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.exists || button.waitForExistence(timeout: 5), "\(id) is there")
        button.tap()
    }

    private func switchBoard() {
        switchBoard(app)
        pause(0.9)
    }

    /// The scripted reply is on the board.
    private func waitForReply(turn: Int = 2) {
        waitFor("turnPill", "label CONTAINS 'Turn \(turn)'")
        pause(1)
    }

    // MARK: Captured pieces

    /// The widest counters on both sides, then one more capture.
    func testCaptureCounters() {
        let taken = "Player took 1 queen, 2 rooks, 2 bishops, 2 knights"
        for flat in [false, true] {
            let board = flat ? "2d" : "3d"
            if flat { open("captured", "-uiTestFlat") } else { open("captured") }
            waitFor("capturesBottom", "label == '\(taken), 7 pawns. 3 points ahead'")
            waitFor("capturesTop", "label == 'Elena took 1 queen, 2 rooks, 2 bishops, 1 knight, 7 pawns. 3 points behind'")
            let top = element("capturesTop").frame, bottom = element("capturesBottom").frame
            XCTAssertTrue(app.frame.contains(top) && app.frame.contains(bottom), "\(top) \(bottom)")
            XCTAssertLessThan(top.maxX, bottom.minX)
            XCTAssertLessThan(element("hudTop").frame.maxY, top.minY)
            shot("captures-\(board)-start")
            tap("e4", "d5")
            waitFor("capturesBottom", "label == '\(taken), 8 pawns. 4 points ahead'", timeout: 5)
            pause(1)
            shot("captures-\(board)-taken")
            app.terminate()
        }
    }

    /// Nothing is there before the first capture; then only the player who took something has a counter.
    func testTheFirstCapture() {
        open("toll")
        // White starts a Rook down and has taken nothing.
        waitFor("capturesBottom", "label == 'Player took nothing. 5 points behind'", timeout: 5)
        shot("captures-first-before")
        tap("e4", "d5")
        waitFor("capturesBottom", "label BEGINSWITH 'Player took 1 pawn'", timeout: 5)
        pause(1)
        shot("captures-first-after")
    }

    // MARK: Check and Sixfold Check

    /// White's third check, with both flowers on the table and beside the flat board.
    func testCheckBriarAndSixfoldFlowers() {
        open("sixfold")
        shot("70-sixfold-3d-start")
        tap("f1", "b5")
        waitFor("checkLabel", "label == 'CHECK'", timeout: 3)
        burst("70-sixfold-3d-check", count: 5)
        waitForReply()
        shot("70-sixfold-3d-after")
        switchBoard()
        waitFor("sixfoldFlower-other", "label CONTAINS '4 of 6'")
        let hasRoom = app.frame.height > 700
        XCTAssertEqual(element("sixfoldFlower-own").exists, hasRoom, "the small phone shows the count on the card")
        if hasRoom { waitFor("sixfoldFlower-own", "label CONTAINS 'Your Sixfold flower: 3 of 6'") }
        shot("70-sixfold-2d")
    }

    func testCheckOnTheFlatBoard() {
        open("doublecheck")
        switchBoard()
        tap("e4", "f6")
        waitFor("checkLabel", "label == 'CHECK'", timeout: 3)
        shot("71-doublecheck-2d")
        waitForReply()
        // He stepped out of it.
        shot("71-doublecheck-2d-after")
    }

    /// Two vines, one from a Knight; the word over the King comes and goes.
    func testDoubleCheckInThreeD() {
        open("doublecheck")
        tap("e4", "f6")
        waitFor("checkLabel", "label == 'CHECK'", timeout: 3)
        // Before the pictures: the answer ends the check.
        XCTAssertTrue(element("board3D").value.map { "\($0)" }?.contains("Check. Black king on e8, attacked from") ?? false)
        burst("72-doublecheck-3d", count: 4)
        waitForReply()
        assertPlaced()
        shot("72-doublecheck-3d-after")
    }

    // MARK: Double Time

    func testDoubleTime() {
        open("double")
        waitFor("doubleTimePrompt", "exists == true")
        shot("60-double-3d-start")
        tap("g1", "f3")
        burst("60-double-3d-slide", count: 2)
        assertPlaced()
        shot("60-double-3d-preview")
        switchBoard()
        shot("60-double-2d-preview")
        switchBoard()
        assertPlaced()
        press("undoFirstMove")
        pause(0.6)
        assertPlaced()
        shot("60-double-3d-undone")

        tap("g1", "f3", "f3", "e5")
        burst("60-double-3d-commit", count: 5)
        waitForReply()
        assertPlaced()
        shot("60-double-3d-after")
        switchBoard()
        shot("60-double-2d-after")
    }

    func testQuickSequence() {
        open("double")
        press("uiTestQuickPair")
        burst("61-quick-3d", count: 6)
        waitForReply()
        assertPlaced()
        shot("61-quick-3d-after")
        switchBoard()
        shot("61-quick-2d-after")
    }

    func testJustOneMoveAndCapture() {
        open("tactics", "-uiTestConfirm")
        tap("e4", "d5")
        pause(0.6)
        assertPlaced()
        shot("62-capture-3d-preview")
        press("undoFirstMove")
        pause(0.5)
        assertPlaced()
        shot("62-capture-3d-undone")
        tap("e4", "d5", "d5", "d6")
        waitFor("confirmMove", "exists == true", timeout: 5)
        pause(0.3)
        XCTAssertEqual(element("confirmTitle").label, "Play both moves?")
        assertNoOverlap(["confirmTitle", "confirmMove"])
        shot("62-capture-3d-confirm")
        press("cancelMove")
        pause(0.5)
        press("justOneMove")
        if app.buttons["confirmMove"].waitForExistence(timeout: 1) { press("confirmMove") }
        burst("62-capture-3d-one", count: 5)
        waitForReply()
        assertPlaced()
        shot("62-capture-3d-after")
    }

    // MARK: Standard rules

    /// A pinned Rook, then a check, on both boards.
    func testRefusedMovesAndCheck() {
        for flat in [false, true] {
            let board = flat ? "2d" : "3d"
            open("refused")
            if flat { switchBoard() }
            tap("e2", "d2")
            waitFor("matchToast", "label == 'That would leave your King in check.'", timeout: 2)
            shot("80-refused-\(board)")
            tap("e2", "e3")
            waitForReply()
            shot("81-check-\(board)")
            tap("h2")
            waitFor("matchToast", "label == \"Your King is in check. This piece can't help.\"", timeout: 2)
            shot("82-held-\(board)")
            app.terminate()
        }
    }

    func testDrawForTooFewPieces() {
        open("draw")
        tap("e1", "d2")
        waitFor("resultTitle", "exists == true", timeout: 15)
        XCTAssertEqual(element("resultTitle").label, "DRAW")
        pause(3)
        shot("83-draw-result")
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'NOT ENOUGH PIECES'")).firstMatch.exists)
    }

    func testCastlingFirst() {
        open("tactics")
        tap("e1", "g1")
        pause(0.6)
        assertPlaced()
        shot("63-castle-3d-preview")
        switchBoard()
        shot("63-castle-2d-preview")
        switchBoard()
        tap("e4", "d5")
        burst("63-castle-3d-commit", count: 5)
        waitForReply()
        assertPlaced()
        shot("63-castle-3d-after")
    }

    // MARK: Vanguard Swap

    func testSwap() {
        open("swap")
        shot("64-swap-3d-start")
        press("swapPill")
        pause(0.5)
        shot("64-swap-3d-mode")
        tap("b1")
        pause(0.5)
        shot("64-swap-3d-chosen")
        switchBoard()
        shot("64-swap-2d-chosen")
        press("swapPill")
        pause(0.4)
        press("swapPill")
        pause(0.4)
        shot("64-swap-2d-mode")
        press("swapPill")
        tap("b1")
        pause(0.4)
        shot("64-swap-2d-moves")
        tap("b1")
        switchBoard()
        press("swapPill")
        tap("b1", "c1")
        shot("64-swap-3d-both-marked")
        burst("64-swap-3d-slide", count: 2)
        assertPlaced()
        shot("64-swap-3d-done")
        switchBoard()
        shot("64-swap-2d-done")
        waitForReply()
        shot("64-swap-2d-after")
    }

    // MARK: Shattered Board

    func testCracksInEveryTheme() {
        for theme in ["courtyard", "porcelain", "bamboo"] {
            open("cracks", "-uiTestTheme", theme)
            shot("65-cracks-3d-\(theme)")
            tap("a1")
            pause(0.5)
            shot("65-cracks-3d-\(theme)-selected")
            switchBoard()
            shot("65-cracks-2d-\(theme)-selected")
            tap("a1")
            if theme == "courtyard" {
                tap("d4", "d5")
                pause(0.9)
                shot("65-cracks-2d-check")
                switchBoard()
                shot("65-cracks-3d-check")
            }
        }
    }

    func testCollapse() {
        open("collapse")
        shot("66-collapse-3d-before")
        tap("a2", "a3")
        waitForReply()
        pause(1.5)
        assertPlaced()
        shot("66-collapse-3d-after")
        switchBoard()
        shot("66-collapse-2d-after")
    }

    /// One match from the pick to the first fall, at its own speed: this is the one to film.
    func testShatteredBoardFromPickToFall() {
        open("shatter", waits: false)
        let card = app.buttons["draftCard-0"]
        XCTAssertTrue(card.waitForExistence(timeout: 25), "the draft is open")
        pause(1)
        pickCard(0, app)
        waitFor("uiTestBoardReady", "label == 'ready'")
        pause(3)
        shot("68-shatter-picked")
        for (turn, move) in [["e2", "e3"], ["d2", "d3"], ["g2", "g3"]].enumerated() {
            tap(move[0])
            tap(move[1])
            waitForReply(turn: turn + 2)
            pause(1.5)
            assertPlaced()
            shot("68-shatter-turn-\(turn + 1)")
        }
        switchBoard()
        switchBoard()
        shot("68-shatter-back-in-3d")
    }

    // MARK: Crowns and shields

    func testMarks() {
        open("marks", "-flowTiming")
        shot("67-marks-3d")
        tap("c2")
        pause(0.5)
        shot("67-marks-3d-selected")
        tap("c4")
        // Black answers by taking the Heir.
        burst("67-marks-3d-moving", count: 8)
        waitForReply()
        assertPlaced()
        shot("67-marks-3d-after")
        switchBoard()
        shot("67-marks-2d-after")
        switchBoard()

        // The next match starts without any of them.
        press("uiTestResign")
        press("playAgain")
        let card = app.buttons["draftCard-0"]
        XCTAssertTrue(card.waitForExistence(timeout: 20), "the next match opens with a draft")
        pause(0.8)
        pickCard(0, app)
        waitFor("draftOverlay", "exists == false")
        waitFor("uiTestBoardReady", "label == 'ready'")
        pause(1)
        shot("67-next-match")
    }

    func testBadgesOnTallPieces() {
        open("badges")
        assertPlaced()
        shot("73-badges-3d")
        switchBoard()
        shot("73-badges-2d")
    }

    func testMarksFromBlacksSide() {
        open("black", flipped: true)
        pause(3)
        assertPlaced()
        shot("68-black-3d")
        switchBoard()
        shot("68-black-2d")
        switchBoard()
        tap("c4", "c3")
        pause(1)
        shot("68-black-3d-heir")
    }

    func testHeirPromotes() {
        open("heir", "-uiTestPickPromotion")
        shot("69-heir-3d")
        tap("c5", "c6")
        waitFor("promote-queen", "exists == true", timeout: 5)
        pause(0.4)
        shot("69-heir-3d-sheet")
        press("promote-queen")
        waitForReply()
        assertPlaced()
        shot("69-heir-3d-after")
        switchBoard()
        shot("69-heir-2d-after")
    }

    // MARK: Armies that change

    func testRookReturns() {
        open("toll")
        tap("e4", "d5")
        burst("70-toll-3d", count: 5)
        waitForReply()
        assertPlaced()
        shot("70-toll-3d-after")
        switchBoard()
        shot("70-toll-2d-after")
    }

    func testCardsThatRebuildTheArmy() {
        for name in ["Recombobulator", "Glass Cannon"] {
            open("rebuild", waits: false)
            XCTAssertTrue(app.buttons["draftCard-0"].waitForExistence(timeout: 20), "the draft is open")
            pause(0.8)
            shot("71-\(name.prefix(5).lowercased())-offer")
            pickCard(named: name, app)
            shot("71-\(name.prefix(5).lowercased())-picked")
            waitFor("draftOverlay", "exists == false")
            let owned = ownAugment(0, app)
            XCTAssertTrue(owned.localizedCaseInsensitiveContains(name.prefix(5)), "\(name) was picked, not \(owned)")
            pause(2)
            assertPlaced()
            let label = name.prefix(5).lowercased()
            shot("71-\(label)-3d")
            switchBoard()
            shot("71-\(label)-2d")
        }
    }

    /// A normal match at its own speed: the pick, a hit on the armoured Bishop, and the glass growing back.
    func testGlassArmour() {
        open("glass", waits: false)
        func pick(_ name: String) {
            XCTAssertTrue(app.buttons["draftCard-0"].waitForExistence(timeout: 20), "the draft is open")
            pause(2)
            pickCard(named: name, app)
            waitFor("draftOverlay", "exists == false")
            pause(6)
            assertPlaced()
        }
        pick("Glass Cannon")
        shot("74-glass-armour")
        let moves = [("d2", "d4"), ("c1", "g5"), ("g5", "e3"), ("a2", "a3"), ("b2", "b3"), ("c2", "c3"), ("f2", "f3"), ("g2", "g3")]
        for (i, move) in moves.enumerated() {
            if i == 7 {
                pick("Recombobulator")
                shot("74-glass-rebuilt")
            }
            tap(move.0, move.1)
            // The turn that ends with a draft shows no pill.
            if i == 6 { waitFor("draftOverlay", "exists == true") } else { waitForReply(turn: i + 2) }
            pause(1)
            if i >= 1 { shot("74-glass-\(i - 1)") }
        }
        assertPlaced()
        switchBoard()
        shot("74-glass-2d")
    }

    /// The dials stand on the rainbow crack; then armour goes down with its Rook.
    func testEverythingOnTheFrame() {
        open("frame")
        shot("75-frame")
        tap("e2", "e4")
        pause(0.3)
        press("justOneMove")
        waitForReply(turn: 2)
        burst("75-frame-fall", count: 3)
        pause(2)
        assertPlaced()
        shot("75-frame-after")
    }

    // MARK: Room for everything

    func testFullHUD() {
        open("hud", "-uiTestFlat")
        shot("72-hud-2d")
        let board = element("board2D").frame
        assertNoOverlap(["doubleTimePrompt", "twinStepPill", "swapPill"])
        tap("g1", "f3")
        pause(0.4)
        shot("72-hud-2d-second")
        assertNoOverlap(["doubleTimePrompt", "justOneMove", "undoFirstMove"])
        XCTAssertEqual(element("board2D").frame, board, "the board keeps its size")
        press("undoFirstMove")
        pause(0.4)
        press("swapPill")
        pause(0.4)
        shot("72-hud-2d-swap")
        XCTAssertEqual(element("board2D").frame, board, "the board keeps its size")
        press("swapPill")
        switchBoard()
        shot("72-hud-3d")
        assertNoOverlap(["doubleTimePrompt", "twinStepPill", "swapPill"])
        tap("g1", "f3")
        pause(0.5)
        shot("72-hud-3d-second")
        assertNoOverlap(["doubleTimePrompt", "justOneMove", "undoFirstMove"])
    }

    /// The buttons stay inside the screen, below the board and clear of the menu button.
    private func assertNoOverlap(_ ids: [String], line: UInt = #line) {
        let flat = element("board2D"), menu = app.buttons["matchMenu"].firstMatch.frame, screen = app.frame
        let edge: Double
        if flat.exists {
            edge = flat.frame.maxY
        } else {
            let table = element("board3D").frame
            guard let rim = GardenSeat.rimY(size: table.size) else { return XCTFail("no table", line: line) }
            edge = table.minY + rim * table.height
        }
        for id in ids where element(id).exists {
            let frame = element(id).frame
            XCTAssertGreaterThanOrEqual(frame.minY, edge - 1, "\(id) covers the board", line: line)
            XCTAssertFalse(frame.intersects(menu), "\(id) covers the menu button", line: line)
            XCTAssertTrue(screen.contains(frame), "\(id) is cut off", line: line)
        }
        XCTAssertTrue(screen.contains(menu), "the menu button is cut off", line: line)
    }
}
