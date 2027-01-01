// Matches recorded under a rules number. A server that still serves the number must replay them
// state for state.
//
// Record only when a NEW rules number is introduced, before changing anything else:
//   RECORD_RULES=1 swift test --package-path MatchLink --filter RecordingGenerator
// An existing recording is never overwritten.

import ChessCore
import ChessCoreTestSupport
import Foundation
import XCTest

@testable import MatchLink

struct RecordedMatch: Codable {
    var seed: UInt64
    var config: MatchConfig
    var log: [LogEntry]
    /// `fingerprints[i]` is the state after `log[i]`.
    var fingerprints: [UInt64]
}

let recordedFolder = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().appendingPathComponent("Recorded")

private func owned(_ state: MatchState) -> Set<AugmentID> {
    Set(PlayerColor.allCases.flatMap { state[player: $0].augments.map(\.id) })
}

final class RecordingTests: XCTestCase {
    func testEveryRecordingReplaysStateForState() throws {
        for number in 1...2 { try replayRecording(number) }
    }

    private func replayRecording(_ number: Int) throws {
        let data = try Data(contentsOf: recordedFolder.appendingPathComponent("rules\(number).json"))
        let matches = try JSONDecoder().decode([RecordedMatch].self, from: data)
        XCTAssertGreaterThanOrEqual(matches.count, 24)
        let engine = ChessEngine(catalog: try XCTUnwrap(AugmentCatalog.forRules(number)))
        var owners: [AugmentID: Int] = [:]
        for match in matches {
            var state = try engine.newMatch(match.config)
            XCTAssertEqual(match.log.count, match.fingerprints.count)
            for (index, (entry, fingerprint)) in zip(match.log, match.fingerprints).enumerated() {
                switch entry {
                case .action(let color, let action, let ms):
                    try engine.apply(action, by: color, elapsedMs: ms, to: &state)
                case .timeout(let color):
                    XCTAssertTrue(engine.timeout(color, state: &state))
                }
                guard state.fingerprint == fingerprint else {
                    return XCTFail("rules \(number) seed \(match.seed) differs after entry \(index)")
                }
            }
            for card in owned(state) { owners[card, default: 0] += 1 }
        }
        for card in engine.catalog.ids {
            XCTAssertGreaterThanOrEqual(owners[card, default: 0], 2, "rules \(number) \(card.rawValue)")
        }
    }
}

final class RecordingGenerator: XCTestCase {
    func testRecord() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RECORD_RULES"] == "1", "set RECORD_RULES=1 to record")
        let file = recordedFolder.appendingPathComponent("rules\(rulesVersion).json")
        try XCTSkipIf(FileManager.default.fileExists(atPath: file.path), "already recorded")
        let engine = ChessEngine()
        var matches: [RecordedMatch] = []
        var owners: [AugmentID: Int] = [:]
        var seed: UInt64 = 0
        // 24 seeds, then more only while some card is owned in fewer than two matches.
        while seed < 24 || engine.catalog.ids.contains(where: { owners[$0, default: 0] < 2 }) {
            seed += 1
            XCTAssertLessThan(seed, 500)
            let report = RandomGame.play(engine: engine, seed: seed, maxPlies: 80)
            XCTAssertEqual(report.violations, [])
            let cards = owned(report.state)
            if seed > 24, !cards.contains(where: { owners[$0, default: 0] < 2 }) { continue }
            for card in cards { owners[card, default: 0] += 1 }
            var state = try engine.newMatch(report.state.config)
            var fingerprints: [UInt64] = []
            for entry in report.state.log {
                switch entry {
                case .action(let color, let action, let ms): try engine.apply(action, by: color, elapsedMs: ms, to: &state)
                case .timeout(let color): XCTAssertTrue(engine.timeout(color, state: &state))
                }
                fingerprints.append(state.fingerprint)
            }
            XCTAssertEqual(state.fingerprint, report.state.fingerprint)
            matches.append(RecordedMatch(seed: seed, config: report.state.config, log: report.state.log, fingerprints: fingerprints))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // One match per line.
        let lines = try matches.map { String(decoding: try encoder.encode($0), as: UTF8.self) }
        try FileManager.default.createDirectory(at: recordedFolder, withIntermediateDirectories: true)
        try Data("[\n\(lines.joined(separator: ",\n"))\n]\n".utf8).write(to: file)
        print("recorded \(matches.count) matches, seeds \(matches.map(\.seed))")
        for card in engine.catalog.ids { print("owned \(card.rawValue) \(owners[card, default: 0])") }
    }

    /// A room as the server saved it before rooms carried a rules number.
    func testRecordRoom() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RECORD_ROOM"] == "1", "set RECORD_ROOM=1 to record")
        let file = recordedFolder.appendingPathComponent("room-without-rules-number.json")
        try XCTSkipIf(FileManager.default.fileExists(atPath: file.path), "already recorded")
        var table = Table()
        table.pickBoth()
        for _ in 0..<6 { table.move() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try FileManager.default.createDirectory(at: recordedFolder, withIntermediateDirectories: true)
        try encoder.encode(table.room).write(to: file)
    }
}
