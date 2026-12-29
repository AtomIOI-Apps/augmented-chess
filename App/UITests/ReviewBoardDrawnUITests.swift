import XCTest

/// Is the review's 3D board really on screen? Twenty openings from the result screen in three classes,
/// because parallel simulators share out whole classes.
class ReviewBoardDrawnUITestCase: ReviewUITestCase {
    /// The board can be mounted and report itself ready while nothing of it is on screen, so this looks at
    /// the picture: every opening must show the light and dark squares.
    func checkOpenings(_ rounds: ClosedRange<Int>) {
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

        for round in rounds {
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
}

final class ReviewBoardDrawnAUITests: ReviewBoardDrawnUITestCase {
    func testReviewBoardIsDrawn() { checkOpenings(1...7) }
}

final class ReviewBoardDrawnBUITests: ReviewBoardDrawnUITestCase {
    func testReviewBoardIsDrawn() { checkOpenings(8...14) }
}

final class ReviewBoardDrawnCUITests: ReviewBoardDrawnUITestCase {
    func testReviewBoardIsDrawn() { checkOpenings(15...20) }
}
