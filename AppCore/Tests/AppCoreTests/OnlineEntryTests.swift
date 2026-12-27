import Foundation
import XCTest
import ChessCore
import MatchLink
@testable import AppCore

final class OnlineEntryTests: XCTestCase {
    func testRefereeAddress() {
        XCTAssertEqual(RefereeAddress("wss://example.com")?.url.absoluteString, "wss://example.com/v1/match")
        XCTAssertEqual(RefereeAddress(" wss://example.com/v1/match ")?.url.absoluteString,
                       "wss://example.com/v1/match")
        XCTAssertEqual(RefereeAddress("ws://127.0.0.1:8080/")?.url.absoluteString,
                       "ws://127.0.0.1:8080/v1/match")
        for bad in [nil, "", "$(REFEREE_URL)", "example.com", "ws://example.com", "https://example.com",
                    "wss://", "wss:"] {
            XCTAssertNil(RefereeAddress(bad), bad ?? "nil")
        }
    }

    func testCodeField() {
        XCTAssertEqual(OnlineCode.entry("k7qf 2m9x"), "K7QF-2M9X")
        XCTAssertEqual(OnlineCode.entry("K7QF-2M9X-extra"), "K7QF-2M9X")
        XCTAssertEqual(OnlineCode.entry("k7q!"), "K7Q")
        XCTAssertTrue(OnlineCode.isComplete("K7QF-2M9X"))
        XCTAssertFalse(OnlineCode.isComplete("K7QF-2M9"))
        // The field keeps the text as typed or pasted; these are read from it.
        for raw in ["k7qf2m9x", "k7qf-2m9x", " K7QF 2M9X ", "K7QF\u{2013}2M9X"] {
            XCTAssertTrue(OnlineCode.isComplete(raw), raw)
            XCTAssertEqual(OnlineCode.entry(raw), "K7QF-2M9X", raw)
        }
        XCTAssertFalse(OnlineCode.isComplete("K7QF2M9XA"))
        XCTAssertEqual(OnlineCode.typed("k7qf-2"), "K7QF2")
        XCTAssertEqual(OnlineCode.spoken("K7QF-2M9X"), "K 7 Q F, 2 M 9 X")
        XCTAssertEqual(OnlineCode.shareText("k7qf2m9x"), "Join my chess game: K7QF-2M9X")
    }

    func testEveryFailureHasWordsAndAnAction() {
        for failure in OnlineFailure.allCases {
            for waiting in [false, true] {
                let copy = OnlineFailureCopy.of(failure, whileWaiting: waiting)
                XCTAssertFalse(copy.title.isEmpty)
                XCTAssertFalse(copy.message.isEmpty)
            }
        }
        XCTAssertEqual(OnlineFailure.allCases.count, 8)
        XCTAssertEqual(OnlineFailureCopy.of(.updateNeeded).action, .update)
        XCTAssertEqual(OnlineFailureCopy.of(.busy).action, .tryAgain)
        XCTAssertEqual(OnlineFailureCopy.of(.wrongCode).action, .editCode)
        XCTAssertEqual(OnlineFailureCopy.of(.matchGone, whileWaiting: true).title, "That game has expired")
        XCTAssertEqual(OnlineFailureCopy.of(.outOfSync).action, .back)
    }

