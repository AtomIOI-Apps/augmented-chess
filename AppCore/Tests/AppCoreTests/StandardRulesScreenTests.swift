import ChessCore
import Foundation
import XCTest

@testable import AppCore

/// Results under rules 3 and the saved history.
@MainActor
final class StandardResultTests: XCTestCase {
    func testTheAppStartsMatchesWithTheCurrentRules() {
        let c = MatchController(setup: makeSetup(), settings: GameSettings())
        XCTAssertEqual(rulesVersion, 3)
        XCTAssertEqual(c.state.rules, RuleConfig.forRules(3))
        XCTAssertEqual(duel(rules: 2).state.rules, RuleConfig.forRules(2), "a given config keeps its rules")
    }

    func testAMateOnTheTurnOfADraftShowsTheResult() {
        func game(_ answer: (String, String)) -> MatchController {
            let setup = makeSetup(mode: .duel)
            var config = makeConfig(
                setup, fen: "rnbqkbnr/pppp1ppp/8/4p3/8/5P2/PPPPP1PP/RNBQKBNR w KQkq - 0 2", rules: 3)
            config.draft = setup.draftStyle.draftConfig
            config.draft.stagesAfterFullTurns = [1]
            let c = MatchController(setup: setup, settings: settings(), config: config)
            tapMove(c, "g2", "g4")
            tapMove(c, answer.0, answer.1)
            return c
        }
        XCTAssertNotNil(game(("h7", "h6")).activeDraftView, "the draft is due")
        let mated = game(("d8", "h4"))
        XCTAssertNil(mated.activeDraftView)
        XCTAssertNil(mated.state.draft)
        XCTAssertEqual(mated.endReason, .checkmate)
        XCTAssertEqual(mated.winnerColor, .black)
        XCTAssertTrue(mated.isFinished)
    }

    /// White's flag falls against a bare King: the swap it sent was never played.
    func testADrawOnTimeDoesNotShowTheUnplayedAction() throws {
        let c = duel(fen: "7k/8/8/8/8/8/8/RN2K3 w - - 0 1", time: .bullet1, rules: 3)
        c.state[player: .white].augments = [OwnedAugment(id: VanguardSwap.id, stage: 0)]
        let swap = try XCTUnwrap(c.engine.legalActions(c.state, for: .white).first {
            if case .ability = $0 { true } else { false }
        })
        c.tick(elapsedMs: 59_999)
        c.state[player: .white].clockMs = 1
        c.commitHuman(swap)
        XCTAssertEqual(c.state.outcome, MatchOutcome(winner: nil, reason: .timeoutInsufficientMaterial))
        XCTAssertEqual(c.endReason, .timeoutDraw)
        XCTAssertEqual(c.moveSequence, 0)
        XCTAssertNil(c.lastActionMover)
        XCTAssertFalse(c.projection.squares.contains {
            $0.overlays.contains(.lastMoveFrom) || $0.overlays.contains(.lastMoveTo)
        })
    }

    func testTextsOfTheReasons() {
        XCTAssertEqual(
            [EndReason.checkmate, .repetition, .fiftyMoves, .insufficientMaterial, .timeoutDraw].map(\.chip),
            ["CHECKMATE", "DRAW BY REPETITION", "50-MOVE RULE", "NOT ENOUGH PIECES", "OUT OF TIME, DRAW"])
    }
}

/// `MatchRecord` and `EndReason` as builds up to 1277 have them.
private enum OldEndReason: String, Codable {
    case kingCaptured, sixfoldCheck, timeout, resignation, drawAgreed, stalemate, moveLimit
}

private struct OldMatchRecord: Codable {
    var id: UUID
    var date: Date
    var mode: GameMode
    var opponentName: String
    var opponentBotID: String?
    var playedWhite: Bool
    var result: MatchResult
    var ratingBefore: Int?
    var ratingAfter: Int?
    var turns: Int
    var durationSeconds: Int
    var endReason: OldEndReason
    var timeControl: TimeControl
    var playerAugments: [String]
    var opponentAugments: [String]
    var stageTiers: [AugmentTier]
    var online: Bool?
}

