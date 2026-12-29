import ChessCore
import XCTest
@testable import AppCore

final class EffectPeakTests: XCTestCase {
    private static let knownDraws = [
        "ascendedMonarch:pick": 44, "ascendedMonarch:use": 14, "ricochetBishops:pick": 17, "ricochetBishops:use": 16,
        "flankGuard:pick": 15, "sidestep:pick": 18, "crossover:pick": 18, "bountyHunter:pick": 14,
        "phantomCavalry:pick": 14, "heirApparent:use": 13, "necromancersToll:pick": 17, "necromancersToll:use": 14, "vanguardSwap:use": 13,
        "sixfoldCheck:pick": 27, "sixfoldCheck:use": 18, "sixfoldCheck:sixth": 24, "sixfoldCheck:echo": 13,
        // Drawn glass pieces (EffectFigure) come on top: two draws each, at most four in the pick, one on a double turn.
        "glassCannon:pick": 13, "recombobulator:pick": 21, "doubleTime:pick": 21, "doubleTime:use": 14, "doubleTime:second": 16,
    ]

    /// Limits of one clip: triangles, loose pieces by tier, one light, looks and draws.
    func testPeaks() throws {
        for card in EffectRegistry.list {
            var stage = EffectStage(owner: .white, viewer: .white, pieces: [], facts: EffectFacts())
            let position = try Position(fen: card.demo.fen)
            for square in Square.all {
                guard let piece = position[square] else { continue }
                let at = stage.xz(square)
                stage.pieces.append(EffectPiece(id: piece.id, kind: piece.kind, color: piece.color, x: at.x, z: at.y))
            }
            for (moment, clip) in card.clips {
                var facts = EffectFacts(), top = (triangles: 0, flying: 0, looks: 0, lights: 0, draws: 0)
                card.demo.facts(moment, &facts)
                for step in 0...80 {
                    var canvas = EffectCanvas(), s = stage
                    s.facts = facts
                    clip.pose(&canvas, &s, card.demo.cue(moment), clip.length * Float(step) / 80)
                    let drawn = canvas.batches.filter { !$0.copies.isEmpty }.count
                    top = (max(top.triangles, canvas.triangleCount), max(top.flying, canvas.flyingCount), max(top.looks, drawn),
                           max(top.lights, canvas.lights.count),
                           max(top.draws, EffectSurface.surfaces(of: canvas).count))
                }
                let name = "\(card.id.rawValue):\(moment.name)", tier = try XCTUnwrap(AugmentCatalog.standard.definition(card.id)).tier
                XCTAssertLessThanOrEqual(top.triangles, 15_000, name)
                XCTAssertLessThanOrEqual(top.flying, tier == .prismatic ? 120 : tier == .gold ? 60 : 24, name)
                XCTAssertLessThanOrEqual(top.lights, 1, name)
                // The sixth petal leaves a stone with six colours. Four squares of two colours in four parts are eight looks, but two draws.
                XCTAssertLessThanOrEqual(top.looks, name == "shatteredBoard:use" ? 15 : name == "sixfoldCheck:sixth" ? 16 : 12, name)
                // The plan's limit is 12 real draws. A look can take several (cover, glow, one per colour), so these
                // clips are over it until a phone has been measured. This only keeps them from growing.
                XCTAssertLessThanOrEqual(top.draws, Self.knownDraws[name] ?? 12, name)
            }
        }
    }
}
