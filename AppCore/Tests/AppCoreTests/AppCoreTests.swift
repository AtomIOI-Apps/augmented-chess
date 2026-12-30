import Foundation
import XCTest
import ChessCore
@testable import AppCore

final class FormatTests: XCTestCase {
    func testGrouped() {
        XCTAssertEqual(Format.grouped(1438), "1,438")
        XCTAssertEqual(Format.grouped(999), "999")
        XCTAssertEqual(Format.grouped(1_000_000), "1,000,000")
        XCTAssertEqual(Format.grouped(-1200), "\u{2212}1,200")
    }

    func testDeltas() {
        XCTAssertEqual(Format.signed(18), "+18")
        XCTAssertEqual(Format.signed(-12), "\u{2212}12")
        XCTAssertEqual(Format.signed(0), "±0")
        XCTAssertEqual(Format.deltaChip(18), "\u{2191} +18")
        XCTAssertEqual(Format.deltaChip(-12), "\u{2212}12")
    }

    func testClockAndDurations() {
        XCTAssertEqual(Format.clock(milliseconds: 291_000), "4:51")
        XCTAssertEqual(Format.clock(milliseconds: 8_400), "0:08")
        XCTAssertEqual(Format.clock(milliseconds: 3_723_000), "1:02:03")
        XCTAssertEqual(Format.clock(milliseconds: -5), "0:00")
        XCTAssertEqual(Format.duration(seconds: 402), "6m 42s")
        XCTAssertEqual(Format.duration(seconds: 45), "45s")
        XCTAssertEqual(Format.duration(seconds: 3720), "1h 2m")
    }

    func testRelative() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(Format.relative(now.addingTimeInterval(-30), now: now), "now")
        XCTAssertEqual(Format.relative(now.addingTimeInterval(-12 * 60), now: now), "12m ago")
        XCTAssertEqual(Format.relative(now.addingTimeInterval(-3600), now: now), "1h ago")
        XCTAssertEqual(Format.relative(now.addingTimeInterval(-21 * 3600), now: now), "21h ago")
        XCTAssertEqual(Format.relative(now.addingTimeInterval(-26 * 3600), now: now), "1d ago")
        XCTAssertEqual(Format.relative(now.addingTimeInterval(-15 * 86_400), now: now), "2w ago")
        XCTAssertEqual(Format.percent(0.576), "58%")
        XCTAssertEqual(Format.turns(1), "1 Turn")
        XCTAssertEqual(Format.turns(18), "18 Turns")
    }
}

final class RankTests: XCTestCase {
    func testMockupRank() {
        let r = Rank(rating: 1438)
        XCTAssertEqual(r.title, "Gold II")
        XCTAssertEqual(r.nextFloor, 1500)
        XCTAssertEqual(r.next?.title, "Gold III")
        XCTAssertEqual(r.pointsToNext, 62)
        XCTAssertEqual(r.progress, 0.38, accuracy: 1e-9)
    }

    func testBoundaries() {
        XCTAssertEqual(Rank(rating: 0).title, "Bronze I")
        XCTAssertEqual(Rank(rating: 999).title, "Bronze III")
        XCTAssertEqual(Rank(rating: 1000).title, "Silver I")
        XCTAssertEqual(Rank(rating: 1200).title, "Silver III")
        XCTAssertEqual(Rank(rating: 1300).title, "Gold I")
        XCTAssertEqual(Rank(rating: 1599).title, "Gold III")
        XCTAssertEqual(Rank(rating: 1600).title, "Platinum I")
        XCTAssertEqual(Rank(rating: 2199).title, "Diamond III")
        XCTAssertEqual(Rank(rating: 2200).title, "Crown")
        XCTAssertNil(Rank(rating: 2500).nextFloor)
        XCTAssertEqual(Rank(rating: 2500).progress, 1)
        XCTAssertEqual(Rank(rating: 1599).next?.title, "Platinum I")
        XCTAssertEqual(Rank(rating: 0).progress, 0)
    }
}

final class EloTests: XCTestCase {
    func testSymmetry() {
        XCTAssertEqual(Elo.expected(1500, against: 1500), 0.5, accuracy: 1e-9)
        XCTAssertEqual(Elo.delta(player: 1500, opponent: 1500, score: 1, gamesPlayed: 30), 12)
        XCTAssertEqual(Elo.delta(player: 1500, opponent: 1500, score: 0, gamesPlayed: 30), -12)
        XCTAssertEqual(Elo.delta(player: 1500, opponent: 1500, score: 0.5, gamesPlayed: 30), 0)
        XCTAssertEqual(Elo.delta(player: 1200, opponent: 1200, score: 1, gamesPlayed: 0), 20)
    }

