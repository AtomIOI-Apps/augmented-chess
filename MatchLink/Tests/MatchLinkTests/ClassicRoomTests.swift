// Classic chess online: the creator asks for a room without augments.

import ChessCore
import XCTest

@testable import MatchLink

final class ClassicRoomTests: XCTestCase {
    private func room(augments: Bool) throws -> (room: Room, snapshots: [Snapshot]) {
        var room = try Room.open(
            throughJSON(.create(versions: .current, name: "Ada", clock: .rapid5plus3, augments: augments)), roomID: "r",
            code: "C", token: "a", seed: 7, hostPlaysWhite: true, now: 0).get().room
        let sent = try room.join(throughJSON(.join(versions: .current, code: "C", name: "Bo")), token: "b", now: 0).get()
        return (room, sent.compactMap { if case .snapshot(let s) = $0.message { throughJSON(s) } else { nil } })
    }

    func testAClassicRoomNeverDraftsNotEvenInTheRematch() throws {
        var (room, snapshots) = try room(augments: false)
        XCTAssertEqual(snapshots.count, 2)
        for snapshot in snapshots {
            XCTAssertEqual(snapshot.config.draft.stagesAfterFullTurns, [])
            XCTAssertNoThrow(try Replica(snapshot: snapshot))
        }
        // The server restarts in between.
        room = throughJSON(room)
        for game in 1...2 {
            XCTAssertEqual(room.game, game)
            for seat in Seat.allCases { _ = room.handle(.ready(game: game), from: seat, now: 1, freshSeed: 8) }
            XCTAssertTrue(room.started)
            let state = try XCTUnwrap(room.state)
            XCTAssertEqual(state.phase, .play, "the first move comes at once")
            XCTAssertTrue(state.rules.isStandard)
            _ = room.handle(.resign(game: game), from: .host, now: 2, freshSeed: 8)
            for seat in Seat.allCases { _ = room.handle(.offerRematch(game: game), from: seat, now: 3, freshSeed: 9) }
        }
        XCTAssertEqual(room.game, 3)
    }

    func testAugmentsStayTheDefault() throws {
        XCTAssertNotNil(try room(augments: true).room.state?.draft)
        // A phone from before the choice, and a room saved before it.
        let old = Data(#"{"type":"create","protocol":2,"rules":3,"name":"Ada"}"#.utf8)
        guard case .create(_, _, _, _, let augments) = try JSONDecoder().decode(ClientMessage.self, from: old) else {
            return XCTFail("not a create")
        }
        XCTAssertTrue(augments)
        let sent = try JSONEncoder().encode(ClientMessage.create(versions: .current, name: "Ada", clock: nil))
        XCTAssertFalse(String(decoding: sent, as: UTF8.self).contains("augments"), "older servers see the old message")

        let waiting = try Room.open(
            .create(versions: .current, name: "Ada", clock: .rapid5plus3), roomID: "r", code: "C", token: "a", seed: 7,
            hostPlaysWhite: true, now: 0).get().room
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(waiting)) as? [String: Any])
        XCTAssertNotNil(saved.removeValue(forKey: "augments"))
        var restored = try JSONDecoder().decode(Room.self, from: JSONSerialization.data(withJSONObject: saved))
        _ = try restored.join(.join(versions: .current, code: "C", name: "Bo"), token: "b", now: 0).get()
        XCTAssertNotNil(restored.state?.draft)
    }
}
