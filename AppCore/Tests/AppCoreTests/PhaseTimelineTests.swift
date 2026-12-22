import XCTest
@testable import AppCore

final class PhaseTimelineTests: XCTestCase {
    private let tap = ContinuousClock.now
    private func at(_ ms: Int) -> ContinuousClock.Instant { tap.advanced(by: .milliseconds(ms)) }

    func testPhasesAreRelativeToTheTapAndInStartOrder() {
        var t = PhaseTimeline()
        t.add("build", from: at(300), to: at(1500))
        let preload = t.begin("preload", at: at(-5000))
        t.end(preload, at: at(-4100))
        XCTAssertEqual(t.report(tap: tap, now: at(2000)),
                       "blocked=0 preblocked=0 preload=900@-5000,main0 build=1200@300")
    }

    func testRepeatedCallsMergeIntoSumAndCount() {
        var t = PhaseTimeline()
        t.add("clone", from: at(100), to: at(110))
        t.add("clone", from: at(500), to: at(530))
        XCTAssertEqual(t.report(tap: tap, now: at(600)), "blocked=0 preblocked=0 clone=40@100x2")
    }

    func testUnfinishedPhaseIsReportedOpen() {
        var t = PhaseTimeline()
        _ = t.begin("audioStart", at: at(-20))
        XCTAssertEqual(t.report(tap: tap, now: at(600)), "blocked=0 preblocked=0 audioStart=open@-20,main0")
    }

    func testStallsSplitAtTheTapAndOverlapAsyncPhases() {
        var t = PhaseTimeline()
        let load = t.begin("preload", at: at(-300))
        t.end(load, at: at(200))
        t.addStall(from: at(-100), to: at(50))
        t.addStall(from: at(150), to: at(400))
        XCTAssertEqual(t.report(tap: tap, now: at(500)),
                       "blocked=300 preblocked=100 preload=500@-300,main200 stall=150@-100 stall=250@150")
    }

    func testOnlyTheLongestStallsAreListedInTimeOrder() {
        var t = PhaseTimeline()
        t.addStall(from: at(0), to: at(300))
        t.addStall(from: at(400), to: at(470))
        t.addStall(from: at(500), to: at(900))
        XCTAssertEqual(t.report(tap: tap, now: at(1000), maxStalls: 2),
                       "blocked=770 preblocked=0 stall=300@0 stall=400@500")
    }

    func testRemoveFinishedKeepsOpenPhasesClosable() {
        var t = PhaseTimeline()
        t.add("build", from: at(0), to: at(10))
        t.addStall(from: at(0), to: at(100))
        let open = t.begin("audioStart", at: at(20))
        t.removeFinished()
        t.end(open, at: at(70))
        XCTAssertEqual(t.report(tap: tap, now: at(100)), "blocked=0 preblocked=0 audioStart=50@20,main0")
    }
}
