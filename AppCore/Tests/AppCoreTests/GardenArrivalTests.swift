import XCTest
@testable import AppCore

final class GardenArrivalTests: XCTestCase {
    private let tap = Date(timeIntervalSinceReferenceDate: 1_000)
    private func at(_ seconds: TimeInterval) -> Date { tap.addingTimeInterval(seconds) }
    private func plan(_ arrival: MatchArrival = .flight, idle: TimeInterval = 0) -> GardenFlightPlan {
        GardenFlightPlan(arrival: arrival, tappedAt: tap, idle: idle)
    }

    func testArrivalChoice() {
        func choose(_ arguments: [String], reduceMotion: Bool = false) -> MatchArrival {
            MatchArrival.choose(arguments: ["app"] + arguments, reduceMotion: reduceMotion)
        }
        XCTAssertEqual(choose([]), .flight)
        XCTAssertEqual(choose(["-demo"]), .flight)
        XCTAssertEqual(choose([], reduceMotion: true), .crossFade)
        XCTAssertEqual(choose(["-uiTestMatch"]), .instant)
        XCTAssertEqual(choose(["-uiTestMatch"], reduceMotion: true), .instant)
        XCTAssertEqual(choose(["-demo", "-flowTiming"]), .instant)
        XCTAssertEqual(choose(["-demo", "-flowTiming", "-uiTestFlight"]), .flight)
        XCTAssertEqual(choose(["-uiTestFlight"], reduceMotion: true), .crossFade)
    }

    func testFlightLandsAfterItsDuration() {
        let flight = plan()
        XCTAssertEqual(flight.length, 1.35)
        XCTAssertFalse(flight.hasLanded(at: tap))
        XCTAssertFalse(flight.hasLanded(at: at(1.34)))
        XCTAssertTrue(flight.hasLanded(at: at(1.36)))
        XCTAssertEqual(flight.flightStart, tap)
    }

    func testSkipJumpsToTheEnd() throws {
        let skipped = plan().skipping(at: at(0.8))
        XCTAssertTrue(skipped.hasLanded(at: at(0.8)))
        let start = try XCTUnwrap(skipped.flightStart)
        let progress = GardenFlight.progress(at: at(0.8).timeIntervalSince(start))
        XCTAssertEqual(progress, 1, accuracy: 1e-6)
        // The petals keep their own clock.
        XCTAssertEqual(skipped.idleStart, plan().idleStart)
    }

    func testSkipIgnoredRightAfterTheTapAndOnceLanded() {
        XCTAssertNil(plan().skipping(at: at(0.05)).skippedAt)
        XCTAssertNil(plan().skipping(at: at(2.4)).skippedAt)
        let once = plan().skipping(at: at(0.8))
        XCTAssertEqual(once.skipping(at: at(1.2)), once)
    }

    func testReduceMotionHasNoFlight() {
        for arrival in [MatchArrival.crossFade, .instant] {
            let still = plan(arrival)
            XCTAssertEqual(still.length, 0)
            XCTAssertNil(still.flightStart)
            XCTAssertTrue(still.hasLanded(at: tap))
            XCTAssertEqual(still.coverWait(at: tap), 0)
        }
    }

    func testMatchCoversTheHubOnceTheControlsAreGone() {
        XCTAssertGreaterThan(GardenFlightPlan.coverDelay, GardenFlightPlan.controlsExit)
        XCTAssertLessThan(GardenFlightPlan.coverDelay, GardenFlight.duration)
        XCTAssertEqual(plan().coverWait(at: tap), GardenFlightPlan.coverDelay, accuracy: 1e-6)
        XCTAssertEqual(plan().coverWait(at: at(1)), 0, "a slow sheet does not add a wait")
        XCTAssertEqual(plan().skipping(at: at(0.2)).coverWait(at: at(0.2)), 0)
    }

    func testIdleClockCarriesOnThroughTheSwitch() {
        XCTAssertEqual(at(0.5).timeIntervalSince(plan(idle: 12).idleStart), 12.5, accuracy: 1e-6)
    }

    func testCardLiftsWithTheBoardButNotBeforeItCanBeRead() {
        func lift(_ elapsed: TimeInterval, ready: Bool, floor: TimeInterval = MatchIntroTiming.readableFloor,
                  held: Bool = true) -> Bool {
            MatchIntroTiming.canLift(elapsed: elapsed, boardReady: ready, floor: floor, heldBoard: held)
        }
        XCTAssertFalse(lift(1.7, ready: true))
        XCTAssertTrue(lift(1.8, ready: true))
        XCTAssertTrue(lift(0, ready: true, floor: 0))
        XCTAssertFalse(lift(5, ready: false), "a slow board stays behind the card")
        XCTAssertTrue(lift(8, ready: false))
        XCTAssertFalse(lift(2.4, ready: false, held: false))
        XCTAssertTrue(lift(2.5, ready: false, held: false))
    }

    func testBoardWaitsForTheCard() {
        XCTAssertGreaterThan(MatchIntroTiming.boardDelay, MatchIntroTiming.cardEntrance)
        XCTAssertLessThan(MatchIntroTiming.boardDelay, MatchIntroTiming.readableFloor)
    }
}
