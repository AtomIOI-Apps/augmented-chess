import Foundation
import XCTest
import ChessCore
@testable import AppCore

final class QuickStartTests: XCTestCase {
    private func profile(rating: Int = Elo.startingRating, name: String = "Juan") -> PlayerProfile {
        PlayerProfile(name: name, rating: rating)
    }

    func testNewProfileDefaultsToCasualVsTheLowestBot() {
        let p = profile()
        XCTAssertNil(p.quickStart)
        XCTAssertEqual(p.prefs, QuickStartPrefs())
        XCTAssertEqual(p.prefs.lastMode, QuickStartPrefs.defaultMode)
        let s = QuickStart.setup(for: p.prefs.lastMode, prefs: p.prefs, profile: p, augments: true, coin: { true })
        XCTAssertEqual(s.mode, .casual)
        XCTAssertEqual(s.opponent, BotRoster.lowest)
        XCTAssertEqual(s.opponent?.rating, 300)
        XCTAssertEqual(s.opponentName, s.opponent?.name)
        XCTAssertEqual(s.playerName, "Juan")
        XCTAssertEqual(s.timeControl, .blitz5)
        XCTAssertEqual(s.draftStyle, .silverRush)
        XCTAssertTrue(s.augmentsEnabled)
    }

    func testAChosenBotIsKept() throws {
        for bot in BotRoster.all {
            let saved = try JSONDecoder().decode(CasualPrefs.self, from: Data("{\"botID\":\"\(bot.id)\"}".utf8))
            XCTAssertEqual(saved.bot, bot)
        }
        XCTAssertEqual(try JSONDecoder().decode(CasualPrefs.self, from: Data("{}".utf8)).bot, BotRoster.lowest)
    }

    @MainActor
    func testTheBotPlaysWithItsOwnSkill() {
        for bot in [BotRoster.lowest, BotRoster.all.last!] {
            let c = MatchController(setup: makeSetup(bot: bot, white: false), settings: settings(),
                                    config: makeConfig(makeSetup(bot: bot, white: false)), engine: ChessEngine())
            XCTAssertEqual(c.botSearchRequest()?.skill, bot.skill)
            XCTAssertEqual(c.botSearchRequest()?.strength, bot.strength)
        }
    }

    func testRankedMatchesClosestBot() {
        for rating in [300, 800, 1200, 1438, 2000] {
            let p = profile(rating: rating)
            let s = QuickStart.setup(for: .ranked, prefs: p.prefs, profile: p, augments: false, coin: { false })
            XCTAssertEqual(s.mode, .ranked)
            XCTAssertEqual(s.opponent, BotRoster.closest(to: rating))
            XCTAssertEqual(s.timeControl, .ranked)
            XCTAssertEqual(s.draftStyle, .classic)
            XCTAssertFalse(s.playedWhite)
            XCTAssertFalse(s.augmentsEnabled)
        }
    }

    func testCasualUsesRememberedPrefs() {
        let p = profile()
        var prefs = QuickStartPrefs()
        let bot = BotRoster.all.last!
        prefs.casual.botID = bot.id
        prefs.casual.timeControl = .rapid15
        prefs.casual.side = .black
        var s = QuickStart.setup(for: .casual, prefs: prefs, profile: p, augments: true, coin: { true })
        XCTAssertEqual(s.opponent?.id, bot.id)
        XCTAssertEqual(s.timeControl, .rapid15)
        XCTAssertFalse(s.playedWhite, "black side ignores the coin")
        prefs.casual.side = .white
        s = QuickStart.setup(for: .casual, prefs: prefs, profile: p, augments: true, coin: { false })
        XCTAssertTrue(s.playedWhite, "white side ignores the coin")
        prefs.casual.side = .random
        XCTAssertTrue(QuickStart.setup(for: .casual, prefs: prefs, profile: p, augments: true, coin: { true }).playedWhite)
        XCTAssertFalse(QuickStart.setup(for: .casual, prefs: prefs, profile: p, augments: true, coin: { false }).playedWhite)
    }

    func testCasualUnknownBotAndUnavailableStyleFallBack() {
        let p = profile()
        var prefs = QuickStartPrefs()
        prefs.casual.botID = "no-such-bot"
        let s = QuickStart.setup(for: .casual, prefs: prefs, profile: p, augments: true)
        XCTAssertEqual(s.opponent, BotRoster.lowest)
        for style in DraftStyle.allCases {
            prefs.casual.draftStyle = style
            let made = QuickStart.setup(for: .casual, prefs: prefs, profile: p, augments: true)
            XCTAssertEqual(made.draftStyle, style.isAvailable ? style : .classic)
        }
    }

    func testDuelNamesFallBack() {
        var prefs = QuickStartPrefs()
        var s = QuickStart.setup(for: .duel, prefs: prefs, profile: profile(name: "Juan"), augments: true)
        XCTAssertEqual(s.mode, .duel)
        XCTAssertNil(s.opponent)
        XCTAssertEqual(s.playerName, "Juan")
        XCTAssertEqual(s.opponentName, "Player 2")
        XCTAssertTrue(s.playedWhite)
        s = QuickStart.setup(for: .duel, prefs: prefs, profile: profile(name: "  "), augments: true)
        XCTAssertEqual(s.playerName, "Player 1")
        prefs.duel.whiteName = " Ana "
        prefs.duel.blackName = "Ben"
        prefs.duel.timeControl = .blitz3
        s = QuickStart.setup(for: .duel, prefs: prefs, profile: profile(), augments: true)
        XCTAssertEqual(s.playerName, "Ana")
        XCTAssertEqual(s.opponentName, "Ben")
        XCTAssertEqual(s.timeControl, .blitz3)
    }

