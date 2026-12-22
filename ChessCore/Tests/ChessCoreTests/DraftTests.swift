@testable import ChessCore
import ChessCoreTestSupport
import XCTest

final class DraftTests: XCTestCase {
    /// Only stubs: exactly 6 per tier, so a full draft (3 offers + 3 rerolls) empties the deck.
    let stubEngine = ChessEngine(catalog: AugmentCatalog(TestAugments.fillers(perTier: 6)))

    func config(seed: UInt64 = 1, stages: [Int] = [0, 7, 14], tiers: [AugmentTier]? = nil, clock: ClockConfig? = nil) -> MatchConfig {
        var d = DraftConfig()
        d.stagesAfterFullTurns = stages
        if let tiers { d.tierPatterns = [TierPattern(tiers, weight: 1)] }
        return MatchConfig(seed: MatchSeed(seed), clock: clock, draft: d)
    }

    func testStage1OpensBeforeMove1WithMirroredTier() throws {
        let s = try draftEngine.newMatch(config())
        let d = try XCTUnwrap(s.draft)
        XCTAssertEqual(d.stage, 0)
        XCTAssertEqual(d.tier, s.tierPattern[0])
        XCTAssertEqual(Set(draftEngine.actors(s)), [.white, .black])
        for c in PlayerColor.allCases {
            XCTAssertEqual(d[c].offers.count, 3)
            XCTAssertEqual(Set(d[c].offers.map(\.current)).count, 3)
            XCTAssertTrue(d[c].offers.allSatisfy { draftEngine.catalog.definition($0.current)?.tier == d.tier })
            XCTAssertEqual(draftEngine.legalActions(s, for: c).count, 6) // 3 picks + 3 rerolls
        }
        XCTAssertTrue(draftEngine.legalActions(s, for: .white).allSatisfy(\.isDraftAction))
        assertHealthy(draftEngine, s)
    }

    func testRerollsShowSixDistinctThenStop() throws {
        var s = try stubEngine.newMatch(config())
        for slot in 0..<3 { try stubEngine.apply(.draftReroll(slot: slot), by: .white, to: &s) }
        let pd = s.draft![.white]
        XCTAssertEqual(pd.seen.count, 6)
        XCTAssertEqual(Set(pd.seen).count, 6)
        XCTAssertTrue(pd.deck.isEmpty)
        XCTAssertFalse(stubEngine.legalActions(s, for: .white).contains { if case .draftReroll = $0 { true } else { false } })
        XCTAssertThrowsError(try stubEngine.apply(.draftReroll(slot: 0), by: .white, to: &s))
        assertHealthy(stubEngine, s)
    }

    func testOneRerollPerSlotAndBonusRerolls() throws {
        var s = try draftEngine.newMatch(config()) // 7 per tier → deck of 4
        try draftEngine.apply(.draftReroll(slot: 1), by: .white, to: &s)
        XCTAssertFalse(draftEngine.legalActions(s, for: .white).contains(.draftReroll(slot: 1)))
        s[player: .white].bonusRerolls = 1
        XCTAssertTrue(draftEngine.legalActions(s, for: .white).contains(.draftReroll(slot: 1)))
        try draftEngine.apply(.draftReroll(slot: 1), by: .white, to: &s)
        XCTAssertEqual(s[player: .white].bonusRerolls, 0)
        XCTAssertEqual(s.draft![.white].offers[1].rerollsUsed, 2)
        assertHealthy(draftEngine, s)
    }

