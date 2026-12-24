import XCTest
import ChessCore
@testable import AppCore

final class OnlineMatchCopyTests: XCTestCase {
    private func banner(_ phase: OnlinePhase = .playing, _ connection: OnlineConnection? = .connected,
                        _ friend: FriendPresence = .here, _ draw: OnlineDraw = .none) -> OnlineBanner? {
        OnlineBanner.of(phase: phase, connection: connection, friend: friend, draw: draw, friendName: "Alex")
    }

    func testOneBannerAndTheLinkComesFirst() {
        let lost = OnlineConnection.reconnecting(since: Date(timeIntervalSince1970: 0))
        XCTAssertNil(banner())
        XCTAssertEqual(banner(.playing, lost, .away, .offeredByFriend), .youReconnecting)
        XCTAssertEqual(banner(.playing, .connected, .away, .offeredByFriend), .friendReconnecting("Alex"))
        XCTAssertEqual(banner(.loading, lost), .youReconnecting)
        XCTAssertEqual(banner(.playing, .connected, .here, .offeredByFriend), .drawOffered("Alex"))
        XCTAssertEqual(banner(.playing, .connected, .here, .declined), .drawDeclined("Alex"))
        XCTAssertNil(banner(.playing, .connected, .here, .offeredByYou))
        XCTAssertNil(banner(.finished, lost, .away, .none))
    }

    func testOnlyLinkBannersWaitAndOnlyTheDeclineGoesByItself() {
        XCTAssertEqual(OnlineBanner.youReconnecting.delayMs, 1_000)
        XCTAssertEqual(OnlineBanner.friendReconnecting("Alex").title, "Alex is reconnecting…")
        XCTAssertEqual(OnlineBanner.drawOffered("Alex").delayMs, 0)
        XCTAssertNil(OnlineBanner.drawOffered("Alex").lifetimeMs)
        XCTAssertNotNil(OnlineBanner.drawDeclined("Alex").lifetimeMs)
    }

    func testRematchStates() {
        func state(_ r: OnlineRematch) -> OnlineRematchState { .of(r, friendName: "Alex", connected: true) }
        XCTAssertEqual(state(.none), .init(note: nil, button: "Rematch", enabled: true))
        XCTAssertEqual(state(.offeredByYou), .init(note: "Waiting for Alex", button: "Rematch sent", enabled: false))
        XCTAssertEqual(state(.offeredByFriend), .init(note: "Alex wants a rematch", button: "Rematch", enabled: true))
        XCTAssertEqual(state(.friendLeft), .init(note: "Alex left", button: "Rematch", enabled: false))
        XCTAssertFalse(OnlineRematchState.of(.none, friendName: "Alex", connected: false).enabled)
    }

    func testStatusLinesAndResultWords() {
        XCTAssertEqual(OnlineMatchCopy.friendStatus(.black, theirTurn: true), "Black · Their turn")
        XCTAssertEqual(OnlineMatchCopy.ownStatus(.white, yourTurn: true, offline: false, sending: false), "Your Turn")
        XCTAssertEqual(OnlineMatchCopy.ownStatus(.white, yourTurn: true, offline: true, sending: true), "Offline")
        XCTAssertEqual(OnlineMatchCopy.ownStatus(.white, yourTurn: false, offline: false, sending: true),
                       "White · Sending move")
        XCTAssertEqual(OnlineMatchCopy.headline(.loss), "You lost")
        XCTAssertEqual(OnlineMatchCopy.subtitle(.drawAgreed, timeControl: .blitz3),
                       "by agreement · Friend Duel \(TimeControl.blitz3.label)")
    }
}