private struct OldSnapshot: Codable {
    var version = 1
    var profile: PlayerProfile
    var matches: [OldMatchRecord]
}

@MainActor
final class RecordedReasonTests: XCTestCase {
    private func record(_ reason: EndReason) -> MatchRecord {
        MatchRecord(
            date: Date(timeIntervalSinceReferenceDate: 12.5), mode: .ranked, opponentName: "Isla", opponentBotID: "isla",
            playedWhite: false, result: .draw, ratingBefore: 1200, ratingAfter: 1207, turns: 31, durationSeconds: 300,
            endReason: reason, timeControl: .blitz5, playerAugments: ["doubleTime"], opponentAugments: ["twinStep"],
            stageTiers: [.silver, .gold, .prismatic], online: true)
    }

    private func file() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("reasons-\(UUID().uuidString).json")
    }

    func testEveryReasonSurvivesAndOlderAppsCanReadIt() throws {
        let stand: [EndReason: OldEndReason] = [
            .checkmate: .kingCaptured, .repetition: .drawAgreed, .fiftyMoves: .drawAgreed,
            .insufficientMaterial: .drawAgreed, .timeoutDraw: .drawAgreed, .abandoned: .resignation,
        ]
        for reason in EndReason.allCases {
            let original = record(reason)
            let data = try JSONEncoder().encode(original)
            XCTAssertEqual(try JSONDecoder().decode(MatchRecord.self, from: data), original)
            let old = try JSONDecoder().decode(OldMatchRecord.self, from: data)
            XCTAssertEqual(old.endReason, stand[reason] ?? OldEndReason(rawValue: reason.rawValue))
            XCTAssertEqual(old.id, original.id)
            XCTAssertEqual(old.online, true)
            let hasExact = String(decoding: data, as: UTF8.self).contains("exactEndReason")
            XCTAssertEqual(hasExact, stand[reason] != nil, reason.rawValue)
        }
    }

    func testAFileOfAnOlderAppLoads() throws {
        let url = file()
        defer { try? FileManager.default.removeItem(at: url) }
        let reasons: [OldEndReason] = [.kingCaptured, .sixfoldCheck, .timeout, .resignation, .drawAgreed, .stalemate, .moveLimit]
        let matches = try reasons.map { reason in
            var old = try JSONDecoder().decode(OldMatchRecord.self, from: JSONEncoder().encode(record(.timeout)))
            old.id = UUID()
            old.endReason = reason
            old.online = nil
            return old
        }
        var profile = PlayerProfile()
        profile.name = "Rowan"
        try AppStore.encoder.encode(OldSnapshot(profile: profile, matches: matches)).write(to: url)
        let store = AppStore(fileURL: url)
        XCTAssertEqual(store.profile.name, "Rowan")
        XCTAssertEqual(store.matches.map(\.id), matches.map(\.id))
        XCTAssertEqual(store.matches.map(\.endReason.rawValue), reasons.map(\.rawValue))
        XCTAssertNil(store.matches[0].online)
    }

    func testAnUnknownReasonKeepsTheRestOfTheHistory() throws {
        let url = file()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = AppStore(fileURL: url)
        for reason in [EndReason.resignation, .checkmate, .sixfoldCheck] { store.record(record(reason)) }
        var text = try String(contentsOf: url, encoding: .utf8)
        text = text.replacingOccurrences(of: "\"sixfoldCheck\"", with: "\"fromTheFuture\"")
        text = text.replacingOccurrences(of: "\"checkmate\"", with: "\"alsoNew\"")
        try text.write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(AppStore(fileURL: url).matches.map(\.endReason), [.moveLimit, .kingCaptured, .resignation])
    }
}
