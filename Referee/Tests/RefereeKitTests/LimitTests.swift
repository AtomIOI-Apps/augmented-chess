import ChessCore
import Foundation
import MatchLink
import XCTest

@testable import RefereeKit

final class LimitTests: XCTestCase {
    func testHealth() async throws {
        let server = try await TestServer()
        let raw = RawSocket(port: server.server.port)
        raw.write(Array("GET /healthz HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n".utf8))
        let reply = await raw.read(until: "\r\n\r\nok")
        XCTAssertTrue(reply.hasPrefix("HTTP/1.1 200"))
        XCTAssertTrue(reply.hasSuffix("\r\n\r\nok"))
        await server.stop()
    }

    private func assertRefusedAndClosed(
        _ url: String, _ text: String, _ reason: RefusalReason?, line: UInt = #line
    ) async {
        let phone = Phone(url)
        phone.link.send(text: text)
        let closed = await phone.waitClosed()
        XCTAssertTrue(closed, line: line)
        XCTAssertEqual(phone.refusals, reason.map { [$0] } ?? [], line: line)
    }

    func testBadInput() async throws {
        let server = try await TestServer()
        await assertRefusedAndClosed(server.url, "{nonsense", .badRequest)
        await assertRefusedAndClosed(server.url, #"{"type":"dance"}"#, .badRequest)
        await assertRefusedAndClosed(server.url, #"{"type":"leave"}"#, .badRequest)
        await assertRefusedAndClosed(server.url, String(repeating: "x", count: 9_000), nil)

        let seated = Phone(server.url)
        await seated.create()
        seated.link.send(text: "{nonsense")
        let closed = await seated.waitClosed()
        XCTAssertTrue(closed)
        XCTAssertEqual(seated.refusals, [.badRequest])
        await server.stop()
    }

    func testNoFirstMessage() async throws {
        let server = try await TestServer { $0.firstMessageTimeout = .milliseconds(300) }
        let phone = Phone(server.url)
        let closed = await phone.waitClosed(.seconds(3))
        XCTAssertTrue(closed)
        await server.stop()
    }

    func testMessageFlood() async throws {
        let server = try await TestServer { ($0.messagesPerSecond, $0.messageBurst) = (5, 5) }
        let phone = Phone(server.url)
        await phone.create()
        for _ in 0..<20 { phone.link.send(.ready(game: 1)) }
        let closed = await phone.waitClosed()
        XCTAssertTrue(closed)
        XCTAssertEqual(phone.refusals.last, .tryLater)
        await server.stop()
    }

    func testTooManyWrongCodes() async throws {
        let server = try await TestServer { $0.wrongTries = 3 }
        let host = Phone(server.url)
        await host.create()
        for reason in [RefusalReason.unknownCode, .badToken, .unknownCode] {
            let guess = Phone(server.url)
            if reason == .badToken {
                guess.link.send(.resume(versions: .current, roomID: host.roomID, token: "guess"))
                await guess.wait { !$0.refusals.isEmpty }
            } else {
                await guess.join("AAAAAAAA")
            }
            XCTAssertEqual(guess.refusals, [reason])
        }
        let right = Phone(server.url)
        await right.join(host.code)
        XCTAssertEqual(right.refusals, [.tryLater])
        await server.stop()
    }

    func testRoomsPerAddressAndOpenRooms() async throws {
        for change in [{ (l: inout Limits) in l.roomsPerAddress = 2 }, { l in l.maxOpenRooms = 2 }] {
            let server = try await TestServer(change)
            for expected in [[], [], [RefusalReason.tryLater]] {
                let phone = Phone(server.url)
                await phone.create()
                XCTAssertEqual(phone.refusals, expected)
            }
            await server.stop()
        }
    }

    func testSocketCap() async throws {
        let server = try await TestServer { $0.maxSockets = 1 }
        let first = Phone(server.url)
        await first.create()
        let second = Phone(server.url)
        let closed = await second.waitClosed()
        XCTAssertTrue(closed)
        XCTAssertEqual(second.refusals, [.tryLater])
        await server.stop()
    }

    func testTypedUsedAndExpiredCodes() async throws {
        let server = try await TestServer()
        let host = Phone(server.url)
        await host.create()
        XCTAssertEqual(host.code.count, 8)
        XCTAssertTrue(host.code.allSatisfy { Secrets.codeAlphabet.contains($0) })
        let guest = Phone(server.url)
        await guest.join(" \(host.code.prefix(4).lowercased())-\(host.code.suffix(4).lowercased()) ")
        XCTAssertNotNil(guest.replica)
        let third = Phone(server.url)
        await third.join(host.code)
        XCTAssertEqual(third.refusals, [.codeUsed])

        let other = Phone(server.url)
        await other.create()
        server.time.advance(ms: Room.codeLifetimeMs + 1)
        let late = Phone(server.url)
        await late.join(other.code)
        XCTAssertEqual(late.refusals, [.codeExpired])
        await server.stop()
    }

    func testExpiredRoomsAreSwept() async throws {
        let server = try await TestServer { $0.sweep = .milliseconds(100) }
        let host = Phone(server.url)
        await host.create()
        XCTAssertEqual(Store.savedRooms(server.settings.dataFolder).count, 1)
        server.time.advance(ms: Room.codeLifetimeMs + 1)
        let closed = await host.waitClosed()
        XCTAssertTrue(closed)
        XCTAssertEqual(Store.savedRooms(server.settings.dataFolder).count, 0)
        await server.stop()
    }

    func testForwardedAddressIsOnlyBelievedFromATrustedProxy() async throws {
        for (trusted, second) in [([], [RefusalReason.tryLater]), (["127.0.0.1"], [])] as [(Set<String>, [RefusalReason])] {
            let server = try await TestServer(trusted: trusted) { $0.roomsPerAddress = 1 }
            let a = Phone(server.url, headers: ["CF-Connecting-IP": "visitor-a"])
            await a.create()
            XCTAssertEqual(a.refusals, [])
            let b = Phone(server.url, headers: ["CF-Connecting-IP": "visitor-b"])
            await b.create()
            XCTAssertEqual(b.refusals, second)
            await server.stop()
        }
    }

    func testAPhoneThatStopsReadingDoesNotDelayTheOther() async throws {
        let server = try await TestServer { ($0.outgoingQueue, $0.sendBufferBytes) = (8, 4_096) }
        let host = Phone(server.url)
        await host.create()
        let raw = RawSocket(port: server.server.port, receiveBuffer: 4_096)
        await raw.upgrade()
        raw.sendText(.join(versions: .current, code: host.code, name: "Stalled"))
        let seated = await raw.read(until: #""type":"snapshot""#)
        func field(_ name: String) -> String {
            String(seated.components(separatedBy: "\"\(name)\":\"")[1].prefix { $0 != "\"" })
        }
        await host.wait { $0.replica != nil }
        raw.sendText(.ready(game: 1))
        host.link.send(.ready(game: 1))
        await host.wait { $0.replica!.started }

        // From here the guest reads nothing and asks for everything, again and again.
        for _ in 0..<600 {
            raw.sendText(.resume(versions: .current, roomID: field("roomID"), token: field("token")))
        }
        let before = ContinuousClock.now
        let count = host.state.log.count
        _ = host.act()
        await host.wait { $0.state.log.count > count }
        XCTAssertLessThan(ContinuousClock.now - before, .seconds(1))
        await host.wait("for the server to cut the stalled phone") {
            $0.replica!.connected[$0.color.opponent.rawValue] == false
        }
        let closed = await raw.closedByServer(within: 5)
        XCTAssertTrue(closed)
        await server.stop()
    }

    func testUnansweredPingsCloseTheSocket() async throws {
        let server = try await TestServer { $0.pingInterval = .milliseconds(200) }
        let alive = Phone(server.url)
        await alive.create()
        let silent = RawSocket(port: server.server.port)
        await silent.upgrade()
        silent.sendText(.create(versions: .current, name: "Silent", clock: ClockConfig()))
        let start = ContinuousClock.now
        let closed = await silent.closedByServer(within: 3)
        XCTAssertTrue(closed)
        XCTAssertGreaterThan(ContinuousClock.now - start, .milliseconds(380), "not after a single ping")
        while await alive.step(.seconds(1)) {}
        XCTAssertFalse(alive.closed, "a phone that answers stays")
        await server.stop()
    }

    func testADamagedRoomFileIsMovedAside() async throws {
        let folder = temporaryFolder()
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try Data("{\"savedAt\":".utf8).write(to: URL(fileURLWithPath: folder + "/broken.json"))
        let server = try await TestServer(folder: folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder + "/broken.json.damaged"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder + "/broken.json"))
        XCTAssertTrue(server.lines.all.contains { $0.contains("damaged") })
        let phone = Phone(server.url)
        await phone.create()
        XCTAssertEqual(phone.refusals, [])
        await server.stop()
    }

    func testTheLogHoldsNoNameCodeOrToken() async throws {
        let server = try await TestServer {
            ($0.sweep, $0.wrongTries) = (.milliseconds(50), 1)
        }
        let (host, guest) = await startedMatch(server.url)
        await playOne(host, guest)
        await host.resume()
        let guess = Phone(server.url)
        await guess.join("WRONGCDE")
        await guest.join(host.code)
        let junk = Phone(server.url)
        junk.link.send(text: "Zebediah \(host.token)")
        _ = await junk.waitClosed()
        // A save that fails is logged too.
        try FileManager.default.removeItem(atPath: server.settings.dataFolder)
        host.link.send(.resign(game: 1))
        _ = await host.waitClosed()
        try await Task.sleep(for: .milliseconds(100))
        await server.stop()

        let log = server.lines.all.joined(separator: "\n")
        XCTAssertTrue(log.contains("start:"))
        XCTAssertTrue(log.contains("not saved"))
        XCTAssertTrue(log.contains("stop:"))
        for secret in ["Zebediah", "Quillon", "WRONGCDE", host.code, host.token, guest.token, host.roomID] {
            XCTAssertFalse(log.contains(secret), log)
        }
    }
}
