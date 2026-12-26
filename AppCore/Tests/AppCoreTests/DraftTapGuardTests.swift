import XCTest
@testable import AppCore

final class DraftTapGuardTests: XCTestCase {
    private func shown(at time: TimeInterval = 0) -> DraftTapGuard {
        var taps = DraftTapGuard()
        taps.show(at: time)
        return taps
    }

    func testNothingPicksBeforeTheDraftIsOnScreen() {
        var taps = DraftTapGuard()
        XCTAssertFalse(taps.isArmed(at: 100))
        XCTAssertFalse(taps.tap(at: 100))
    }

    func testOneDeliberateTapPicksOnceTheDraftHasBeenSeen() {
        var early = shown(at: 10)
        XCTAssertFalse(early.tap(at: 10.59))
        var taps = shown(at: 10)
        XCTAssertTrue(taps.tap(at: 10.6))
    }

    func testTappingOnNeverPicksAndAPauseArmsTheCards() {
        var taps = shown()
        for i in 0...50 { XCTAssertFalse(taps.tap(at: Double(i) / 10), "tap \(i)") }
        XCTAssertFalse(taps.isArmed(at: 5.39))
        XCTAssertTrue(taps.isArmed(at: 5.4))
        XCTAssertTrue(taps.tap(at: 5.4))
    }

    func testATapThatWasIgnoredStillCounts() {
        var taps = shown()
        XCTAssertFalse(taps.tap(at: 0.5))
        XCTAssertFalse(taps.tap(at: 0.7), "seen long enough, but the last tap was just now")
        XCTAssertTrue(taps.tap(at: 1.1))
    }

    func testTapsBeforeTheDraftCountToo() {
        var taps = DraftTapGuard()
        taps.tap(at: 0.9)
        taps.show(at: 1)
        XCTAssertFalse(taps.tap(at: 1.3))
        XCTAssertFalse(taps.tap(at: 1.65))
        XCTAssertTrue(taps.tap(at: 2.05))
    }

    /// Same phone: the second tap of a double tap must not pick for the other player.
    func testTheNextPlayersCardsStartOver() {
        var taps = shown()
        XCTAssertTrue(taps.tap(at: 3))
        taps.show(at: 3.5)
        XCTAssertFalse(taps.isArmed(at: 4.09))
        XCTAssertTrue(taps.isArmed(at: 4.1))
    }
}
