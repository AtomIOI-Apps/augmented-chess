import ChessCore
import Foundation
import MatchLink
import Synchronization
import XCTest

@testable import RefereeKit

#if canImport(Glibc)
    import Glibc
#else
    import Darwin
#endif

final class Lines: Sendable {
    private let lines = Mutex<[String]>([])
    var all: [String] { lines.withLock { $0 } }
    var log: Log { Log { line in self.lines.withLock { $0.append(line) } } }
}

func temporaryFolder() -> String {
    FileManager.default.temporaryDirectory.appendingPathComponent("referee-test-\(UUID().uuidString)").path
}

/// A server in this process on a free port, with limits loose enough for fast play.
struct TestServer {
    let server: RefereeServer
    let settings: Settings
    let time = RefereeTime()
    let lines = Lines()
    var url: String { "ws://127.0.0.1:\(server.port)/v1/match" }

    static func settings(folder: String = temporaryFolder(), _ change: (inout Limits) -> Void = { _ in }) -> Settings {
        var settings = Settings(dataFolder: folder)
        settings.port = 0
        settings.limits.messagesPerSecond = 100_000
        settings.limits.messageBurst = 100_000
        change(&settings.limits)
        return settings
    }

    init(folder: String = temporaryFolder(), trusted: Set<String> = [], _ change: (inout Limits) -> Void = { _ in })
        async throws
    {
        var settings = Self.settings(folder: folder, change)
        settings.trustedProxies = trusted
        self.settings = settings
        server = try await RefereeServer.start(settings, time: time, log: lines.log)
    }

    func stop() async {
        await server.stop()
        try? FileManager.default.removeItem(atPath: settings.dataFolder)
    }
}

let engine = ChessEngine()

/// A hand-driven phone. Used from one task at a time.
final class Phone: @unchecked Sendable {
    var link: ClientLink
    var url: String
    var replica: Replica?
    var roomID = ""
    var token = ""
    var code = ""
    var refusals: [RefusalReason] = []
    var closed = false
    var received: [ServerMessage] = []
    let headers: [String: String]

    init(_ url: String, headers: [String: String] = [:]) {
        self.url = url
        self.headers = headers
        link = ClientLink(url: url, headers: headers)
    }

    var state: MatchState { replica!.state }
    var color: PlayerColor { replica!.color }

    /// Takes one message; false when nothing came.
    @discardableResult
    func step(_ timeout: Duration = .seconds(5)) async -> Bool {
        switch await link.next(timeout: timeout) {
        case .timeout: return false
        case .closed:
            closed = true
            return false
        case .message(let message):
            received.append(message)
            switch message {
            case .seated(let roomID, let token, let code, _):
                (self.roomID, self.token, self.code) = (roomID, token, code)
            case .refused(let reason): refusals.append(reason)
            case .snapshot(let snapshot):
                if replica == nil { replica = try! Replica(snapshot: snapshot) } else { replica!.receive(message) }
            default: replica?.receive(message)
            }
            XCTAssertNotEqual(replica?.needsResume, true)
            return true
        }
    }

    func wait(
        _ what: String = "", file: StaticString = #filePath, line: UInt = #line, until done: (Phone) -> Bool
    ) async {
        while !done(self) {
            guard await step() else {
                return XCTFail("gave up waiting \(what), closed \(closed)", file: file, line: line)
            }
        }
    }

    func waitClosed(_ timeout: Duration = .seconds(5)) async -> Bool {
        while await step(timeout) {}
        return closed
    }

    /// What this phone announces when it resumes.
    var resumeVersions = Versions.current

    func create(initialMs: Int = 300_000) async {
        link.send(.create(versions: .current, name: "Zebediah", clock: ClockConfig(initialMs: initialMs, incrementMs: 0)))
        await wait("for a seat") { !$0.token.isEmpty || !$0.refusals.isEmpty }
    }

    func join(_ code: String) async {
        link.send(.join(versions: .current, code: code, name: "Quillon"))
        await wait("to join") { $0.replica != nil || !$0.refusals.isEmpty }
    }

