import XCTest

/// Slice 15f2: Game review flows from History and from the match result screen.
/// Run via -only-testing:AugmentedChessUITests/GameReviewUITests.
final class GameReviewUITests: XCTestCase {
    private static let reviewRowID = "historyRow-00000000-0000-0000-0000-000000000024"

    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    private func launch(_ args: [String]) {
        app = XCUIApplication()
        app.launchArguments = args
        app.launch()
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func boardValue(_ board: XCUIElement) -> String {
        board.value as? String ?? ""
    }

    private func waitUntil(timeout: TimeInterval = 8, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return condition()
    }

    private func waitForLabel(
        _ element: XCUIElement,
        timeout: TimeInterval = 8,
        _ matches: (String) -> Bool
    ) -> Bool {
        waitUntil(timeout: timeout) { element.exists && matches(element.label) }
    }

    private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 8) -> Bool {
        waitUntil(timeout: timeout) { !element.exists }
    }

    private func scrollToAndTap(
        _ element: XCUIElement,
        shotBeforeTap: String? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "element should exist", file: file, line: line)
        for _ in 0..<4 where !element.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(element.isHittable, "element should become hittable after scrolling", file: file, line: line)
        if let shotBeforeTap {
            shot(shotBeforeTap)
        }
        element.tap()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func waitFor3DSlide() {
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }

    private func assertControlsFitScreen(file: StaticString = #filePath, line: UInt = #line) {
        let screen = app.frame
        let ids = [
            "reviewFirst", "reviewBack", "reviewForward",
            "reviewLast", "reviewClose", "reviewBoardToggle"
        ]
        for id in ids {
            let control = app.buttons[id].firstMatch
            XCTAssertTrue(control.exists, "\(id) should exist", file: file, line: line)
            let frame = control.frame
            XCTAssertGreaterThanOrEqual(
                frame.minX, 0,
                "\(id) runs off left edge: \(frame)",
                file: file, line: line
            )
            XCTAssertLessThanOrEqual(
                frame.maxX, screen.maxX,
                "\(id) runs off right edge: \(frame) exceeds \(screen.maxX)",
                file: file, line: line
            )
            XCTAssertLessThanOrEqual(
                frame.maxY, screen.maxY,
                "\(id) runs off bottom edge: \(frame) exceeds \(screen.maxY)",
                file: file, line: line
            )
        }
        let step = element("reviewStep")
        let first = app.buttons["reviewFirst"].firstMatch
        XCTAssertTrue(step.exists, "reviewStep should exist", file: file, line: line)
        let stripGap = first.frame.minY - step.frame.maxY
        XCTAssertGreaterThanOrEqual(
            stripGap, 40,
            "bottom panel is only as tall as its content (gap \(stripGap))",
            file: file, line: line
        )
        XCTAssertLessThanOrEqual(
            stripGap, 90,
            "bottom panel is only as tall as its content (gap \(stripGap))",
            file: file, line: line
        )
    }

    // MARK: - A. History walk

