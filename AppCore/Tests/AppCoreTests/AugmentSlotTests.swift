import XCTest
import ChessCore
@testable import AppCore

@MainActor
final class AugmentSlotTests: XCTestCase {
    func testClassicStartSlotsAreAllUpcoming() {
        let c = vsBot(drafts: true, style: .classic)
        XCTAssertEqual(c.augmentSlots(for: .white), [
            .upcoming(stage: 1, afterFullTurn: 0, tier: .silver),
            .upcoming(stage: 2, afterFullTurn: 7, tier: .gold),
            .upcoming(stage: 3, afterFullTurn: 14, tier: .prismatic),
        ])
    }

    func testPickDraftTransitionsStageOneToOwned() throws {
        let c = vsBot(drafts: true, style: .classic)
        let pickedID = try XCTUnwrap(c.activeDraftView?.offers.first?.definition.id)
        c.pickDraft(slot: 0)

        // While the draft is still open waiting on the bot, stage 1 stays upcoming.
        XCTAssertEqual(c.augmentSlots(for: .white).first, .upcoming(stage: 1, afterFullTurn: 0, tier: .silver))

        XCTAssertTrue(c.performBotActionIfNeeded())
        let pill = try XCTUnwrap(c.hud(for: .white).pills.first)
        XCTAssertEqual(pill.id, pickedID)
        XCTAssertEqual(c.augmentSlots(for: .white), [
            .owned(pill),
            .upcoming(stage: 2, afterFullTurn: 7, tier: .gold),
            .upcoming(stage: 3, afterFullTurn: 14, tier: .prismatic),
        ])
    }

    func testGoldRushEmptySecondStageIsSkipped() throws {
        let setup = makeSetup(style: .goldRush)
        var config = makeConfig(setup, drafts: true)
        config.draft.stagesAfterFullTurns = [0, 1, 2]
        let singleGold = ChessEngine(catalog: AugmentCatalog([KnightlyMajesty()]))
        let c = MatchController(setup: setup, settings: settings(), config: config, engine: singleGold)

        c.pickDraft(slot: 0)
        XCTAssertTrue(c.performBotActionIfNeeded())

        // Play one full turn to trigger stage 2 (after full turn 1), which has 0 gold candidates left.
        tapMove(c, "e2", "e4")
        XCTAssertTrue(c.performBotActionIfNeeded())
        XCTAssertEqual(c.state.fullTurnsCompleted, 1)

        let pill = try XCTUnwrap(c.hud(for: .white).pills.first)
        XCTAssertEqual(c.augmentSlots(for: .white), [
            .owned(pill),
            .skipped(stage: 2),
            .upcoming(stage: 3, afterFullTurn: 2, tier: .gold),
        ])
    }

    func testPlainMatchHasNoAugmentSlots() {
        var setup = makeSetup(style: .classic)
        setup.augmentsEnabled = false
        let c = MatchController(setup: setup, settings: settings())
        XCTAssertEqual(c.augmentSlots(for: .white), [])
        XCTAssertEqual(c.augmentSlots(for: .black), [])
    }

    func testPlayableLibraryAndDraftStyleAvailability() {
        let enabledCount = AugmentCatalog.standard.definitions.filter(\.enabled).count
        XCTAssertEqual(AugmentLibrary.playable.count, enabledCount)
        XCTAssertGreaterThanOrEqual(AugmentLibrary.playable.count, 3)
        XCTAssertTrue(AugmentLibrary.playable.allSatisfy { AugmentLibrary.isPlayable($0.id) })
        XCTAssertFalse(AugmentLibrary.isPlayable("nonexistent_augment"))

        XCTAssertTrue(DraftStyle.classic.isAvailable)
        XCTAssertFalse(DraftStyle.goldRush.isAvailable)
        XCTAssertFalse(DraftStyle.prismaticChaos.isAvailable)
    }

    func testDraftTimeoutSetsLastAutoPickedAugmentAndManualActionClearsIt() throws {
        let c = vsBot(drafts: true, engine: richEngine())
        XCTAssertNil(c.lastAutoPickedAugment)
        let firstOffer = try XCTUnwrap(c.activeDraftView?.offers.first?.definition.id)
        c.tick(elapsedMs: 25_000)
        XCTAssertEqual(c.lastAutoPickedAugment, firstOffer)

        // Also verify resolving timeout (bot locks first, then human times out and resolves the draft).
        let c2 = vsBot(drafts: true, engine: richEngine())
        XCTAssertTrue(c2.performBotActionIfNeeded())
        let firstOffer2 = try XCTUnwrap(c2.activeDraftView?.offers.first?.definition.id)
        c2.tick(elapsedMs: 25_000)
        XCTAssertNil(c2.state.draft)
        XCTAssertEqual(c2.lastAutoPickedAugment, firstOffer2)

        // Manual draft action clears the flag.
        c.rerollDraft(slot: 0)
        XCTAssertNil(c.lastAutoPickedAugment)
        c2.pickDraft(slot: 0)
        XCTAssertNil(c2.lastAutoPickedAugment)
    }

    func testSlotNamesAreShortFormsOfFullNames() {
        let all = AugmentLibrary.all
        XCTAssertEqual(Set(all.map(\.slotName)).count, all.count, "slot names must stay unique")
        for info in all {
            XCTAssertFalse(info.slotName.isEmpty, info.id)
            XCTAssertLessThanOrEqual(info.slotName.count, info.name.count, info.id)
            if info.shortName == nil { XCTAssertEqual(info.slotName, info.name) }
        }
        XCTAssertEqual(AugmentLibrary.info("reinforcements")?.slotName, "Reinforce")
        XCTAssertEqual(AugmentLibrary.info("necromancersToll")?.slotName, "Necro Toll")
        XCTAssertEqual(AugmentLibrary.info("recombobulator")?.slotName, "Recombob")
        XCTAssertEqual(AugmentLibrary.info("twinStep")?.slotName, "Twin Step")
    }
}