    func testPreferencesFromOldSaves() throws {
        let old = try JSONDecoder().decode(DuelPrefs.self, from: Data(#"{"whiteName":"Rowan"}"#.utf8))
        XCTAssertEqual(old.place, .samePhone)
        XCTAssertEqual(old.onlineTimeControl, .blitz5)
        XCTAssertEqual(old.onlineName(profileName: "Morgan"), "Morgan")
        let odd = try JSONDecoder().decode(
            DuelPrefs.self, from: Data(#"{"place":"moon","onlineTimeControl":7,"onlineName":"Kit"}"#.utf8))
        XCTAssertEqual(odd.place, .samePhone)
        XCTAssertEqual(odd.onlineTimeControl, .blitz5)
        XCTAssertEqual(odd.onlineName(profileName: "Morgan"), "Kit")
        var kept = DuelPrefs()
        kept.place = .online
        kept.onlineTimeControl = .rapid10
        XCTAssertEqual(try JSONDecoder().decode(DuelPrefs.self, from: JSONEncoder().encode(kept)), kept)
    }

    func testMessagesGoAsTheRefereeReadsThem() throws {
        let sent = ClientMessage.join(versions: .current, code: "K7QF2M9X", name: "Rowan")
        let data = try JSONEncoder().encode(sent)
        XCTAssertEqual(try JSONDecoder().decode(ClientMessage.self, from: data), sent)
    }

    @MainActor
    func testWhenOnlinePlayIsOffered() {
        func make(_ enabled: Bool, _ arguments: [String], _ address: String?) -> OnlineService? {
            OnlineService.make(enabled: enabled, arguments: arguments, address: address, settings: GameSettings())
        }
        XCTAssertNil(make(false, [], "wss://example.com"))
        XCTAssertNil(make(true, [], ""))
        XCTAssertNil(make(true, [], nil))
        XCTAssertNotNil(make(false, ["-uiTestOnline"], nil)?.referee)
        XCTAssertNil(make(false, ["-uiTestOnline"], nil)?.session.savedMatch)
        XCTAssertEqual(make(false, ["-uiTestOnline", "-uiTestOnlineRejoin"], nil)?.session.savedMatch?.friendName,
                       "Alex")
    }

    @MainActor
    func testTheUITestJoinCodeOpensTheFriendsGame() throws {
        let service = try XCTUnwrap(OnlineService.make(
            enabled: false, arguments: ["-uiTestOnline", "-uiTestOnlineJoin"], address: nil,
            settings: GameSettings()))
        XCTAssertEqual(service.referee?.room?.code, OnlineService.uiTestJoinCode)
    }

    /// The timing and failures the UI tests rely on, with the referee pumping itself.
    @MainActor
    func testTheUITestScripts() async throws {
        func make(_ extra: [String] = []) throws -> OnlineService {
            let service = try XCTUnwrap(OnlineService.make(
                enabled: false, arguments: ["-uiTestOnline"] + extra, address: nil, settings: GameSettings()))
            service.referee?.autoDelayMs = 5
            service.referee?.friendJoinDelayMs = 300
            return service
        }
        func settle(_ done: () -> Bool) async throws {
            for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertTrue(done())
        }

        let service = try make()
        let session = service.session
        session.create(name: "Rowan", timeControl: .blitz5)
        try await settle { if case .waitingForFriend = session.phase { true } else { false } }
        try await settle { session.controller?.setup.opponentName == "Alex" }

        for (argument, failure) in [("-uiTestOnlineOffline", OnlineFailure.serverUnreachable),
                                    ("-uiTestOnlineOutdated", .updateNeeded),
                                    ("-uiTestOnlineUsed", .codeUsed)] {
            let failing = try make([argument])
            if failure == .codeUsed {
                failing.session.join(code: "k7qf2m9x", name: "Rowan")
            } else {
                failing.session.create(name: "Rowan", timeControl: .blitz5)
            }
            try await settle { failing.session.phase == .failed(failure) }
        }

        let joining = try make(["-uiTestOnlineJoin"])
        joining.session.join(code: "x2wm2b2c", name: "Rowan")
        try await settle { joining.session.controller != nil }
    }

    /// The matches the UI tests open the app into: one still running, and one left for a minute.
    @MainActor
    func testTheUITestClosedMatches() throws {
        for (argument, phase) in [("-uiTestOnlineClosed", OnlinePhase.playing), ("-uiTestOnlineClosedLate", .finished)] {
            let service = try XCTUnwrap(OnlineService.make(
                enabled: false, arguments: ["-uiTestOnline", argument], address: nil, settings: GameSettings()))
            XCTAssertEqual(service.session.savedMatch?.friendName, "Alex")
            XCTAssertNotNil(service.session.savedMatch?.backBy)
            service.session.rejoin()
            service.referee?.run()
            XCTAssertEqual(service.session.phase, phase)
            XCTAssertEqual(service.session.controller?.endReason, phase == .finished ? .abandoned : nil)
        }
    }

    @MainActor
    func testLeaveFromAFreshLaunchWithTheServerUnreachable() {
        let referee = LocalReferee()
        referee.isUnreachable = true
        let seats = SavedSeatStore(fileURL: nil)
        seats.save(SavedSeat(roomID: "room", token: "token", friendName: "Alex"))
        let session = OnlineSession(settings: GameSettings(), seats: seats, link: { referee.makeLink() })
        XCTAssertNotNil(session.savedMatch)
        XCTAssertNil(session.leave())
        referee.run()
        XCTAssertNil(session.savedMatch)
        XCTAssertNil(seats.seat)
        XCTAssertEqual(session.phase, .idle)
    }

    @MainActor
    func testLeaveWhileARejoinIsStillTrying() {
        let referee = LocalReferee()
        referee.isUnreachable = true
        let seats = SavedSeatStore(fileURL: nil)
        seats.save(SavedSeat(roomID: "room", token: "token", friendName: nil))
        let session = OnlineSession(settings: GameSettings(), seats: seats,
                                    wait: { _, _ in }, link: { referee.makeLink() })
        session.rejoin()
        referee.run()
        XCTAssertEqual(session.phase, .connecting)
        _ = session.leave()
        XCTAssertNil(seats.seat)
        XCTAssertEqual(session.phase, .idle)
    }

    @MainActor
    func testLeaveFromAFreshLaunchIsALossWhenTheServerAnswers() {
        let referee = LocalReferee(hostPlaysWhite: true)
        func phone(_ seats: SavedSeatStore) -> OnlineSession {
            OnlineSession(settings: GameSettings(), seats: seats, wait: { _, _ in }, link: { referee.makeLink() })
        }
        let seats = SavedSeatStore(fileURL: nil)
        let host = phone(seats), guest = phone(SavedSeatStore(fileURL: nil))
        host.create(name: "Rowan", timeControl: .blitz3)
        referee.run()
        guest.join(code: referee.room?.code ?? "", name: "Morgan")
        referee.run()
        host.boardReady()
        guest.boardReady()
        referee.run()
        XCTAssertEqual(guest.phase, .playing)
        host.enteredBackground()
        referee.run()
        _ = phone(seats).leave()
        referee.run()
        XCTAssertNil(seats.seat)
        XCTAssertEqual(guest.phase, .finished)
    }

    @MainActor
    func testTheCodeSurvivesATripToAnotherApp() {
        let referee = LocalReferee()
        let session = OnlineSession(settings: GameSettings(), seats: SavedSeatStore(fileURL: nil),
                                    wait: { _, _ in }, link: { referee.makeLink() })
        session.create(name: "Rowan", timeControl: .blitz3)
        referee.run()
        let waiting = session.phase
        guard case .waitingForFriend = waiting else { return XCTFail("no code") }
        session.enteredBackground()
        referee.run()
        XCTAssertEqual(session.phase, waiting)
        session.enteredForeground()
        referee.run()
        XCTAssertEqual(session.phase, waiting)
        XCTAssertEqual(session.connection, .connected)
    }
}