    func testSimultaneousBlindPick() throws {
        var s = try draftEngine.newMatch(config())
        let whiteOffer = s.draft![.white].offers[2].current
        try draftEngine.apply(.draftPick(slot: 2), by: .white, to: &s)
        XCTAssertNotNil(s.draft, "draft stays open until both lock")
        XCTAssertEqual(draftEngine.actors(s), [.black])
        XCTAssertTrue(draftEngine.legalActions(s, for: .white).isEmpty)
        let blackView = draftEngine.projection(s, viewer: .black)
        XCTAssertEqual(blackView.draft?.opponentLocked, true)
        XCTAssertNil(blackView.draft?.myPick)
        XCTAssertTrue(blackView.players.allSatisfy { $0.pills.isEmpty }, "nothing revealed before both lock")
        XCTAssertEqual(draftEngine.projection(s, viewer: .white).draft?.myPick, whiteOffer)

        let blackOffer = s.draft![.black].offers[0].current
        try draftEngine.apply(.draftPick(slot: 0), by: .black, to: &s)
        XCTAssertEqual(s.phase, .play)
        XCTAssertEqual(s[player: .white].augments.map(\.id), [whiteOffer])
        XCTAssertEqual(s[player: .black].augments.map(\.id), [blackOffer])
        XCTAssertEqual(s.draftHistory.first?.picks, [whiteOffer, blackOffer])
        XCTAssertEqual(s.kingCaptureBanTurns, 2)
        assertHealthy(draftEngine, s)
    }

    func testTimeoutAutoPicksSlot1() throws {
        var s = try draftEngine.newMatch(config())
        let first = s.draft![.white].offers[0].current
        XCTAssertTrue(draftEngine.timeout(.white, state: &s))
        XCTAssertEqual(s.draft![.white].pick, first)
        XCTAssertTrue(s.draft![.white].timedOut)
        XCTAssertFalse(draftEngine.timeout(.white, state: &s), "already locked")
        XCTAssertEqual(s.log, [.timeout(.white)])
    }

    func testActingAfterDraftTimerAutoPicksSlot1() throws {
        var s = try draftEngine.newMatch(config())
        let first = s.draft![.black].offers[0].current
        try draftEngine.apply(.draftReroll(slot: 0), by: .black, elapsedMs: 26_000, to: &s)
        XCTAssertEqual(s.draft![.black].pick, first, "late reroll is ignored; slot 1 auto-picked")
        XCTAssertEqual(s.draft![.black].seen.count, 3)
    }

    func testClocksPausedDuringDraft() throws {
        var s = try draftEngine.newMatch(config(clock: .rapid5plus3))
        try draftEngine.apply(.draftReroll(slot: 0), by: .white, elapsedMs: 5_000, to: &s)
        try draftEngine.apply(.draftPick(slot: 0), by: .white, elapsedMs: 5_000, to: &s)
        try draftEngine.apply(.draftPick(slot: 0), by: .black, elapsedMs: 9_000, to: &s)
        XCTAssertEqual(s[player: .white].clockMs, 300_000)
        XCTAssertEqual(s[player: .black].clockMs, 300_000)
        XCTAssertFalse(draftEngine.projection(s, viewer: .white).players.contains { $0.clockRunning && $0.color == .black })
    }

    func testFallbackWhenTierHasFewAugments() throws {
        // Single augment per tier → 1 offer, no reroll.
        let e = ChessEngine(catalog: AugmentCatalog([ForwardMarch(), KnightlyMajesty(), SixfoldCheck()]))
        var s = try e.newMatch(config(tiers: [.gold, .gold, .gold]))
        XCTAssertEqual(s.draft![.white].offers.map(\.current), [KnightlyMajesty.id])
        XCTAssertEqual(e.legalActions(s, for: .white), [.draftPick(slot: 0)])
        try e.apply(.draftPick(slot: 0), by: .white, to: &s)
        try e.apply(.draftPick(slot: 0), by: .black, to: &s)
        XCTAssertTrue(s[player: .white].owns(KnightlyMajesty.id))
        XCTAssertTrue(s[player: .black].owns(KnightlyMajesty.id), "each side may own the same augment")
    }

