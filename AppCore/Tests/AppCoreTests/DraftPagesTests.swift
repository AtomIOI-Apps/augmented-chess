import XCTest
@testable import AppCore

final class DraftPagesTests: XCTestCase {
    private func shown(at time: TimeInterval = 0) -> DraftTapGuard {
        var taps = DraftTapGuard()
        taps.show(at: time)
        return taps
    }

    func testStartsAtTheFirstCard() {
        XCTAssertEqual(DraftPages(slots: [0]).current, 0)
        XCTAssertEqual(DraftPages(slots: [0, 1]).current, 0)
        XCTAssertEqual(DraftPages(slots: [0, 1, 2]).current, 0)
        XCTAssertEqual(DraftPages(slots: [0, 1, 2], first: 2).current, 2, "a locked pick is in view")
        XCTAssertEqual(DraftPages(slots: [0, 1], first: 7).current, 0)
        XCTAssertNil(DraftPages(slots: []).current)
    }

    func testOnlyACardAtRestCanBePicked() {
        var pages = DraftPages(slots: [0, 1, 2])
        var taps = shown()
        pages.move()
        XCTAssertNil(pages.pickable(at: 1, guard: &taps))
        pages.settled(on: 1)
        XCTAssertEqual(pages.pickable(at: 2, guard: &taps), 1)
    }

    func testUnknownSlotsChangeNothing() {
        var pages = DraftPages(slots: [0, 1])
        pages.settled(on: 1)
        for slot in [2, -1, nil] {
            pages.settled(on: slot)
            pages.show(slot: slot)
            XCTAssertEqual(pages.current, 1)
        }
    }

    func testTheGuardHoldsBackEarlyTaps() {
        let pages = DraftPages(slots: [0, 1, 2])
        var early = shown(at: 10)
        XCTAssertNil(pages.pickable(at: 10.59, guard: &early))
        var taps = shown(at: 10)
        XCTAssertEqual(pages.pickable(at: 10.6, guard: &taps), 0)
    }

    func testATapOnACardDelaysThePickButASwipeDoesNot() {
        var pages = DraftPages(slots: [0, 1, 2])
        var taps = shown()
        taps.tap(at: 2)
        pages.show(slot: 1)
        XCTAssertNil(pages.pickable(at: 2.3, guard: &taps))
        XCTAssertEqual(pages.pickable(at: 2.8, guard: &taps), 1)

        pages.move()
        pages.settled(on: 2)
        XCTAssertEqual(pages.pickable(at: 3.3, guard: &taps), 2)
    }

    func testTheNextPlayerWaitsAgain() {
        var taps = shown()
        XCTAssertEqual(DraftPages(slots: [0, 1]).pickable(at: 3, guard: &taps), 0)
        taps.show(at: 3.7)
        let next = DraftPages(slots: [0, 1])
        XCTAssertNil(next.pickable(at: 4.2, guard: &taps))
        XCTAssertEqual(next.pickable(at: 4.7, guard: &taps), 0)
    }
}
