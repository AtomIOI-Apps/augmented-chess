import ChessCore
import Foundation
import MatchLink
import XCTest

@testable import RefereeKit

/// Two robots in one room.
func robots(
    _ url: String, games: Int = 1, drops: Double = 0, delay: Int = 1, seed: UInt64 = 1
) async -> (RobotReport, RobotReport) {
    let (codes, found) = AsyncStream.makeStream(of: String.self)
    var options = RobotOptions(url: url, entry: .create(ClockConfig(initialMs: 120_000, incrementMs: 0)))
    (options.games, options.dropChance, options.delayMs, options.seed) = (games, drops, delay, seed)
    let creator = Robot(options: options) { found.yield($0) }
    async let first = creator.run()
    var iterator = codes.makeAsyncIterator()
    let code = await iterator.next()!
    options.entry = .join(code: code)
    options.seed = seed &+ 1
    let second = await Robot(options: options).run()
    return (await first, second)
}

final class PlayTests: XCTestCase {
    func testRobotsPlayAMatchAndARematch() async throws {
        let server = try await TestServer()
        let (a, b) = await robots(server.url, games: 2)
        XCTAssertTrue(a.succeeded, "\(a)")
        XCTAssertTrue(b.succeeded, "\(b)")
        XCTAssertEqual(a.games, 2)
        XCTAssertEqual(a.finals, b.finals)
        await server.stop()
    }

    func testRobotsFinishThroughDrops() async throws {
        let server = try await TestServer()
        let (a, b) = await robots(server.url, games: 2, drops: 0.15, seed: 7)
        XCTAssertTrue(a.succeeded, "\(a)")
        XCTAssertTrue(b.succeeded, "\(b)")
        XCTAssertGreaterThan(a.drops + b.drops, 0)
        XCTAssertEqual(a.finals, b.finals)
        await server.stop()
    }

    func testRematchSwapsColors() async throws {
        let server = try await TestServer()
        let (host, guest) = await startedMatch(server.url)
        let color = host.color
        host.link.send(.resign(game: 1))
        await guest.wait("for the end") { $0.replica!.isOver }
        XCTAssertEqual(guest.replica!.result?.winner, color.opponent)
        host.link.send(.offerRematch(game: 1))
        guest.link.send(.offerRematch(game: 1))
        await host.wait("for game 2") { $0.replica!.game == 2 }
        await guest.wait("for game 2") { $0.replica!.game == 2 }
        XCTAssertEqual(host.color, color.opponent)
        await server.stop()
    }

    func testCutMidDraftAndMidTurnThenRejoin() async throws {
        let server = try await TestServer()
        let (host, guest) = await startedMatch(server.url)
        XCTAssertNotNil(host.state.draft)

        guest.cut()
        await host.wait("to see the guest gone") { $0.replica!.connected[guest.color.rawValue] == false }
        let count = host.state.log.count
        _ = host.act()
        await host.wait { $0.state.log.count > count }
        await guest.resume()
        XCTAssertEqual(guest.state.fingerprint, host.state.fingerprint)
        await host.wait("to see the guest back") { $0.replica!.connected[guest.color.rawValue] }
        await finishDraft(host, guest)

        let mover = host.color == host.state.sideToMove ? host : guest
        let other = mover === host ? guest : host
        mover.cut()
        await other.wait { $0.replica!.connected[mover.color.rawValue] == false }
        XCTAssertNil(other.replica!.result, "a dropped connection is never a resignation")
        await mover.resume()
        for _ in 0..<6 { await playOne(host, guest) }
        XCTAssertEqual(host.state.fingerprint, guest.state.fingerprint)
        host.link.send(.resign(game: 1))
        await guest.wait { $0.replica!.isOver }
        await server.stop()
    }

    func testReplacedSocketClosingLateLeavesThePlayerOnline() async throws {
        let server = try await TestServer()
        let (host, guest) = await startedMatch(server.url)
        let second = Phone(server.url)
        (second.roomID, second.token) = (host.roomID, host.token)
        second.link.send(.resume(versions: .current, roomID: host.roomID, token: host.token))
        await second.wait { $0.replica != nil }
        let oldClosed = await host.waitClosed()
        XCTAssertTrue(oldClosed, "the older socket is closed")
        while await guest.step(.milliseconds(500)) {}
        XCTAssertTrue(guest.replica!.connected[second.color.rawValue])
        XCTAssertFalse(guest.received.contains(.presence(color: second.color, connected: false)))
        await finishDraft(second, guest)
        await server.stop()
    }

    func testARepeatAfterADropIsPlayedOnce() async throws {
        let server = try await TestServer()
        let (host, guest) = await startedMatch(server.url)
        await finishDraft(host, guest)
        let mover = host.color == host.state.sideToMove ? host : guest
        let other = mover === host ? guest : host
        let count = mover.state.log.count
        let message = mover.act()
        await mover.wait { $0.state.log.count > count }
        await mover.resume()
        mover.link.send(message)
        await other.wait { $0.state.log.count > count }
        // The reply is next in line, so anything the repeat caused would have come first.
        await playOne(host, guest)
        XCTAssertEqual(host.state.log.count, count + 2)
        XCTAssertEqual(mover.refusals, [])
        await server.stop()
    }

    func testTheFlagFallsWithNobodyConnected() async throws {
        let server = try await TestServer()
        let (host, guest) = await startedMatch(server.url, initialMs: 1_000)
        await finishDraft(host, guest)
        host.cut()
        guest.cut()
        try await Task.sleep(for: .milliseconds(1_700))
        let saved = Store.savedRooms(server.settings.dataFolder)
        XCTAssertEqual(saved.first?.room.state?.isOver, true, "decided before anybody came back")
        await host.resume()
        XCTAssertTrue(host.state.isOver)
        await server.stop()
    }

    /// The room's own timer ends the match: no phone says anything, or is even connected.
    func testAMinuteAwayEndsTheMatchWithoutAnyMessage() async throws {
        let server = try await TestServer()
        let (host, guest) = await startedMatch(server.url, initialMs: 600_000)
        await finishDraft(host, guest)
        host.cut()
        await guest.wait("to see the host gone") { $0.replica!.connected[host.color.rawValue] == false }
        server.time.advance(ms: Room.awayGraceMs - 1_500)
        // Only so that the timer is set again after the jump in time. The guest's own minute starts here.
        guest.cut()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNil(Store.savedRooms(server.settings.dataFolder).first?.room.result, "not before the minute")
        try await Task.sleep(for: .milliseconds(2_000))
        let result = ManualResult(winner: guest.color, reason: .abandoned)
        XCTAssertEqual(Store.savedRooms(server.settings.dataFolder).first?.room.result, result)
        await host.resume()
        XCTAssertEqual(host.replica?.result, result)
        await server.stop()
    }
}

extension Store {
    static func savedRooms(_ folder: String) -> [SavedRoom] {
        (try? Store(folder: folder))?.load(log: Log { _ in }) ?? []
    }
}
