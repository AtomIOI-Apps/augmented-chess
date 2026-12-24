import Foundation
import XCTest
import ChessCore
import MatchLink
@testable import AppCore

/// Two phones against a real referee over `WebSocketLink`. Skipped unless `REFEREE_TEST_URL`
/// is set. The address is never printed.
@MainActor
final class WebSocketLinkTests: XCTestCase {
    @MainActor
    private final class Phone {
        private(set) var link: WebSocketLink?
        let seats = SavedSeatStore(fileURL: nil)
        private(set) var session: OnlineSession!

        init(_ url: URL) {
            session = OnlineSession(settings: GameSettings(), seats: seats, link: { [unowned self] in
                let link = WebSocketLink(url: url)
                self.link = link
                return link
            })
        }
    }

    private func address() throws -> URL {
        let value = ProcessInfo.processInfo.environment["REFEREE_TEST_URL"]
        try XCTSkipIf(value?.isEmpty ?? true, "REFEREE_TEST_URL is not set")
        return try XCTUnwrap(RefereeAddress(value), "REFEREE_TEST_URL is not a usable address").url
    }

    private func until(_ what: String, seconds: Double = 20, line: UInt = #line,
                       _ done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            guard Date() < end else {
                XCTFail("Timed out: \(what)", line: line)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func start(_ host: Phone, _ guest: Phone) async throws {
        host.session.create(name: "Rowan", timeControl: .blitz5)
        try await until("a code") {
            if case .waitingForFriend = host.session.phase { true } else { false }
        }
        guard case .waitingForFriend(let code) = host.session.phase else { return }
        guest.session.join(code: code, name: "Morgan")
        try await until("both seated") {
            host.session.controller != nil && guest.session.controller != nil
        }
        host.session.boardReady()
        guest.session.boardReady()
        try await until("the start") { host.session.phase == .playing && guest.session.phase == .playing }
    }

    private func inStep(_ a: Phone, _ b: Phone) -> Bool {
        a.session.connection == .connected && b.session.connection == .connected
            && a.session.controller?.state == b.session.controller?.state
    }

    func testAMatchOverTheWire() async throws {
        let url = try address()
        let host = Phone(url), guest = Phone(url)
        try await start(host, guest)

        let engine = ChessEngine()
        var dropped = false
        for turn in 0..<40 {
            try await until("turn \(turn) in step") { inStep(host, guest) }
            if host.session.phase == .finished { break }
            let state = try XCTUnwrap(host.session.controller?.state)
            let color = engine.actors(state)[0]
            let actor = host.session.controller?.setup.humanColor == color ? host : guest
            let controller = try XCTUnwrap(actor.session.controller)
            let actions = engine.legalActions(controller.state, for: color).filter {
                if case .draftReroll = $0 { false } else { true }
            }
            let entries = state.log.count
            controller.submit(try XCTUnwrap(actions.randomElement()))
            try await until("turn \(turn) confirmed") {
                (host.session.controller?.state.log.count ?? 0) > entries
            }
            if turn == 10, !dropped {
                dropped = true
                host.link?.lose()
                XCTAssertNotEqual(host.session.connection, .connected)
                try await until("the rejoin") { host.session.connection == .connected }
            }
        }
        if host.session.phase == .playing {
            host.session.resign()
        }
        try await until("the end") {
            host.session.phase == .finished && guest.session.phase == .finished
        }
        XCTAssertEqual(host.session.controller?.state, guest.session.controller?.state)
    }

    /// The rejoin card's Leave on a fresh launch: the referee still hears of it.
    func testLeavingFromAFreshLaunchReachesTheReferee() async throws {
        let url = try address()
        let host = Phone(url), guest = Phone(url)
        try await start(host, guest)
        host.session.enteredBackground()
        let reopened = OnlineSession(settings: GameSettings(), seats: host.seats,
                                     link: { WebSocketLink(url: url) })
        XCTAssertNotNil(reopened.savedMatch)
        _ = reopened.leave()
        XCTAssertNil(reopened.savedMatch)
        try await until("the friend's result") { guest.session.phase == .finished }
    }
}