    func testEmptyTierSkipsAndOwnedAugmentsAreNotReoffered() throws {
        let e = ChessEngine(catalog: AugmentCatalog([ForwardMarch(), KnightlyMajesty(), SixfoldCheck()]))
        var s = try e.newMatch(config(stages: [0, 1, 2], tiers: [.gold, .gold, .silver]))
        try e.apply(.draftPick(slot: 0), by: .white, to: &s)
        try e.apply(.draftPick(slot: 0), by: .black, to: &s)
        play(e, &s, "g1f3")
        play(e, &s, "g8f6")
        // Stage 2 is gold again: both already own the only gold augment → nothing to offer, no draft.
        XCTAssertEqual(s.phase, .play)
        XCTAssertEqual(s.draftHistory.count, 2)
        XCTAssertEqual(s.draftHistory[1].picks, [nil, nil])
        play(e, &s, "f3g1")
        play(e, &s, "f6g8")
        XCTAssertEqual(s.draft?.tier, .silver)
        XCTAssertEqual(s.draft![.white].offers.map(\.current), [ForwardMarch.id])
    }

    func testDisabledAugmentsAreNeverOffered() throws {
        let allSilvers = AugmentCatalog.standard.definitions.filter { $0.tier == .silver }.map(\.id)
        let e = ChessEngine(catalog: .standard.disabling(allSilvers))
        let s = try e.newMatch(config(tiers: [.silver]))
        XCTAssertEqual(s.phase, .play, "no enabled silver augment → draft skipped")
        XCTAssertTrue(e.draftCandidates(s, tier: .silver, for: .white).isEmpty)
    }

    func testDraftScheduleAfterFullTurns7And14() throws {
        var s = try stubEngine.newMatch(config())
        let shuffle = ["g1f3", "g8f6", "f3g1", "f6g8"]
        var i = 0
        var openedAt: [Int] = []
        while s.turnsTaken < 30 {
            if let d = s.draft {
                openedAt.append(s.turnsTaken)
                XCTAssertEqual(d.stage, openedAt.count - 1)
                try stubEngine.apply(.draftPick(slot: 0), by: .white, to: &s)
                try stubEngine.apply(.draftPick(slot: 0), by: .black, to: &s)
                continue
            }
            play(stubEngine, &s, shuffle[i % 4])
            i += 1
        }
        XCTAssertEqual(openedAt, [0, 14, 28])
        XCTAssertEqual(s.draftHistory.map(\.afterTurns), [0, 14, 28])
        XCTAssertEqual(s[player: .white].augments.count, 3)
        XCTAssertEqual(s.draftHistory.map(\.tier), s.tierPattern)
    }

    func testOffersIndependentOfActionOrder() throws {
        var a = try draftEngine.newMatch(config(seed: 77))
        var b = a
        try draftEngine.apply(.draftReroll(slot: 0), by: .white, to: &a)
        try draftEngine.apply(.draftReroll(slot: 2), by: .black, to: &a)
        try draftEngine.apply(.draftReroll(slot: 2), by: .black, to: &b)
        try draftEngine.apply(.draftReroll(slot: 0), by: .white, to: &b)
        XCTAssertEqual(a.draft, b.draft)
    }

    func testTierPatternFollowsWeights() throws {
        var d = DraftConfig()
        d.tierPatterns = [TierPattern([.silver, .gold, .gold], weight: 0), TierPattern([.prismatic, .gold, .prismatic], weight: 3)]
        for seed in 0..<20 {
            let s = try draftEngine.newMatch(MatchConfig(seed: MatchSeed(UInt64(seed)), draft: d))
            XCTAssertEqual(s.tierPattern, [.prismatic, .gold, .prismatic])
        }
        var seenPatterns = Set<[AugmentTier]>()
        for seed in 0..<200 {
            seenPatterns.insert(try draftEngine.newMatch(MatchConfig(seed: MatchSeed(UInt64(seed)))).tierPattern)
        }
        XCTAssertEqual(seenPatterns.count, DraftConfig.defaultPatterns.count, "all weighted patterns occur")
    }
}
