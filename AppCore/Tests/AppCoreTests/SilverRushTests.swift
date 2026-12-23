import Foundation
import XCTest
import ChessCore
@testable import AppCore

/// The Silver Rush draft style, its one-time preselection, and Ranked behind its switch.
final class SilverRushTests: XCTestCase {
    /// SplitMix64: the random picks are the same on every run.
    private struct Picks: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// Plays three whole drafts per seed on the shipping catalog. Knights step out and back between
    /// drafts, so every draft opens at its real milestone.
    func testEveryRoundOffersThreeNewSilverCardsOver300Seeds() throws {
        let engine = ChessEngine()
        var rerolls = 0, drafts = 0
        for seed in 0..<300 {
            var rng = Picks(state: UInt64(seed))
            var s = try engine.newMatch(MatchConfig(seed: MatchSeed(UInt64(seed)), draft: DraftStyle.silverRush.draftConfig))
            XCTAssertEqual(s.tierPattern, [.silver, .silver, .silver])
            var ply = 0
            for stage in 0..<3 {
                while s.draft == nil {
                    let color: PlayerColor = ply % 2 == 0 ? .white : .black
                    let hops = color == .white ? ["b1c3", "c3b1"] : ["g8f6", "f6g8"]
                    let hop = hops[(ply / 2) % 2]
                    let move = try XCTUnwrap(engine.legalActions(s, for: color).first {
                        guard case .move(let m) = $0 else { return false }
                        return "\(m.from)\(m.to)" == hop
                    }, "seed \(seed) ply \(ply)")
                    try engine.apply(move, by: color, to: &s)
                    ply += 1
                    XCTAssertFalse(s.isOver, "seed \(seed)")
                    if s.isOver || ply > 40 { return XCTFail("seed \(seed): draft \(stage) never opened") }
                }
                XCTAssertEqual(s.draft?.stage, stage)
                drafts += 1
                for color in PlayerColor.allCases {
                    try assertOffers(s, color, engine: engine, stage: stage, seed: seed)
                    let slots = engine.legalActions(s, for: color).filter {
                        if case .draftReroll = $0 { return true }
                        return false
                    }
                    XCTAssertEqual(slots.count, 3, "seed \(seed) stage \(stage): every slot can reroll")
                }
                while let draft = s.draft {
                    let open = PlayerColor.allCases.filter { !draft[$0].locked }
                    let color = try XCTUnwrap(open.randomElement(using: &rng))
                    try assertOffers(s, color, engine: engine, stage: stage, seed: seed)
                    let action = try XCTUnwrap(engine.legalActions(s, for: color).randomElement(using: &rng))
                    if case .draftReroll = action { rerolls += 1 }
                    try engine.apply(action, by: color, to: &s)
                }
                for color in PlayerColor.allCases {
                    let owned = s[player: color].augments.map(\.id)
                    XCTAssertEqual(owned.count, stage + 1, "seed \(seed)")
                    XCTAssertEqual(Set(owned).count, stage + 1, "seed \(seed)")
                }
            }
        }
        XCTAssertEqual(drafts, 900)
        XCTAssertGreaterThan(rerolls, 900)
    }

    private func assertOffers(_ s: MatchState, _ color: PlayerColor, engine: ChessEngine, stage: Int, seed: Int) throws {
        let offers = try XCTUnwrap(s.draft)[color].offers.map(\.current)
        let context = "seed \(seed) stage \(stage) \(color): \(offers)"
        XCTAssertEqual(offers.count, 3, context)
        XCTAssertEqual(Set(offers).count, 3, context)
        for id in offers {
            XCTAssertEqual(engine.catalog.definition(id)?.tier, .silver, context)
            XCTAssertFalse(s[player: color].owns(id), context)
            if stage == 2 { XCTAssertNotEqual(id, BountyHunter.id, context) }
        }
    }

