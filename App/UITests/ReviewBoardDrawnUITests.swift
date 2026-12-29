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