    func testHistoryWalk() {
        launch(["-demo", "-uiTestReview", "-startTab", "history"])

        let row = app.buttons[Self.reviewRowID].firstMatch
        scrollToAndTap(row, shotBeforeTap: "review-history-row")

        let step = element("reviewStep")
        let board3D = element("board3D")
        XCTAssertTrue(waitForLabel(step, timeout: 10) { $0 == "Black resigned" }, "opens at end step")
        XCTAssertTrue(board3D.waitForExistence(timeout: 12), "3D review board appears")
        waitFor3DSlide()
        shot("review-end-3d")
        assertControlsFitScreen()

        let first = app.buttons["reviewFirst"].firstMatch
        let back = app.buttons["reviewBack"].firstMatch
        let forward = app.buttons["reviewForward"].firstMatch
        let last = app.buttons["reviewLast"].firstMatch
        let toggle = app.buttons["reviewBoardToggle"].firstMatch
        let close = app.buttons["reviewClose"].firstMatch

        first.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Start position" }, "first jumps to Start position")
        XCTAssertTrue(waitUntil { !first.isEnabled && !back.isEnabled }, "First and Back disabled at start")
        let move1 = app.buttons["reviewMove-1"].firstMatch
        XCTAssertTrue(waitUntil { move1.exists && move1.isHittable }, "strip scrolls back to the start")
        waitFor3DSlide()
        shot("review-start-3d")

        var records: [(label: String, board: String)] = []
        var previousLabel = step.label
        for idx in 1...3 {
            forward.tap()
            XCTAssertTrue(waitForLabel(step) { $0 != previousLabel }, "forward step \(idx) updates step label")
            previousLabel = step.label
            records.append((previousLabel, boardValue(board3D)))
        }
        waitFor3DSlide()
        shot("review-step3-3d")

        back.tap()
        XCTAssertTrue(waitUntil {
            step.exists && step.label == records[1].label && boardValue(board3D) == records[1].board
        }, "back returns to step 2 label and board value")

        let move5 = app.buttons["reviewMove-5"].firstMatch
        XCTAssertTrue(move5.waitForExistence(timeout: 5), "move 5 pill exists")
        move5.tap()
        XCTAssertTrue(waitUntil { move5.isSelected && step.label != records[1].label },
                      "tapping reviewMove-5 selects it and updates step label")
        waitFor3DSlide()
        shot("review-move5-3d")

        last.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Black resigned" }, "last jumps to end")

        toggle.tap()
        let board2D = element("board2D")
        XCTAssertTrue(board2D.waitForExistence(timeout: 8), "switches to 2D board")
        shot("review-end-2d")
        assertControlsFitScreen()
        let board2DFrame = board2D.frame
        XCTAssertLessThanOrEqual(
            board2DFrame.maxY, step.frame.minY,
            "2D board sits above bottom panel: board2D=\(board2DFrame), reviewStep=\(step.frame)"
        )
        XCTAssertGreaterThanOrEqual(
            board2DFrame.width, 300,
            "2D board keeps full width: \(board2DFrame)"
        )

        first.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Start position" }, "2D first jumps to Start position")
        shot("review-start-2d")
        for idx in 0..<3 {
            forward.tap()
            XCTAssertTrue(waitForLabel(step) { $0 == records[idx].label }, "2D forward \(idx + 1) matches 3D label")
        }
        shot("review-step3-2d")
        back.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == records[1].label }, "2D back matches step 2 label")
        last.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Black resigned" }, "2D last jumps to end")

        close.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8), "closing returns to History row")
    }

    func testDraftStep() {
        launch(["-demo", "-uiTestReview", "-startTab", "history"])

        let row = app.buttons[Self.reviewRowID].firstMatch
        scrollToAndTap(row)

        let step = element("reviewStep")
        let board3D = element("board3D")
        XCTAssertTrue(waitForLabel(step, timeout: 10) { $0 == "Black resigned" }, "opens at end step")
        XCTAssertTrue(board3D.waitForExistence(timeout: 12), "3D review board appears")

        let first = app.buttons["reviewFirst"].firstMatch
        let forward = app.buttons["reviewForward"].firstMatch
        let toggle = app.buttons["reviewBoardToggle"].firstMatch

        first.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Start position" }, "first jumps to Start position")

        var foundDraft = false
        var previousLabel = step.label
        for _ in 0..<27 {
            if !forward.isEnabled { break }
            forward.tap()
            _ = waitForLabel(step, timeout: 5) { $0 != previousLabel }
            previousLabel = step.label
            if previousLabel == "Draft" {
                foundDraft = true
                break
            }
        }
        XCTAssertTrue(foundDraft, "found Draft step")
        waitFor3DSlide()
        shot("review-draft-3d")

        toggle.tap()
        let board2D = element("board2D")
        XCTAssertTrue(board2D.waitForExistence(timeout: 8), "switches to 2D board")
        shot("review-draft-2d")
    }

    // MARK: - B. Quick stepping

    func testQuickStepping() {
        launch(["-demo", "-uiTestReview", "-startTab", "history"])

        let row = app.buttons[Self.reviewRowID].firstMatch
        scrollToAndTap(row)

        let step = element("reviewStep")
        let board3D = element("board3D")
        XCTAssertTrue(waitForLabel(step, timeout: 10) { $0 == "Black resigned" }, "opens at end step")
        XCTAssertTrue(board3D.waitForExistence(timeout: 12), "3D review board appears")

        let first = app.buttons["reviewFirst"].firstMatch
        let back = app.buttons["reviewBack"].firstMatch
        let forward = app.buttons["reviewForward"].firstMatch

        first.tap()
        XCTAssertTrue(waitForLabel(step) { $0 == "Start position" }, "jumps to start")
        let startBoard = boardValue(board3D)

        var records: [(label: String, board: String)] = []
        var previousLabel = step.label
        for idx in 1...5 {
            forward.tap()
            XCTAssertTrue(waitForLabel(step) { $0 != previousLabel }, "slow forward \(idx) updates label")
            previousLabel = step.label
            records.append((previousLabel, boardValue(board3D)))
        }

        first.tap()
        XCTAssertTrue(waitUntil {
            step.exists && step.label == "Start position" && boardValue(board3D) == startBoard
        }, "returns to start before burst")

        for _ in 0..<5 { forward.tap() }
        let target = records[4]
        XCTAssertTrue(waitUntil(timeout: 10) {
            step.exists && step.label == target.label && boardValue(board3D) == target.board
        }, "5 quick forwards settle on record 5")

        for _ in 0..<5 { back.tap() }
        XCTAssertTrue(waitUntil(timeout: 10) {
            step.exists && step.label == "Start position" && boardValue(board3D) == startBoard
        }, "5 quick backs settle on Start position")
    }

    // MARK: - C. Result to review

    /// From a cold launch to the Review button of a match resigned before its first move.
    private func openReviewFromResult(shotBeforeTap: String? = nil) {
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

    private func tapReviewOnResult(shotBeforeTap: String? = nil) {
        let reviewBtn = app.buttons["resultReview"].firstMatch
        XCTAssertTrue(reviewBtn.waitForExistence(timeout: 8), "Review button appears on result screen")
        XCTAssertTrue(waitUntil(timeout: 8) { reviewBtn.isHittable }, "Review button becomes hittable")
        if let shotBeforeTap { shot(shotBeforeTap) }
        reviewBtn.tap()
    }

    func testResultToReview() {
        openReviewFromResult(shotBeforeTap: "review-result-button")
        let resultTitle = element("resultTitle")

        let step = element("reviewStep")
        XCTAssertTrue(waitForLabel(step, timeout: 10) { $0 == "White resigned" }, "shows resignation end step")
        let board3D = element("board3D")
        XCTAssertTrue(board3D.waitForExistence(timeout: 12), "review 3D board appears")
        let boardAppeared = Date()
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "board3D").count, 1,
                       "exactly one 3D board is mounted")
        RunLoop.current.run(until: boardAppeared.addingTimeInterval(1))
        shot("review-from-result-1s")
        RunLoop.current.run(until: boardAppeared.addingTimeInterval(4))
        shot("review-from-result-4s")
        RunLoop.current.run(until: boardAppeared.addingTimeInterval(9))
        shot("review-from-result-9s")

        let toggle = app.buttons["reviewBoardToggle"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "board toggle exists")
        toggle.tap()
        let board2D = element("board2D")
        XCTAssertTrue(board2D.waitForExistence(timeout: 8), "switches to 2D board")
        shot("review-from-result-2d")

        toggle.tap()
        XCTAssertTrue(board3D.waitForExistence(timeout: 12), "returns to 3D board")
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        shot("review-from-result-3d-again")

        let close = app.buttons["reviewClose"].firstMatch
        close.tap()
        XCTAssertTrue(resultTitle.waitForExistence(timeout: 8), "returns to result title")
        let resultHome = app.buttons["resultHome"].firstMatch
        XCTAssertTrue(resultHome.waitForExistence(timeout: 8), "result Home button visible")
        XCTAssertTrue(waitUntilGone(board3D), "review 3D board is unmounted on close")
        XCTAssertTrue(waitUntil(timeout: 8) { resultHome.isHittable }, "result Home button becomes hittable")
        shot("review-back-on-result")
    }

    /// The board can be mounted and report itself ready while nothing of it is on screen, so this looks at
    /// the picture: every opening must show the light and dark squares.
    func testReviewBoardIsDrawn() {
        var report: [String] = []
        var missing: [String] = []

        func check(_ round: Int, _ way: String) {
            let board = element("board3D")
            XCTAssertTrue(board.waitForExistence(timeout: 12), "3D board is mounted (\(way), round \(round))")
            // A board that comes late is a different fault from one that never comes.
            var seen: [Double] = []
            for wait in [1.0, 4.0] {
                RunLoop.current.run(until: Date().addingTimeInterval(wait))
                seen.append(squareContrast(on: board))
                if seen.last! >= Self.drawnContrast { break }
            }
            let name = String(format: "%02d-%@", round, way)
            let isDrawn = seen.last! >= Self.drawnContrast
            shot("drawn-\(name)-\(isDrawn ? "ok" : "MISSING")")
            report.append(name + " " + seen.map { String(format: "%.3f", $0) }.joined(separator: " then "))
            if !isDrawn { missing.append(name) }
        }

        for round in 1...Self.openings {
            openReviewFromResult()
            XCTAssertTrue(waitForLabel(element("reviewStep"), timeout: 10) { $0 == "White resigned" }, "review opens")
            check(round, "result")

            let toggle = app.buttons["reviewBoardToggle"].firstMatch
            toggle.tap()
            XCTAssertTrue(element("board2D").waitForExistence(timeout: 8), "switches to 2D board")
            toggle.tap()
            check(round, "toggled")

            app.buttons["reviewClose"].firstMatch.tap()
            tapReviewOnResult()
            check(round, "again")
        }

        let text = report.joined(separator: "\n")
        let attachment = XCTAttachment(string: text)
        attachment.name = "drawn-report"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(missing.isEmpty, "board not drawn in \(missing.count) of \(report.count): \(missing)\n\(text)")
    }

    private static let openings = 20
    /// Light squares are about 0.3 brighter than dark ones; the empty table under the board has no squares.
    private static let drawnContrast = 0.1

    /// How much brighter the light squares are than the dark ones, over the empty middle of a set-up board.
    private func squareContrast(on board: XCUIElement) -> Double {
        let frame = board.frame
        guard let image = XCUIScreen.main.screenshot().image.cgImage,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return 0 }
        // One pixel per point, so frames and pixels agree.
        let width = Int(app.frame.width), height = Int(app.frame.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var sums = [0.0, 0.0], counts = [0.0, 0.0]
        for rank in 2...5 {
            for file in 0..<8 {
                let at = GardenSeat.squareCentre(file: file, rank: rank)
                guard let p = GardenSeat.screenPoint(boardX: at.x, boardZ: at.z, size: frame.size) else { continue }
                let x = Int(frame.minX + p.x * frame.width), y = Int(frame.minY + p.y * frame.height)
                for dy in -3...3 {
                    for dx in -3...3 where (0..<width).contains(x + dx) && (0..<height).contains(y + dy) {
                        let i = ((y + dy) * width + x + dx) * 4
                        let kind = (file + rank) % 2
                        sums[kind] += (Double(pixels[i]) + Double(pixels[i + 1]) + Double(pixels[i + 2])) / 765
                        counts[kind] += 1
                    }
                }
            }
        }
        guard counts[0] > 0, counts[1] > 0 else { return 0 }
        return sums[1] / counts[1] - sums[0] / counts[0]
    }

    // MARK: - D. Old game

    func testOldGameUnavailable() {
        launch(["-demo", "-startTab", "history"])

        let firstRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "historyRow-")).element(boundBy: 0)
        scrollToAndTap(firstRow)

        let card = element("reviewUnavailable")
        XCTAssertTrue(card.waitForExistence(timeout: 8), "unavailable card appears for old demo row")
        let message = app.staticTexts["This game was played before the app kept moves. Only the result is saved."].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5), "old-game unavailable message shown")
        shot("review-unavailable")

        let close = app.buttons["reviewClose"].firstMatch
        close.tap()
        XCTAssertTrue(waitUntilGone(card), "closing dismisses unavailable card")
    }
}
