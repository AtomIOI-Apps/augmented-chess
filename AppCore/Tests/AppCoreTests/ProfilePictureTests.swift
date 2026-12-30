import ChessCore
import Foundation
import MatchLink
import XCTest
@testable import AppCore

/// The username, the picture and what others get to see of them.
@MainActor
final class ProfilePictureTests: XCTestCase {
    func testUsernames() {
        XCTAssertEqual(PlayerProfile.username("  Rowan \n"), "Rowan")
        XCTAssertEqual(PlayerProfile.username("Ro\nwan"), "Ro wan")
        XCTAssertNil(PlayerProfile.username(" \n "))
        XCTAssertEqual(PlayerProfile.username(String(repeating: "a", count: 17) + " bc"), String(repeating: "a", count: 17))
        // The server must not cut a name the profile allows.
        XCTAssertLessThanOrEqual(PlayerProfile.nameLimit, maxNameLength)
        let store = AppStore(fileURL: nil)
        XCTAssertTrue(store.rename(" Rowan "))
        XCTAssertFalse(store.rename("  "))
        XCTAssertEqual(store.profile.name, "Rowan")
    }

    func testAPhotoAndAPictureTakeEachOthersPlace() {
        let store = AppStore(fileURL: nil)
        XCTAssertEqual(store.profile.picture, .standard)
        store.choose(.knight)
        XCTAssertEqual(store.profile.sharedPicture, "knight")
        XCTAssertTrue(store.usePhoto(Data([1, 2])))
        XCTAssertNil(store.profile.sharedPicture, "the player's own photo is told to nobody")
        XCTAssertFalse(store.usePhoto(Data(count: PlayerProfile.photoByteLimit + 1)))
        XCTAssertEqual(store.profile.photo, Data([1, 2]))
        store.choose(.queen)
        XCTAssertNil(store.profile.photo)
        XCTAssertEqual(store.profile.picture, .queen)
    }

    func testEveryPictureCanBeSentToAFriend() {
        for picture in ProfilePicture.allCases { XCTAssertEqual(pictureID(picture.rawValue), picture.rawValue) }
    }

    /// Builds from before pictures: they need `crest`, and do not know the new fields.
    func testSavesOfOlderBuilds() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(PlayerProfile(name: "Rowan"))) as? [String: Any])
        XCTAssertEqual(object["crest"] as? String, "crest-hooded")
        object["pictureID"] = nil
        object["photo"] = nil
        let old = try JSONDecoder().decode(PlayerProfile.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(old.name, "Rowan")
        XCTAssertEqual(old.picture, .standard)
        object["pictureID"] = "from-a-later-build"
        XCTAssertEqual(try JSONDecoder().decode(PlayerProfile.self, from: JSONSerialization.data(withJSONObject: object)).picture, .standard)
    }

    /// An older app would drop a picture by writing the account back, so it must not.
    func testOnlyAnAccountWithAPictureIsClosedToOlderApps() throws {
        var profile = PlayerProfile()
        XCTAssertEqual(AccountDocument(profile: profile, matches: []).version, 1)
        profile.photo = Data([1])
        let document = AccountDocument(profile: profile, matches: [])
        XCTAssertEqual(document.version, 2)
        XCTAssertEqual(try AccountDocument.read(AppStore.encoder.encode(document)), document)
        XCTAssertEqual(AccountDocument.merge(phone: document, account: document, joining: true), document)
    }

    func testChosenAugmentsCountEveryMatch() {
        func match(_ result: MatchResult, _ augments: [String]) -> MatchRecord {
            MatchRecord(date: Date(), mode: .casual, opponentName: "Isla", opponentBotID: "isla", playedWhite: true,
                        result: result, ratingBefore: nil, ratingAfter: nil, turns: 9, durationSeconds: 90,
                        endReason: .checkmate, timeControl: .blitz5, playerAugments: augments, opponentAugments: ["crossover"],
                        stageTiers: [])
        }
        let stats = CareerStats(records: [match(.loss, ["b", "a"]), match(.loss, ["b"]), match(.win, ["c", "a"]), match(.draw, ["d"])],
                                profile: PlayerProfile(), now: Date())
        XCTAssertEqual(stats.chosenAugments.map(\.id), ["a", "b", "c", "d"], "chosen most, then won most, then by name")
        XCTAssertEqual(stats.chosenAugments.map(\.matches), [2, 2, 1, 1])
        XCTAssertEqual(stats.chosenAugments[0].winRate, 0.5)
    }

    func testTheFriendsPictureReachesTheMatchAndTheReview() throws {
        func opponent(_ picture: String?) throws -> MatchSetup {
            let opened = try Room.open(
                .create(versions: .current, name: "Rowan", clock: TimeControl.blitz5.clock, picture: "king"), roomID: "r",
                code: "C", token: "a", seed: 1, hostPlaysWhite: true, now: 0).get()
            var room = opened.room
            let sent = try room.join(.join(versions: .current, code: "C", name: "Morgan", picture: picture), token: "b", now: 0).get()
            let snapshot = try XCTUnwrap(sent.compactMap { delivery -> Snapshot? in
                if delivery.seat == .host, case .snapshot(let s) = delivery.message { s } else { nil }
            }.first)
            return MatchController(replica: try Replica(snapshot: snapshot), recordID: UUID(), settings: GameSettings(),
                                   output: RemoteOutput(play: { _ in }, resign: {}, offerDraw: {})).setup
        }
        let setup = try opponent("knight")
        XCTAssertEqual(setup.opponentPicture, .knight)
        XCTAssertEqual(StoredSetup(setup).setup?.opponentPicture, .knight)
        XCTAssertNil(try opponent(nil).opponentPicture)
        XCTAssertNil(try opponent("from-a-later-build").opponentPicture)
    }
}