    func testUpsetsPayMore() {
        let upset = Elo.delta(player: 1400, opponent: 1600, score: 1, gamesPlayed: 30)
        let expected = Elo.delta(player: 1600, opponent: 1400, score: 1, gamesPlayed: 30)
        XCTAssertGreaterThan(upset, expected)
    }
}

final class BotTests: XCTestCase {
    func testRosterIsSortedAndUnique() {
        let ratings = BotRoster.all.map(\.rating)
        XCTAssertEqual(ratings, ratings.sorted())
        XCTAssertEqual(Set(BotRoster.all.map(\.id)).count, BotRoster.all.count)
        XCTAssertEqual(BotRoster.lowest, BotRoster.all.first)
        let levels = BotRoster.all.map(\.level)
        XCTAssertEqual(levels, Set(levels).sorted(), "levels rise with rating")
        XCTAssertEqual(Set(BotRoster.all.map(\.initial)).count, BotRoster.all.count - 1, "monograms: only Theo and The Warden share one")
    }

    /// Saved matches and choices store these ids.
    func testRosterKeepsItsBots() {
        let expected = ["pip": 300, "nell": 450, "otto": 600, "theo": 900, "isla": 1180, "bram": 1320, "elena": 1442,
                        "marcus": 1560, "sora": 1680, "vivienne": 1820, "warden": 2000]
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: BotRoster.all.map { ($0.id, $0.rating) }), expected)
    }

    func testMatchmaking() {
        XCTAssertEqual(BotRoster.closest(to: 1438).id, "elena")
        XCTAssertEqual(BotRoster.closest(to: 100).id, "pip")
        XCTAssertEqual(BotRoster.closest(to: 800).id, "theo")
        XCTAssertEqual(BotRoster.closest(to: 750).id, "theo")   // 600 vs 900: 150 vs 150 → stronger
        XCTAssertEqual(BotRoster.closest(to: 3000).id, "warden")
        XCTAssertEqual(BotRoster.closest(to: 1501).id, "marcus")   // 1442 vs 1560: 59 vs 59 → stronger
    }
}

final class AugmentLibraryTests: XCTestCase {
    func testSetOne() {
        XCTAssertEqual(Set(AugmentLibrary.all.map(\.id)).count, AugmentLibrary.all.count)
        for t in AugmentTier.allCases {
            XCTAssertGreaterThanOrEqual(AugmentLibrary.all.filter { $0.tier == t }.count, 6, "\(t)")
        }
    }

    func testEngineAugmentsMatchCatalog() {
        for def in AugmentCatalog.standard.definitions {
            let info = AugmentLibrary.info(def.id)
            XCTAssertNotNil(info, "\(def.id) missing from AugmentLibrary")
            XCTAssertEqual(info?.name, def.name)
            XCTAssertEqual(info?.tier, def.tier)
        }
    }

    func testCardTextIsShort() {
        for a in AugmentLibrary.all {
            XCTAssertLessThanOrEqual(a.cardText.count, 48, a.name)
            XCTAssertTrue(a.cardText.hasSuffix("."), a.name)
        }
    }

    func testFilters() {
        XCTAssertEqual(
            AugmentLibrary.filtered(tier: .gold, archetype: nil).count,
            AugmentLibrary.all.filter { $0.tier == .gold }.count)
        XCTAssertEqual(AugmentLibrary.filtered(tier: nil, archetype: nil, query: "bishop").map(\.id), ["crossover", "ricochetBishops", "glassCannon"])
        XCTAssertEqual(AugmentLibrary.spotlight(dayIndex: -1).id, AugmentLibrary.all.last!.id)
    }
}

final class TimeControlTests: XCTestCase {
    func testLabels() {
        XCTAssertEqual(TimeControl.blitz5.label, "5+3")
        XCTAssertEqual(TimeControl.blitz5.longLabel, "5+3 Blitz")
        XCTAssertEqual(TimeControl.bullet1.kind, "Bullet")
        XCTAssertEqual(TimeControl.rapid10.kind, "Rapid")
        XCTAssertEqual(TimeControl.untimed.label, "\u{221E}")
        XCTAssertEqual(TimeControl.untimed.longLabel, "Untimed")
        XCTAssertNil(TimeControl.untimed.clock)
        XCTAssertEqual(TimeControl.blitz5.clock, ClockConfig(initialMs: 300_000, incrementMs: 3_000))
    }
}

