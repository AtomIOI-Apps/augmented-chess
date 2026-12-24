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

/// The real `referee` program on a free port.
private final class Program: Sendable {
    let port: Int
    private let process: Mutex<Process>

    init(folder: String) async throws {
        let products = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let process = Process()
        process.executableURL = products.appendingPathComponent("referee")
        process.environment = ["REFEREE_DATA": folder, "REFEREE_PORT": "0"]
        let pipe = Pipe()
        process.standardError = pipe
        try process.run()
        var text = ""
        while !text.contains("\n") || !text.contains("start: port ") {
            let data = pipe.fileHandleForReading.availableData
            guard !data.isEmpty else { throw RefereeServer.CouldNotListen() }
            text += String(decoding: data, as: UTF8.self)
        }
        let after = text.components(separatedBy: "start: port ")[1]
        port = Int(after.prefix { $0.isNumber })!
        self.process = Mutex(process)
    }

    var url: String { "ws://127.0.0.1:\(port)/v1/match" }

    /// Returns the exit status.
    @discardableResult
    func end(_ signal: Int32) -> Int32 {
        process.withLock {
            kill($0.processIdentifier, signal)
            $0.waitUntilExit()
            return $0.terminationStatus
        }
    }
}

final class RestartTests: XCTestCase {
    private func permissions(_ path: String) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int)
    }

    private func stopAndStart(with signal: Int32) async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        var program = try await Program(folder: folder)
        let (host, guest) = await startedMatch(program.url, initialMs: 3_000)
        await finishDraft(host, guest)
        await playOne(host, guest)
        let log = host.state.log

        XCTAssertEqual(try permissions(folder), 0o700)
        XCTAssertEqual(try permissions(folder + "/" + host.roomID + ".json"), 0o600)
        let status = program.end(signal)
        if signal == SIGTERM { XCTAssertEqual(status, 0) }

        // Longer than either clock.
        try await Task.sleep(for: .milliseconds(3_500))
        program = try await Program(folder: folder)
        await host.resume(url: program.url)
        await guest.resume(url: program.url)
        XCTAssertEqual(host.state.log, log)
        XCTAssertFalse(host.state.isOver, "the time the server was down is not charged")
        await playOne(host, guest)
        await playOne(host, guest)
        XCTAssertFalse(host.state.isOver)
        host.link.send(.resign(game: 1))
        await guest.wait { $0.replica!.isOver }
        program.end(SIGTERM)
    }

    func testStopAndStartMidMatch() async throws {
        try await stopAndStart(with: SIGTERM)
    }

    func testHardKillMidMatch() async throws {
        try await stopAndStart(with: SIGKILL)
    }
}
