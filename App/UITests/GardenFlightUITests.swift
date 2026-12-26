import XCTest

/// Slice 8b: Play flies through the garden gate to the "You vs" card, then the match opens.
final class GardenFlightUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-flowTiming", "-uiTestFlight"]
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// Waits for the hub, picks Casual and
    /// taps Play. Returns the moment just before the tap.
    private func tapPlay() -> Date {
        let play = app.buttons["playButton"]
        XCTAssertTrue(play.waitForExistence(timeout: 15), "app opens on the Play hub")
        app.buttons["seg-Casual"].tap()
        Thread.sleep(forTimeInterval: 1.5)   // warm: piece templates preload at launch
        let start = Date()
        play.tap()
        return start
    }

    private func skipFlight() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
    }

    /// The intro is down and there is something to act on: the draft overlay or the board HUD.
    private func waitForPlayable(timeout: TimeInterval) -> Bool {
        let draft = app.descendants(matching: .any)["draftOverlay"].firstMatch
        let intro = app.descendants(matching: .any)["matchIntro"].firstMatch
        let menu = app.buttons["matchMenu"].firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !intro.exists && (draft.exists || menu.exists) { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return false
    }

    /// Takes the first offer until the draft overlay closes.
    private func clearDraft() {
        let draft = app.descendants(matching: .any)["draftOverlay"].firstMatch
        guard draft.exists else { return }
        for _ in 0..<3 {
            let card = app.buttons["draftCard-0"].firstMatch
            guard card.waitForExistence(timeout: 2) else { break }
            card.tap()
            Thread.sleep(forTimeInterval: 0.9)
        }
        let gone = Date().addingTimeInterval(8)
        while draft.exists && Date() < gone { Thread.sleep(forTimeInterval: 0.2) }
    }

    /// "<total> appear=<ms> ready=<ms> card=<ms> gap=<ms> frames=<n> ..." (see FlowTiming), split at spaces.
    private func flowReport() -> [String] {
        let label = app.staticTexts["flowTapToPlayableMs"].firstMatch
        guard label.waitForExistence(timeout: 5) else { return [] }
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline {
            let parts = label.label.split(separator: " ").map(String.init)
            if let first = parts.first, Int(first) != nil { return parts }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return []
    }

    private func value(_ key: String, in report: [String]) -> Int? {
        report.first { $0.hasPrefix("\(key)=") }.flatMap { Int($0.dropFirst(key.count + 1)) }
    }

    /// The CI log and the sheet index list screenshot names, `print` output is lost.
    private func shotTiming(_ name: String, _ report: [String]) {
        let playable = report.first ?? "none"
        let card = value("card", in: report).map(String.init) ?? "none"
        let gap = value("gap", in: report).map(String.init) ?? "none"
        let frames = value("frames", in: report).map(String.init) ?? "none"
        shot("\(name)-playable=\(playable)_card=\(card)_gap=\(gap)_frames=\(frames)")
        // Everything else in the report (phases and main-thread stalls), in names of a safe length.
        for (index, start) in stride(from: 0, to: report.count, by: 5).enumerated() {
            let part = report[start..<min(start + 5, report.count)].joined(separator: "_")
            shot("\(name)-report-\(index + 1)-\(part)")
        }
    }

    func testFlightLandsOnTheCardThenTheMatch() {
        let start = tapPlay()
        for (index, moment) in [0.3, 0.6, 0.9].enumerated() {
            let wait = moment - Date().timeIntervalSince(start)
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            shot("5\(index)-flight-\(Int(moment * 1000))ms-taken-at-\(ms)ms")
        }
        // The skip area goes away the moment the card comes in.
        let skip = app.buttons["skipFlight"].firstMatch
        let landed = Date().addingTimeInterval(6)
        while skip.exists && Date() < landed { Thread.sleep(forTimeInterval: 0.05) }
        XCTAssertFalse(skip.exists, "the flight ends by itself")
        Thread.sleep(forTimeInterval: 0.3)
        shot("53-flight-card")

        XCTAssertTrue(waitForPlayable(timeout: 20), "the card lifts to the draft or board")
        let report = flowReport()
        XCTAssertNotNil(value("card", in: report), "report has the tap-to-card time: \(report)")
        XCTAssertNotNil(value("gap", in: report), "report has the worst frame gap: \(report)")
        shotTiming("54-flight-timing", report)
        clearDraft()
        Thread.sleep(forTimeInterval: 2)
        shot("55-flight-match-garden")

        // 2D from the real Play button: light status bar, then what the system draws over it.
        let toggle = app.buttons["cameraToggle"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "cameraToggle should exist")
        toggle.tap()
        Thread.sleep(forTimeInterval: 0.8)
        shot("55b-play-2d-status-bar")
        let menuTap = Date()
        app.buttons["matchMenu"].firstMatch.tap()
        let resign = app.buttons["Resign"].firstMatch
        XCTAssertTrue(resign.waitForExistence(timeout: 5), "Resign menu item should exist")
        // About a minute here means the app never came to rest with the menu open (XCUITest waits 60 s).
        shot("55c-play-2d-menu-after-\(Int(Date().timeIntervalSince(menuTap)))s")
        // XCUITest can call a row of the system menu not hittable. A touch on the same spot is still a
        // real one: the confirmation only comes up if it reaches Resign.
        let hittable = resign.isHittable
        if hittable {
            resign.tap()
        } else {
            resign.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(app.buttons["Resign Match"].firstMatch.waitForExistence(timeout: 5), "Resign confirmation should appear")
        shot("55d-play-2d-dialog-\(hittable ? "hittable" : "by-position")")
    }

    func testTapSkipsTheFlight() {
        let start = tapPlay()
        skipFlight()
        let tapped = Date().timeIntervalSince(start)
        XCTAssertTrue(waitForPlayable(timeout: 20), "a skipped flight reaches the draft or board")
        let report = flowReport()
        shotTiming("56-skip-tapped-at-\(Int(tapped * 1000))ms", report)
        // On a slow runner the tap can come after the landing; then there was nothing to skip.
        if tapped < 0.6 {
            let card = value("card", in: report) ?? Int.max
            XCTAssertLessThan(card, 950, "the tap brings the card in early: \(report)")
        }
    }

    /// Seconds between two taps of a burst. A burst is one event, but the call also waits for the app to
    /// rest, so this compares a long burst with a short one. Rather too small than too large.
    /// The taps go to the selected mode, where they change nothing.
    private func burstTapSpacing() -> TimeInterval {
        let casual = app.buttons["seg-Casual"]
        XCTAssertTrue(casual.waitForExistence(timeout: 15), "app opens on the Play hub")
        casual.tap()
        func seconds(taps: Int) -> TimeInterval {
            let start = Date()
            casual.tap(withNumberOfTaps: taps, numberOfTouches: 1)
            return Date().timeIntervalSince(start)
        }
        let short = max(seconds(taps: 5), seconds(taps: 5))
        return (seconds(taps: 45) - short) / 40
    }

    /// Tapping on through the "You vs" card must not choose a card nobody has looked at.
    /// Single taps come too slowly for this (0.6 s apart), so the taps are one burst on the middle card.
    func testTappingThroughTheCardPicksNothing() {
        let spacing = burstTapSpacing()
        let spacingMs = Int(spacing * 1000)
        // The app takes a tap after 0.4 s of rest as meant, so a slower burst cannot test it.
        guard spacing > 0.001, spacing < 0.3 else {
            return XCTFail("proves nothing: the taps of a burst come \(spacingMs) ms apart, 1 to 300 ms needed")
        }
        let taps = Int((7 / spacing).rounded(.up)) + 1

        _ = tapPlay()
        let played = Date()   // the app got the tap on Play before this
        app.tap(withNumberOfTaps: taps, numberOfTouches: 1)
        let returned = Date().timeIntervalSince(played)

        // Long enough for a pick by the last tap to show, well inside the draft's 25 s limit.
        Thread.sleep(forTimeInterval: 1.2)
        let draft = app.descendants(matching: .any)["draftOverlay"].firstMatch
        let open = (0..<3).filter {
            let card = app.buttons["draftCard-\($0)"].firstMatch
            return card.exists && card.isEnabled
        }
        let untouched = draft.exists && open.count == 3

        // The last tap came at least this long after Play: the call can only start the burst later.
        let lastTap = Double(taps - 1) * spacing
        let report = flowReport()
        guard let playable = report.first.flatMap({ Int($0) }) else {
            shot("58-burst-no-draft-time")
            return XCTFail("proves nothing: the app did not report when the draft came up")
        }
        let overlap = Int(lastTap * 1000) - playable
        let times = "taps=\(taps)_every=\(spacingMs)ms_draft=\(playable)ms_last-tap=\(overlap)ms-after"
        shot("58-burst-\(untouched ? "untouched" : "picked")-\(times)")
        shot("58-burst-returned-\(Int(returned * 1000))ms-after-play")
        // The draft must be up for 0.6 s before it takes any tap; the rest is margin for the measuring.
        XCTAssertGreaterThan(overlap, 1000, "proves nothing: the burst ended too early; \(times)")
        XCTAssertTrue(draft.exists, "the draft is still there; \(times)")
        XCTAssertEqual(open, [0, 1, 2], "all three cards can still be picked; \(times)")
        guard untouched else { return }

        // The burst was on the middle card: below its info button, above its Reroll.
        let middle = CGPoint(x: app.frame.midX, y: app.frame.midY)
        let info = app.buttons["draftInfo-1"].firstMatch.frame
        let reroll = app.buttons["draftReroll-1"].firstMatch
        XCTAssertGreaterThan(middle.x, app.buttons["draftInfo-0"].firstMatch.frame.maxX + 24, "right of the left card")
        XCTAssertLessThan(middle.x, info.maxX, "on the middle card")
        XCTAssertGreaterThan(middle.y, info.maxY + 4, "below the info button")
        XCTAssertTrue(reroll.exists, "the middle card has its Reroll button")
        XCTAssertLessThan(middle.y, reroll.frame.minY - 4, "above the Reroll button")

        // The same touch, once and after a rest, picks: so the burst did reach a card that works.
        Thread.sleep(forTimeInterval: 1.2)
        app.tap(withNumberOfTaps: 1, numberOfTouches: 1)
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: draft)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed, "one tap after a pause picks")
        shot("59-burst-then-one-tap-picked")
    }

    func testLeavingTheMatchRestoresTheHub() {
        _ = tapPlay()
        skipFlight()
        XCTAssertTrue(waitForPlayable(timeout: 20), "match reaches the draft or board")
        clearDraft()
        let close = app.buttons["matchClose"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5), "close button")
        close.tap()
        let leave = app.buttons["Leave Match"].firstMatch
        XCTAssertTrue(leave.waitForExistence(timeout: 5), "leave confirmation")
        leave.tap()

        let play = app.buttons["playButton"].firstMatch
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline && !(play.exists && play.isHittable) { Thread.sleep(forTimeInterval: 0.1) }
        XCTAssertTrue(play.exists && play.isHittable, "Play is back and can be tapped")
        XCTAssertTrue(app.buttons["settingsButton"].firstMatch.isHittable, "the header is back")
        XCTAssertTrue(app.tabBars.buttons["Augments"].firstMatch.waitForExistence(timeout: 3), "the tab bar is back")
        Thread.sleep(forTimeInterval: 0.6)
        shot("57-hub-after-match")
    }
}
