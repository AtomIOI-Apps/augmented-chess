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

    /// Taps in one burst: the most XCUITest allows. They come about 0.06 s apart.
    private static let burstTaps = 10

    /// Seconds from the first to the last tap of a burst: what a burst takes longer than one tap.
    /// The taps go to the selected mode, where they change nothing.
    private func measureBurst() -> TimeInterval {
        let casual = app.buttons["seg-Casual"]
        XCTAssertTrue(casual.waitForExistence(timeout: 15), "app opens on the Play hub")
        casual.tap()
        func seconds(taps: Int) -> TimeInterval {
            let start = Date()
            casual.tap(withNumberOfTaps: taps, numberOfTouches: 1)
            return Date().timeIntervalSince(start)
        }
        var one = TimeInterval.infinity, all = TimeInterval.infinity
        for _ in 0..<3 {
            one = min(one, seconds(taps: 1))
            all = min(all, seconds(taps: Self.burstTaps))
        }
        return all - one
    }

    /// Tapping on through the "You vs" card must not choose a card nobody has looked at.
    ///
    /// The app lets a tap pick once the draft has been up for 0.6 s and the last tap is 0.4 s ago. Single
    /// taps come too slowly to test that, and so do bursts in a row. So one burst goes across the 0.6 s
    /// mark: its first taps come too early, its last ones too soon after another tap. Each try is judged by
    /// its own times, and a try that shows nothing is repeated in a new match.
    ///
    /// The taps are sent through SpringBoard, which lands them at the same place on the screen: a tap sent
    /// through the app waits until the app is at rest, and it never is while the match opens.
    func testTappingThroughTheCardPicksNothing() {
        let visibleFor = 0.6, quietFor = 0.4, tries = 5
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let span = measureBurst()
        guard span > 0.3, span / Double(Self.burstTaps - 1) < quietFor / 2 else {
            return XCTFail("proves nothing: a burst of \(Self.burstTaps) taps lasts \(Int(span * 1000)) ms")
        }
        func ms(_ seconds: TimeInterval) -> Int { Int((seconds * 1000).rounded()) }

        var seen: [String] = []
        for attempt in 1...tries {
            if attempt > 1 {
                app.terminate()
                app.launch()
            }
            let play = app.buttons["playButton"]
            XCTAssertTrue(play.waitForExistence(timeout: 15), "app opens on the Play hub")
            app.buttons["seg-Casual"].tap()
            Thread.sleep(forTimeInterval: 1.5)   // warm: piece templates preload at launch
            let target = screen.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: play.frame.midX, dy: play.frame.midY))
            // The app reports its time from Play to the draft at the moment the "You vs" card goes. The cards
            // themselves say nothing: they may exist under it.
            let reported = app.staticTexts.matching(
                NSPredicate(format: "identifier == 'flowTapToPlayableMs' AND label MATCHES '[0-9]+ .*'")).firstMatch

            // All times are in seconds after this moment.
            let start = Date()
            func now() -> TimeInterval { Date().timeIntervalSince(start) }
            target.tap()
            while !reported.exists, now() < 15 {}
            let seenUp = now()
            Thread.sleep(forTimeInterval: 0.08)
            let burst = now()
            screen.tap(withNumberOfTaps: Self.burstTaps, numberOfTouches: 1)
            Thread.sleep(forTimeInterval: 1.2)   // a pick by the last tap shows by now

            let draft = app.descendants(matching: .any)["draftOverlay"].firstMatch
            let open = (0..<3).filter {
                let card = app.buttons["draftCard-\($0)"].firstMatch
                return card.exists && card.isEnabled
            }
            let untouched = draft.exists && open.count == 3

            // The app counts from the tap on Play, which came after `start`: the draft was not up before this.
            guard let playable = flowReport().first.flatMap({ Int($0) }) else {
                seen.append("try \(attempt): the app did not report when the draft came up")
                continue
            }
            let up = Double(playable) / 1000
            // What is left is the most a tap can take from the call to the app.
            let delay = seenUp - up
            // How long the draft had been up: at most at the first tap, at least at the last one.
            let first = burst + delay - up
            let last = burst + span - seenUp
            let times = "first-tap=\(ms(first))ms-at-most_last-tap=\(ms(last))ms-at-least_draft=\(playable)ms"
            seen.append("try \(attempt): \(untouched ? "untouched" : "picked") \(times)")
            shot("58-burst-\(attempt)-\(untouched ? "untouched" : "picked")-\(times)")

            guard delay >= 0 else { continue }
            if !untouched {
                // A first tap after the mark is a fair pick.
                guard first < visibleFor else { continue }
                return XCTFail("a card was picked by tapping through; cards still open: \(open); \(seen)")
            }
            guard last > visibleFor else { continue }
            print("GUARD burst=\(ms(span))ms \(seen)")
            oneTapPicks(screen, draft: draft)
            return
        }
        XCTFail("proves nothing: no burst went across the \(visibleFor) s mark in \(tries) tries; \(seen)")
    }

    /// The burst was on the middle card, and the same touch, once and after a rest, picks it.
    private func oneTapPicks(_ screen: XCUIApplication, draft: XCUIElement) {
        let touch = CGPoint(x: screen.frame.midX, y: screen.frame.midY)
        let info = app.buttons["draftInfo-1"].firstMatch.frame
        let reroll = app.buttons["draftReroll-1"].firstMatch
        XCTAssertGreaterThan(touch.x, app.buttons["draftInfo-0"].firstMatch.frame.maxX + 24, "right of the left card")
        XCTAssertLessThan(touch.x, info.maxX, "on the middle card")
        XCTAssertGreaterThan(touch.y, info.maxY + 4, "below the info button")
        XCTAssertTrue(reroll.exists, "the middle card has its Reroll button")
        XCTAssertLessThan(touch.y, reroll.frame.minY - 4, "above the Reroll button")
        XCTAssertTrue(draft.exists, "the draft is still there")

        Thread.sleep(forTimeInterval: 1.2)
        screen.tap(withNumberOfTaps: 1, numberOfTouches: 1)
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
