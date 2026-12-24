import XCTest

/// One launch, one picture per frozen effect moment. Not part of the default run:
/// -only-testing:AugmentedChessUITests/EffectGalleryUITests.
final class EffectGalleryUITests: XCTestCase {
    @MainActor
    func testEveryMoment() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-fxGallery"]
        app.launch()
        let name = app.staticTexts["fx.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 30), "the gallery should open")
        Thread.sleep(forTimeInterval: 6)
        var last = ""
        for number in 0..<60 {
            let current = name.label
            if current == last { break }
            last = current
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = String(format: "fx-%02d-", number) + current.replacingOccurrences(of: ":", with: "-")
            shot.lifetime = .keepAlways
            add(shot)
            app.buttons["fx.next"].tap()
            Thread.sleep(forTimeInterval: 1.5)
        }
        XCTAssertFalse(last.isEmpty)
    }
}
