import XCTest
import ChessCore
@testable import AppCore

@MainActor
final class SilverUITestSetupTests: XCTestCase {
    /// What `DraftOverlayUITests` relies on: the scripted Silver Rush match opens on 3 Silver cards.
    func testSilverUITestMatchOpensWithThreeSilverCards() {
        let controller = MatchController(setup: .uiTestSilver, settings: GameSettings())
        let offers = controller.activeDraftView?.offers ?? []
        XCTAssertEqual(offers.count, 3)
        XCTAssertTrue(offers.allSatisfy { $0.definition.tier == .silver })
    }

    /// What `EffectMatchUITests` picks.
    func testGoldAndPrismaticUITestMatchesOfferTheirCards() {
        for (setup, card) in [(MatchSetup.uiTestGold, AugmentID("knightlyMajesty")), (.uiTestPrismatic, "ascendedMonarch")] {
            let offers = MatchController(setup: setup, settings: GameSettings()).activeDraftView?.offers ?? []
            XCTAssertTrue(offers.contains { $0.definition.id == card }, card.rawValue)
        }
    }
}
