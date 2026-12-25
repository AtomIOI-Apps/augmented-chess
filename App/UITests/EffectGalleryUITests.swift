import XCTest

/// One picture per frozen effect moment, in five launches of about 20 to 35 each. Not part of the default run:
/// -only-testing:AugmentedChessUITests/EffectGalleryUITests.
final class EffectGalleryUITests: XCTestCase {
    @MainActor
    func testFirstCards() { takePictures(part: 1) }

    @MainActor
    func testMiddleCards() { takePictures(part: 2) }

    @MainActor
    func testLastCards() { takePictures(part: 3) }

    @MainActor
    func testNewCards() { takePictures(part: 4) }

    @MainActor
    func testNewestCards() { takePictures(part: 5) }

    @MainActor
    private func takePictures(part: Int) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-fxGallery", "\(part)/5"]
        app.launch()
        let name = app.staticTexts["fx.name"], count = app.staticTexts["fx.count"], next = app.buttons["fx.next"]
        // The button appears once the board stands; the effect pictures load a moment longer.
        XCTAssertTrue(next.waitForExistence(timeout: 90), "the gallery should open")
        Thread.sleep(forTimeInterval: 6)
        let total = count.label.split(separator: "/").last.flatMap { Int($0) } ?? 0
        XCTAssertGreaterThan(total, 0, "no total in \(count.label)")

        for number in stride(from: 1, through: total, by: 1) {
            let current = name.label
            XCTAssertEqual(count.label, "\(number)/\(total)")
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = String(format: "fx-%d-%02d-", part, number) + current.replacingOccurrences(of: ":", with: "-")
            shot.lifetime = .keepAlways
            add(shot)
            guard number < total else { return }
            XCTAssertTrue(wait(5) { next.isHittable }, "Next cannot be tapped at \(current)")
            next.tap()
            XCTAssertTrue(wait(20) { name.label != current }, "stuck at \(current), picture \(number) of \(total)")
            // Let the new board draw.
            Thread.sleep(forTimeInterval: 1)
        }
    }

    @MainActor
    private func wait(_ seconds: TimeInterval, until done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !done() {
            guard Date() < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return true
    }
}
