// The players' pictures: ids of the app's own, and optional everywhere.

import ChessCore
import XCTest

@testable import MatchLink

final class PictureTests: XCTestCase {
    private func room(host: String?, guest: String?) throws -> (Room, [Delivery]) {
        var room = try Room.open(
            throughJSON(.create(versions: .current, name: "Ada", clock: .rapid5plus3, picture: host)), roomID: "r", code: "C",
            token: "a", seed: 1, hostPlaysWhite: false, now: 0).get().room
        let sent = try room.join(
            throughJSON(.join(versions: .current, code: "C", name: "Bo", picture: guest)), token: "b", now: 0).get()
        return (room, sent)
    }

    private func pictures(_ sent: [Delivery]) -> [[String?]?] {
        sent.compactMap { if case .snapshot(let s) = $0.message { throughJSON(s).pictures } else { nil } }
    }

    func testBothPhonesGetBothPicturesByColor() throws {
        let (_, sent) = try room(host: "king", guest: "pawnie-happy")
        XCTAssertEqual(pictures(sent), [["pawnie-happy", "king"], ["pawnie-happy", "king"]])
    }

    func testOnlyShortPlainIDsPass() throws {
        XCTAssertNil(pictureID(nil))
        for bad in ["", "https://example.com/a.png", "King", "a b", String(repeating: "a", count: 25)] {
            XCTAssertNil(pictureID(bad), bad)
        }
        let (_, sent) = try room(host: "../../x", guest: nil)
        XCTAssertEqual(pictures(sent), [[nil, nil], [nil, nil]])
    }

    func testPhonesAndRoomsFromBeforePictures() throws {
        let old = Data(#"{"type":"create","protocol":2,"rules":3,"name":"Ada"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(ClientMessage.self, from: old),
                       .create(versions: Versions(protocolNumber: 2, rulesNumber: 3), name: "Ada", clock: nil))
        let odd = Data(#"{"type":"join","protocol":2,"rules":3,"code":"C","name":"Bo","picture":7}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(ClientMessage.self, from: odd),
                       .join(versions: Versions(protocolNumber: 2, rulesNumber: 3), code: "C", name: "Bo"))
        // A room the server saved before the update, resumed after it.
        let (room, _) = try room(host: "king", guest: "pawn")
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(room)) as? [String: Any])
        XCTAssertNotNil(saved.removeValue(forKey: "pictures"))
        var restored = try JSONDecoder().decode(Room.self, from: JSONSerialization.data(withJSONObject: saved))
        let back = try restored.resume(.resume(versions: .current, roomID: "r", token: "a"), now: 1).get()
        let snapshot = try XCTUnwrap(back.deliveries.compactMap { if case .snapshot(let s) = $0.message { s } else { nil } }.first)
        XCTAssertNil(snapshot.pictures)
        XCTAssertEqual(try Replica(snapshot: snapshot).pictures, [nil, nil])
    }
}
