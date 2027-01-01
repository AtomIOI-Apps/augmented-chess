import XCTest
import ChessCore
@testable import AppCore

@MainActor
final class NewCardScreenTests: XCTestCase {
    func testHeirPromotesOnTheSixthRank() {
        let cases = [(fen: "4k3/8/8/4P3/8/8/8/4K3 w - - 0 1", color: PlayerColor.white, from: "e5", to: "e6"),
                     (fen: "4k3/8/8/8/4p3/8/8/4K3 b - - 0 1", color: PlayerColor.black, from: "e4", to: "e3")]
        for t in cases {
            for autoQueen in [true, false] {
                let c = duel(fen: t.fen, settings: settings(autoQueen: autoQueen))
                c.state[player: t.color].augments = [OwnedAugment(id: HeirApparent.id, stage: 0)]
                c.state.markHeir(.named(t.from), owner: t.color, source: HeirApparent.id)
                tapMove(c, t.from, t.to)
                if !autoQueen {
                    XCTAssertEqual(c.pendingPromotion?.to, .named(t.to))
                    c.choosePromotion(.rook)
                }
                XCTAssertEqual(c.state.position[.named(t.to)]?.kind, autoQueen ? .queen : .rook)
            }
        }
    }

    func testTexts() throws {
        for a in AugmentLibrary.all {
            XCTAssertLessThanOrEqual(a.rules.count, 190, a.name)
            XCTAssertLessThanOrEqual(a.howItPlays.count, 70, a.name)
            let all = [a.cardText, a.rules, a.howItPlays].joined(separator: " ").lowercased()
            XCTAssertFalse(all.contains("cash it in"), a.name)
            XCTAssertFalse(all.contains("second move can"), a.name)
            XCTAssertFalse(all.contains("capture the king"), a.name)
        }
        let double = try XCTUnwrap(AugmentLibrary.info(DoubleTime.id))
        XCTAssertTrue(double.rules.contains("the first move must end it."))
        let shattered = try XCTUnwrap(AugmentLibrary.info(ShatteredBoard.id))
        XCTAssertTrue(shattered.cardText.contains("three times"))
        XCTAssertTrue(shattered.rules.contains("three times in total"))
    }
}