@MainActor
final class StoreTests: XCTestCase {
    func testDemoCareerMatchesMockups() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let store = AppStore.demo(now: now)
        let s = store.stats
        XCTAssertEqual(store.matches.count, 42)
        XCTAssertEqual(s.record, "24\u{2013}15\u{2013}3")
        XCTAssertEqual(store.profile.level, 14)
        XCTAssertEqual(store.profile.rank.title, "Gold II")
        XCTAssertEqual(store.matches.first?.ratingAfter, 1438)
        XCTAssertEqual(store.matches.first?.ratingDelta, 18)
        XCTAssertEqual(store.matches[1].ratingDelta, -12)
        XCTAssertEqual(store.matches.first?.meta(now: now), "Ranked · 12m ago")
        XCTAssertEqual(store.matches.filter { $0.mode == .ranked }.count, 30)
        XCTAssertGreaterThan(s.ratingSeries.count, 5)
        XCTAssertEqual(s.ratingSeries.last?.rating, 1438)
        XCTAssertEqual(s.chosenAugments.reduce(0) { $0 + $1.matches }, store.matches.reduce(0) { $0 + Set($1.playerAugments).count })
        XCTAssertEqual(GameMode.allCases.reduce(0) { $0 + store.stats(for: $1).total }, 42)
        // Every drafted augment exists and matches its stage tier.
        for m in store.matches {
            XCTAssertEqual(m.playerAugments.count, 3)
            for (i, id) in m.playerAugments.enumerated() {
                XCTAssertEqual(AugmentLibrary.info(id)?.tier, m.stageTiers[i])
            }
        }
        // Ratings chain: each ranked game's "before" is the previous ranked game's "after".
        let ranked = store.matches.filter { $0.mode == .ranked }
        for (newer, older) in zip(ranked, ranked.dropFirst()) {
            XCTAssertEqual(newer.ratingBefore, older.ratingAfter)
        }
    }

    func testAnUndecodableFileIsCopiedAside() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ac-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("augmented-chess.json")
        let copy = dir.appendingPathComponent("augmented-chess.unreadable.json")
        try Data("first".utf8).write(to: url)
        let store = AppStore(fileURL: url)
        XCTAssertEqual(try Data(contentsOf: copy), Data("first".utf8))
        XCTAssertTrue(store.save())
        XCTAssertNotEqual(try Data(contentsOf: url), Data("first".utf8))
        // An earlier copy is the longer history.
        try Data("second".utf8).write(to: url)
        _ = AppStore(fileURL: url)
        XCTAssertEqual(try Data(contentsOf: copy), Data("first".utf8))
    }

    func testRecordAppliesRatingAndPersists() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ac-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = AppStore(fileURL: url)
        XCTAssertEqual(store.profile.rating, 1200)
        store.record(MatchRecord(date: Date(), mode: .ranked, opponentName: "Isla", opponentBotID: "isla",
                                 playedWhite: true, result: .win, ratingBefore: nil, ratingAfter: nil, turns: 20,
                                 durationSeconds: 300, endReason: .kingCaptured, timeControl: .blitz5,
                                 playerAugments: ["forwardMarch", "knightlyMajesty", "sixfoldCheck"],
                                 opponentAugments: ["twinStep", "heirApparent", "doubleTime"],
                                 stageTiers: [.silver, .gold, .prismatic]))
        let gained = store.profile.rating - 1200
        XCTAssertGreaterThan(gained, 0)
        XCTAssertEqual(store.matches.first?.ratingDelta, gained)
        XCTAssertEqual(store.profile.xp, PlayerProfile.xp(for: .win))
        store.update { $0.name = "Rowan" }

        let reloaded = AppStore(fileURL: url)
        XCTAssertEqual(reloaded.profile.name, "Rowan")
        XCTAssertEqual(reloaded.profile.rating, store.profile.rating)
        XCTAssertEqual(reloaded.matches, store.matches)
    }

    func testCasualDoesNotChangeRating() {
        let store = AppStore(fileURL: nil)
        store.record(MatchRecord(date: Date(), mode: .casual, opponentName: "Theo", opponentBotID: "theo",
                                 playedWhite: false, result: .loss, ratingBefore: nil, ratingAfter: nil, turns: 10,
                                 durationSeconds: 100, endReason: .kingCaptured, timeControl: .blitz3,
                                 playerAugments: [], opponentAugments: [], stageTiers: []))
        XCTAssertEqual(store.profile.rating, 1200)
        XCTAssertNil(store.matches.first?.ratingDelta)
        XCTAssertEqual(store.stats.record, "0\u{2013}1\u{2013}0")
    }
}
