import ChessCore
import XCTest

@testable import MatchLink

final class RandomMatchTests: XCTestCase {
    /// Whole matches with the real catalog and ladder, with slow thinkers, dropped phones and
    /// resends mixed in.
    func testTwoHundredRandomMatchesStayInStep() {
        var draftsSeen = 0
        var timeoutEntries = 0
        var endings: [String: Int] = [:]
        var resumes = 0

        for seed in UInt64(0)..<200 {
            var picker = DeterministicRNG(seed: MatchSeed(seed), purpose: .simulation)
            var table = Table(
                seed: seed, clock: ClockConfig(initialMs: 30_000, incrementMs: 500), hostWhite: seed % 2 == 0)
            var steps = 0
            while !table.room.isOver {
                steps += 1
                if steps > 3_000 { return XCTFail("seed \(seed) did not end") }

                table.now += picker.nextInt(below: 40) == 0 ? 26_000 : picker.nextInt(below: 1_200)
                table.advance()
                if picker.nextInt(below: 60) == 0 {
                    let seat: Seat = picker.nextInt(below: 2) == 0 ? .host : .guest
                    if table.phones[seat]!.online { table.disconnect(seat) }
                }
                if table.room.isOver { break }

                guard let color = picker.pick(Table.engine.actors(table.state)) else {
                    return XCTFail("seed \(seed): nobody to act")
                }
                let seat = table.seat(color)
                if !table.phones[seat]!.online {
                    table.resume(seat)
                    resumes += 1
                }
                guard let action = picker.pick(Table.engine.legalActions(table.replica(seat).state, for: color))
                else { return XCTFail("seed \(seed): no legal action") }
                let message = table.message(action, by: color)
                let before = table.state.log.count
                let back = table.send(message, from: seat)
                XCTAssertNil(refusal(back), "seed \(seed)")
                XCTAssertEqual(table.state.log.count, before + 1, "seed \(seed)")
                if picker.nextInt(below: 20) == 0 {
                    XCTAssertEqual(table.send(message, from: seat), [], "seed \(seed): resend")
                }
                table.assertReplicasMatch()
                if testRun?.failureCount ?? 0 > 0 { return XCTFail("stopped at seed \(seed)") }
            }
            for seat in Seat.allCases where !table.phones[seat]!.online { table.resume(seat) }
            table.assertReplicasMatch()
            XCTAssertNil(table.room.nextDeadline)

            draftsSeen += table.state.draftHistory.count
            timeoutEntries += table.state.log.filter { if case .timeout = $0 { true } else { false } }.count
            endings["\(table.state.outcome!.reason)", default: 0] += 1
        }

        // The mix really was mixed.
        XCTAssertGreaterThan(draftsSeen, 400)
        XCTAssertGreaterThan(timeoutEntries, 50)
        XCTAssertGreaterThan(resumes, 100)
        XCTAssertGreaterThan(endings.count, 1, "\(endings)")
    }
}
