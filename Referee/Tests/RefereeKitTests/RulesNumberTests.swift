import ChessCore
import Foundation
import MatchLink
import XCTest

@testable import RefereeKit

final class RulesNumberTests: XCTestCase {
    /// A room file written by the server before rooms had a rules number.
    func testARestartKeepsAMatchSavedWithoutARulesNumber() async throws {
        let root = (0..<4).reduce(URL(fileURLWithPath: "\(#filePath)")) { url, _ in url.deletingLastPathComponent() }
        let room = try String(
            contentsOf: root.appendingPathComponent(
                "MatchLink/Tests/MatchLinkTests/Recorded/room-without-rules-number.json"), encoding: .utf8)
        let folder = temporaryFolder()
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        // 1_000_000 is the fake clock the file was written under.
        try Data("{\"savedAt\":1000000,\"tag\":\"abc\",\"room\":\(room)}".utf8)
            .write(to: URL(fileURLWithPath: folder + "/room.json"))
        let test = try await TestServer(folder: folder)

        let host = Phone(test.url)
        let guest = Phone(test.url)
        (host.roomID, host.token) = ("room", "host-token")
        (guest.roomID, guest.token) = ("room", "guest-token")
        // A room saved without either number is protocol 1 and rules 1, so these phones are too.
        host.resumeVersions = Versions(protocolNumber: 1, rulesNumber: 1)
        guest.resumeVersions = host.resumeVersions
        await host.resume()
        await guest.resume()
        XCTAssertEqual(host.refusals, [])
        XCTAssertEqual(guest.refusals, [])
        await playOne(host, guest)
        await playOne(host, guest)
        XCTAssertEqual(host.state.log, guest.state.log)

        // An unknown number is told to update before the code is looked up.
        let stranger = Phone(test.url)
        stranger.link.send(.join(versions: Versions(protocolNumber: 1, rulesNumber: 99), code: "NOPE", name: "Quillon"))
        await stranger.wait("for a refusal") { !$0.refusals.isEmpty }
        XCTAssertEqual(stranger.refusals, [.wrongVersion])
        await test.stop()
    }
}