    func testNextAfterPerMode() {
        let p = profile(rating: 1438)
        let ranked = QuickStart.setup(for: .ranked, prefs: p.prefs, profile: profile(rating: 800), augments: true)
        let nextRanked = QuickStart.next(after: ranked, profile: p, coin: { true })
        XCTAssertNotEqual(nextRanked.id, ranked.id)
        XCTAssertEqual(nextRanked.mode, .ranked)
        XCTAssertEqual(nextRanked.opponent, BotRoster.closest(to: 1438), "re-matched at the new rating")
        XCTAssertTrue(nextRanked.augmentsEnabled)

        var prefs = QuickStartPrefs()
        prefs.casual.side = .black
        let casual = QuickStart.setup(for: .casual, prefs: prefs, profile: p, augments: false)
        let nextCasual = QuickStart.next(after: casual, profile: p)
        XCTAssertNotEqual(nextCasual.id, casual.id)
        XCTAssertEqual(nextCasual.opponent, casual.opponent)
        XCTAssertEqual(nextCasual.playedWhite, casual.playedWhite)
        XCTAssertFalse(nextCasual.augmentsEnabled)

        let duel = QuickStart.setup(for: .duel, prefs: prefs, profile: p, augments: true)
        let nextDuel = QuickStart.next(after: duel, profile: p)
        XCTAssertEqual(nextDuel.playedWhite, !duel.playedWhite, "duel rematch swaps sides")
        XCTAssertEqual(nextDuel.playerName, duel.playerName)

        XCTAssertEqual(QuickStart.nextTitle(for: .ranked), "Next Match")
        XCTAssertEqual(QuickStart.nextTitle(for: .casual), "Rematch")
        XCTAssertEqual(QuickStart.nextTitle(for: .duel), "Rematch")
    }

    func testSummaries() {
        let p = profile(rating: 1200, name: "Juan")
        var prefs = QuickStartPrefs()
        XCTAssertEqual(QuickStart.summary(for: .ranked, prefs: prefs, profile: p), "5+3 Blitz · Matched near 1200")
        XCTAssertEqual(QuickStart.summary(for: .casual, prefs: prefs, profile: p), "5+3 Blitz · Silver Rush · Random side")
        XCTAssertEqual(QuickStart.summary(for: .duel, prefs: prefs, profile: p), "Juan vs Player 2 · 5+3 Blitz")
        prefs.duel.timeControl = .untimed
        prefs.duel.whiteName = "Ana"
        XCTAssertEqual(QuickStart.summary(for: .duel, prefs: prefs, profile: p), "Ana vs Player 2 · Untimed")
    }

    func testRememberingUpdatesModeAndCasualFields() {
        let p = profile()
        var prefs = QuickStartPrefs()
        var casual = QuickStart.setup(for: .casual, prefs: prefs, profile: p, augments: true)
        casual.opponent = BotRoster.all[0]
        casual.timeControl = .bullet1
        prefs = QuickStart.remembering(casual, in: prefs)
        XCTAssertEqual(prefs.lastMode, .casual)
        XCTAssertEqual(prefs.casual.botID, BotRoster.all[0].id)
        XCTAssertEqual(prefs.casual.timeControl, .bullet1)
        let ranked = QuickStart.setup(for: .ranked, prefs: prefs, profile: p, augments: true)
        prefs = QuickStart.remembering(ranked, in: prefs)
        XCTAssertEqual(prefs.lastMode, .ranked)
        XCTAssertEqual(prefs.casual.botID, BotRoster.all[0].id, "ranked leaves casual prefs alone")
    }

    func testOldProfileJSONWithoutQuickStartDecodes() throws {
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(profile())) as! [String: Any]
        old.removeValue(forKey: "quickStart")
        let data = try JSONSerialization.data(withJSONObject: old)
        let decoded = try JSONDecoder().decode(PlayerProfile.self, from: data)
        XCTAssertNil(decoded.quickStart)
        XCTAssertEqual(decoded.prefs, QuickStartPrefs())
    }

    func testPartialPrefsJSONFillsDefaults() throws {
        let json = #"{"lastMode":"duel","casual":{"botID":"x"},"duel":{}}"#
        let prefs = try JSONDecoder().decode(QuickStartPrefs.self, from: Data(json.utf8))
        XCTAssertEqual(prefs.lastMode, .duel)
        XCTAssertEqual(prefs.casual.botID, "x")
        XCTAssertEqual(prefs.casual.timeControl, .blitz5)
        XCTAssertEqual(prefs.duel, DuelPrefs())
        let unknown = try JSONDecoder().decode(QuickStartPrefs.self, from: Data(#"{"lastMode":"tournament"}"#.utf8))
        XCTAssertEqual(unknown.lastMode, QuickStartPrefs.defaultMode, "unknown future mode falls back")
    }

    @MainActor
    func testStoreRememberRoundTrips() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("store.json")
        let store = AppStore(fileURL: url)
        var setup = QuickStart.setup(for: .casual, prefs: store.profile.prefs, profile: store.profile, augments: true)
        setup.opponent = BotRoster.all[1]
        setup.timeControl = .rapid10
        store.remember(setup)
        store.updatePrefs { $0.duel.blackName = "Ben" }
        store.setMode(.duel)
        let reloaded = AppStore(fileURL: url)
        XCTAssertEqual(reloaded.profile.prefs.lastMode, .duel)
        XCTAssertEqual(reloaded.profile.prefs.casual.botID, BotRoster.all[1].id)
        XCTAssertEqual(reloaded.profile.prefs.casual.timeControl, .rapid10)
        XCTAssertEqual(reloaded.profile.prefs.duel.blackName, "Ben")
    }
}
