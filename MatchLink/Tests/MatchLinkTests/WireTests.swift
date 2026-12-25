// Message JSON, names, the rules number and the fingerprint.

import ChessCore
import XCTest

@testable import MatchLink

final class MessageTests: XCTestCase {
    private func json<T: Encodable>(_ value: T) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    func testEveryMessageHasATypeAndRoundTrips() throws {
        let clients: [ClientMessage] = [
            .create(versions: .current, name: "Ada", clock: .rapid5plus3),
            .create(versions: .current, name: "Ada", clock: nil),
            .join(versions: .current, code: "C", name: "Bo"), .resume(versions: .current, roomID: "r", token: "t"),
            .ready(game: 1), .act(game: 1, counter: 2, action: .draftPick(slot: 1)), .resign(game: 1),
            .offerDraw(game: 1), .answerDraw(game: 1, accept: true), .offerRematch(game: 1), .leave,
        ]
        for message in clients {
            XCTAssertNotNil(try json(message)["type"] as? String, "\(message)")
            XCTAssertEqual(throughJSON(message), message)
        }
        let table = Table()
        let snapshot = try XCTUnwrap(
            table.phones[.host]!.inbox.compactMap { if case .snapshot(let s) = $0 { s } else { nil } }.first)
        let servers: [ServerMessage] = [
            .seated(roomID: "r", token: "t", code: "C", color: nil),
            .seated(roomID: "r", token: "t", code: "C", color: .black), .snapshot(snapshot),
            .entry(game: 1, index: 0, entry: .timeout(.white), clocks: [1, 2], fingerprint: .max),
            .started(game: 1), .ended(game: 1, winner: nil, reason: .agreedDraw), .drawOffered(game: 1, by: .white),
            .drawDeclined(game: 1), .rematchOffered(game: 1, by: .black), .presence(color: .white, connected: false),
            .opponentLeft, .refused(.codeUsed),
        ]
        for message in servers {
            XCTAssertNotNil(try json(message)["type"] as? String, "\(message)")
            XCTAssertEqual(throughJSON(message), message)
        }
        let create = try json(clients[0])
        XCTAssertEqual(create["type"] as? String, "create")
        XCTAssertEqual(create["protocol"] as? Int, protocolVersion)
        XCTAssertEqual(create["rules"] as? Int, rulesVersion)
    }

    func testAnUnknownTypeIsAClearError() {
        let data = Data(#"{"type":"dance"}"#.utf8)
        func check<T: Decodable>(_ type: T.Type) {
            XCTAssertThrowsError(try JSONDecoder().decode(T.self, from: data)) { error in
                guard case DecodingError.dataCorrupted(let context) = error else { return XCTFail("\(error)") }
                XCTAssertEqual(context.debugDescription, "unknown message type \"dance\"")
            }
        }
        check(ClientMessage.self)
        check(ServerMessage.self)
        XCTAssertThrowsError(try JSONDecoder().decode(ClientMessage.self, from: Data("{}".utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(ClientMessage.self, from: Data(#"{"type":"act"}"#.utf8)))
    }

    func testNamesAreTrimmedCappedAndNeverEmpty() {
        XCTAssertEqual(displayName("  Ada \n"), "Ada")
        XCTAssertEqual(displayName("   "), "Player")
        XCTAssertEqual(displayName(""), "Player")
        XCTAssertEqual(displayName(String(repeating: "a", count: 40)), String(repeating: "a", count: 24))
        XCTAssertEqual(displayName(String(repeating: "a", count: 23) + " bc"), String(repeating: "a", count: 23))
    }
}

final class RulesVersionTests: XCTestCase {
    func testTheAugmentListIsPinnedToTheRulesNumber() {
        XCTAssertEqual(rulesVersion, 2, "update the list below together with rulesVersion")
        XCTAssertEqual(
            AugmentCatalog.standard.ids.map(\.rawValue),
            [
                "forwardMarch", "flankGuard", "sidestep", "crossover", "bountyHunter", "sanctuaryTiles",
                "quickCastling", "reinforcements", "twinStep", "knightlyMajesty", "ricochetBishops", "sixfoldCheck",
                "ascendedMonarch", "phantomCavalry", "heirApparent", "necromancersToll", "vanguardSwap",
                "recombobulator", "glassCannon", "shatteredBoard", "doubleTime",
            ],
            "The augment list changed: raise rulesVersion in ChessCore, then update this list")
    }
}

final class FingerprintTests: XCTestCase {
    func testEqualAfterAJSONRoundTrip() {
        var table = Table()
        table.pickBoth()
        for _ in 0..<6 { table.move() }
        var state = table.state
        state.statuses = [3: PieceStatus(shield: 1, tags: ["b": 2, "a": 1]), 20: PieceStatus(isHeir: true)]
        state.tiles[27] = TileState(.normal, owner: .black, expiresAtTurn: 4)
        XCTAssertEqual(throughJSON(state).fingerprint, state.fingerprint)
        XCTAssertNotEqual(state.fingerprint, table.state.fingerprint)
    }

    /// A different number here means the algorithm changed: phones and referee would disagree.
    func testPinnedValue() throws {
        let state = try ChessEngine().newMatch(
            MatchConfig(seed: MatchSeed(1), rules: .classic, clock: .rapid5plus3, draft: .none))
        XCTAssertEqual(state.fingerprint, 4_467_937_072_453_636_312)
    }
}
