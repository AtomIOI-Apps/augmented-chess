import ChessCore
import ChessCoreTestSupport
import Foundation // JSONEncoder for the log round-trip test only; the engine itself never imports Foundation.
import XCTest

final class ReplayTests: XCTestCase {
    let e = ChessEngine(catalog: TestAugments.fuzzCatalog())

    func testReplayFromSeedAndLogIsIdentical() throws {
        for seed in [UInt64(1), 2, 3, 99, 12345] {
            let report = RandomGame.play(engine: e, seed: seed, maxPlies: 200)
            XCTAssertEqual(report.violations, [])
            let s = report.state
            XCTAssertTrue(s.isOver)
            let replayed = try e.replay(config: s.config, log: s.log)
            XCTAssertEqual(replayed, s, "seed \(seed) replay diverged")
        }
    }

    func testSameSeedSameGame() {
        let a = RandomGame.play(engine: e, seed: 4242, maxPlies: 150).state
        let b = RandomGame.play(engine: e, seed: 4242, maxPlies: 150).state
        XCTAssertEqual(a, b)
        let c = RandomGame.play(engine: e, seed: 4243, maxPlies: 150).state
        XCTAssertNotEqual(a.log, c.log)
    }

    func testLogSurvivesJSONRoundTrip() throws {
        let s = RandomGame.play(engine: e, seed: 777, maxPlies: 120).state
        let data = try JSONEncoder().encode(LogFile(config: s.config, log: s.log))
        let decoded = try JSONDecoder().decode(LogFile.self, from: data)
        XCTAssertEqual(decoded.config, s.config)
        XCTAssertEqual(try e.replay(config: decoded.config, log: decoded.log), s)
        // The whole state is Codable too (save/restore a match in progress).
        XCTAssertEqual(try JSONDecoder().decode(MatchState.self, from: JSONEncoder().encode(s)), s)
    }

    func testTamperedLogIsRejected() throws {
        let s = RandomGame.play(engine: e, seed: 31, maxPlies: 100).state
        var log = s.log
        let i = try XCTUnwrap(log.firstIndex { if case .action(_, .move, _) = $0 { true } else { false } })
        log[i] = .action(.white, .move(Move(from: Square.named("e2"), to: Square.named("e7"))), elapsedMs: 0)
        XCTAssertThrowsError(try e.replay(config: s.config, log: log))
    }

    /// Shattered Board voids, for good, a square that a timed void would have freed on the same turn.
    func testATimedVoidCollapsedForGoodStaysAVoidWhenRepainted() {
        let report = RandomGame.play(engine: e, seed: 70_222, maxPlies: 250)
        XCTAssertEqual(report.violations, [])
    }

    func testFuzzSmoke() {
        var outcomes = Set<String>()
        var shieldBlocks = 0
        for g in 0..<40 {
            let r = RandomGame.play(engine: e, seed: 9000 + UInt64(g), maxPlies: 250)
            XCTAssertEqual(r.violations, [], "game \(g)")
            XCTAssertTrue(r.state.isOver)
            outcomes.insert("\(r.state.outcome!.reason)")
            shieldBlocks += r.shieldBlocks
        }
        XCTAssertTrue(outcomes.contains("kingCaptured"))
    }
}

struct LogFile: Codable {
    var config: MatchConfig
    var log: [LogEntry]
}