    func testSilverPoolHasNineCardsWithLibraryText() {
        let silver = AugmentCatalog.standard.definitions.filter { $0.enabled && $0.tier == .silver }
        XCTAssertGreaterThanOrEqual(silver.count, 9)
        for card in silver {
            let info = AugmentLibrary.info(card.id.rawValue)
            XCTAssertEqual(info?.cardText.isEmpty, false, card.id.rawValue)
            XCTAssertEqual(info?.rules.isEmpty, false, card.id.rawValue)
        }
        XCTAssertTrue(DraftStyle.silverRush.isAvailable)
        XCTAssertEqual(DraftStyle.silverRush.title, "Silver Rush")
        XCTAssertEqual(DraftStyle.allCases.first, .silverRush)
    }

    // MARK: - Settings

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    /// Settings as saved before the version field existed.
    private let oldPrefs = """
    {"lastMode":"ranked","casual":{"botID":"marcus","draftStyle":"classic","side":"white"},
     "duel":{"whiteName":"A"}}
    """

    func testFreshInstallIsSilverRush() throws {
        XCTAssertEqual(QuickStartPrefs().casual.draftStyle, .silverRush)
        XCTAssertEqual(PlayerProfile(name: "A").prefs.casual.draftStyle, .silverRush)
        XCTAssertEqual(try decode(QuickStartPrefs.self, "{}").casual.draftStyle, .silverRush)
    }

    func testOldSavedClassicBecomesSilverRushOnce() throws {
        let prefs = try decode(QuickStartPrefs.self, oldPrefs)
        XCTAssertEqual(prefs.casual.draftStyle, .silverRush)
        XCTAssertEqual(prefs.casual.botID, "marcus")
        XCTAssertEqual(prefs.casual.side, .white)
        XCTAssertEqual(prefs.casual.version, 1)
        let written = try JSONEncoder().encode(prefs.casual)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: written) as? [String: Any])
        XCTAssertEqual(object["version"] as? Int, 1)
        let current = try decode(CasualPrefs.self, #"{"draftStyle":"classic","version":1}"#)
        XCTAssertEqual(current.draftStyle, .classic)
    }

    @MainActor
    func testLaterChoiceOfClassicSurvivesSaveAndLoad() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("silver-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let first = AppStore(fileURL: url)
        first.updatePrefs { $0 = (try? self.decode(QuickStartPrefs.self, self.oldPrefs)) ?? $0 }
        XCTAssertEqual(first.profile.prefs.casual.draftStyle, .silverRush)
        first.updatePrefs { $0.casual.draftStyle = .classic }
        XCTAssertEqual(AppStore(fileURL: url).profile.prefs.casual.draftStyle, .classic)
    }

    // MARK: - Ranked switch

    func testRankedIsOffAndSavedRankedModeOpensCasual() throws {
        XCTAssertFalse(GameMode.rankedEnabled)
        XCTAssertEqual(GameMode.playable, [.casual, .duel])
        XCTAssertEqual(try decode(QuickStartPrefs.self, oldPrefs).hubMode, .casual)
        XCTAssertEqual(try decode(QuickStartPrefs.self, #"{"lastMode":"duel"}"#).hubMode, .duel)
    }

    func testOldRankedMatchRecordStillDecodes() throws {
        let record = try decode(MatchRecord.self, """
        {"id":"00000000-0000-0000-0000-000000000001","date":0,"mode":"ranked","opponentName":"Elena",
         "opponentBotID":"elena","playedWhite":true,"result":"win","ratingBefore":1200,"ratingAfter":1218,
         "turns":18,"durationSeconds":402,"endReason":"kingCaptured","timeControl":{"minutes":5,"increment":0},
         "playerAugments":["forwardMarch"],"opponentAugments":[],"stageTiers":[0,1,2]}
        """)
        XCTAssertEqual(record.mode, .ranked)
        XCTAssertEqual(record.ratingDelta, 18)
        XCTAssertNil(record.rowRatingDelta)
        let now = Date(timeIntervalSinceReferenceDate: 720)
        XCTAssertEqual(record.meta(now: now), "Ranked · 12m ago")
        XCTAssertEqual(record.rowMeta(now: now), "12m ago")
    }
}