    func cut() {
        link.cut()
    }

    func resume(url newURL: String? = nil) async {
        link.cut()
        url = newURL ?? url
        link = ClientLink(url: url, headers: headers)
        closed = false
        received = []
        link.send(.resume(versions: resumeVersions, roomID: roomID, token: token))
        await wait("to resume") { phone in
            phone.received.contains { if case .snapshot = $0 { true } else { false } } || !phone.refusals.isEmpty
        }
    }

    func act() -> ClientMessage {
        let message = replica!.act(engine.legalActions(state, for: color).first!)
        link.send(message)
        return message
    }
}

/// Creator and joiner, both ready, the match started.
func startedMatch(_ url: String, initialMs: Int = 300_000) async -> (host: Phone, guest: Phone) {
    let host = Phone(url)
    let guest = Phone(url)
    await host.create(initialMs: initialMs)
    await guest.join(host.code)
    await host.wait("for the guest") { $0.replica != nil }
    host.link.send(.ready(game: 1))
    guest.link.send(.ready(game: 1))
    await host.wait("to start") { $0.replica!.started }
    await guest.wait("to start") { $0.replica!.started }
    return (host, guest)
}

/// One action by whoever may act, seen by both.
func playOne(_ a: Phone, _ b: Phone) async {
    let actor = engine.actors(a.state).contains(a.color) ? a : b
    let count = a.state.log.count
    _ = actor.act()
    await a.wait("for the entry") { $0.state.log.count > count }
    await b.wait("for the entry") { $0.state.log.count > count }
}

func finishDraft(_ a: Phone, _ b: Phone) async {
    while a.state.draft != nil { await playOne(a, b) }
}

/// A bare TCP socket, for a phone that misbehaves.
final class RawSocket: @unchecked Sendable {
    private let fd: Int32

    init(port: Int, receiveBuffer: Int32? = nil) {
        #if canImport(Glibc)
            fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
            fd = socket(AF_INET, SOCK_STREAM, 0)
        #endif
        if var size = receiveBuffer {
            setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout<Int32>.size))
        }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        precondition(result == 0)
    }

    deinit { close(fd) }

    func write(_ bytes: [UInt8]) {
        var offset = 0
        while offset < bytes.count {
            let sent = bytes.withUnsafeBytes {
                send(fd, $0.baseAddress! + offset, $0.count - offset, Int32(MSG_NOSIGNAL))
            }
            guard sent > 0 else { return }
            offset += sent
        }
    }

    /// What has arrived; nil once the server has closed.
    func readAvailable() -> [UInt8]? {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        let count = recv(fd, &buffer, buffer.count, Int32(MSG_DONTWAIT))
        if count > 0 { return Array(buffer[0..<count]) }
        if count < 0, errno == EAGAIN || errno == EWOULDBLOCK { return [] }
        return nil
    }

    /// Reads until `text` has appeared.
    func read(until text: String) async -> String {
        var all: [UInt8] = []
        for _ in 0..<500 {
            guard let more = readAvailable() else { break }
            all += more
            let seen = String(decoding: all, as: UTF8.self)
            if seen.contains(text) { return seen }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("never saw \(text)")
        return String(decoding: all, as: UTF8.self)
    }

    func closedByServer(within seconds: Double) async -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end {
            guard let more = readAvailable() else { return true }
            if more.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        }
        return false
    }

    func upgrade() async {
        write(
            Array(
                ("GET /v1/match HTTP/1.1\r\nHost: 127.0.0.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                    + "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n").utf8))
        _ = await read(until: "\r\n\r\n")
    }

    /// A text frame; a mask of zeros leaves the bytes as they are.
    func sendText(_ message: ClientMessage) {
        let payload = Array(try! JSONEncoder().encode(message))
        var frame: [UInt8] = [0x81]
        if payload.count < 126 {
            frame.append(0x80 | UInt8(payload.count))
        } else {
            frame += [0x80 | 126, UInt8(payload.count >> 8), UInt8(payload.count & 255)]
        }
        write(frame + [0, 0, 0, 0] + payload)
    }
}
