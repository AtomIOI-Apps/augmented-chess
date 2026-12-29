import XCTest

/// Shared steps of the review tests. It has no tests of its own: subclasses would run them again.
class ReviewUITestCase: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    func launch(_ args: [String]) {
        app = XCUIApplication()
        app.launchArguments = args
        app.launch()
    }

    func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    func waitUntil(timeout: TimeInterval = 8, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return condition()
    }

    func waitForLabel(
        _ element: XCUIElement,
        timeout: TimeInterval = 8,
        _ matches: (String) -> Bool
    ) -> Bool {
        waitUntil(timeout: timeout) { element.exists && matches(element.label) }
    }

    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// From a cold launch to the Review button of a match resigned before its first move.
    func openReviewFromResult(_ options: [String] = [], shotBeforeTap: String? = nil) {
        launch(["-demo", "-uiTestMatch"] + options)
        resignToReview(shotBeforeTap: shotBeforeTap)
    }

    func resignToReview(shotBeforeTap: String? = nil) {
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

    func tapReviewOnResult(shotBeforeTap: String? = nil) {
        let reviewBtn = app.buttons["resultReview"].firstMatch
        XCTAssertTrue(reviewBtn.waitForExistence(timeout: 8), "Review button appears on result screen")
        XCTAssertTrue(waitUntil(timeout: 8) { reviewBtn.isHittable }, "Review button becomes hittable")
        if let shotBeforeTap { shot(shotBeforeTap) }
        reviewBtn.tap()
    }

    // MARK: - What the picture shows

    /// Light squares are about 0.3 brighter than dark ones; the empty table reads about 0.08.
    static let drawnContrast = 0.2

    /// How much brighter the light squares are than the dark ones, over the empty middle of a set-up board.
    func squareContrast(on board: XCUIElement) -> Double {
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
