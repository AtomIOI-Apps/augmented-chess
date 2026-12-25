import ChessCore
import XCTest
@testable import AppCore

/// The shaft that also crosses the garden (`EffectStyle.overGarden`).
final class EffectShaftTests: XCTestCase {
    private let eye: SIMD3<Float> = [0, 3.545396, 1.328283]

    private func surfaces(to target: SIMD3<Float>, from source: SIMD3<Float>, overGarden: Bool) -> [EffectSurface] {
        var canvas = EffectCanvas(eye: eye, pitch: 1.22173)
        canvas.shaft([1, 0.88, 0.5], 0.75, to: target, from: source, radius: 0.10, overGarden: overGarden)
        return EffectSurface.surfaces(of: canvas)
    }

    /// Where the line from the eye through a corner meets the plane of the frame's top.
    private func seen(_ v: EffectVertex) -> SIMD2<Float> {
        let t = (eye.y - EffectSurface.boardTop) / (eye.y - v.py)
        return [eye.x + (v.px - eye.x) * t, eye.z + (v.pz - eye.z) * t]
    }

    func testTheShaftIsCutWhereTheBoardEnds() throws {
        let parts = surfaces(to: [0.06, 0, -0.30], from: [-0.49, 1.7, -1.5], overGarden: true)
        XCTAssertEqual(parts.count, 2)
        let garden = try XCTUnwrap(parts.first), board = try XCTUnwrap(parts.last), edge = EffectSurface.boardEdge
        XCTAssertTrue(parts.allSatisfy { $0.additive && $0.vertices.count % 3 == 0 && $0.low.x <= $0.high.x })
        for v in board.vertices where v.py < eye.y {
            let at = seen(v)
            XCTAssertLessThan(abs(at.x), edge + 1e-3)
            XCTAssertGreaterThan(at.y, -edge - 1e-3)
        }
        for i in stride(from: 0, to: garden.vertices.count, by: 3) {
            let middle = garden.vertices[i..<i + 3].map(seen).reduce(.zero, +) / 3
            XCTAssertTrue(abs(middle.x) > edge - 1e-3 || middle.y < -edge + 1e-3, "\(middle) lies on the board")
        }
        XCTAssertLessThan(garden.opacity, board.opacity)
        XCTAssertEqual([garden.look, board.look], [.beam, .light])
        // Both parts read the same light where they meet, and some of it is left at the foot.
        for v in board.vertices where !(abs(seen(v).y) < edge - 1e-3) {
            XCTAssertTrue(garden.vertices.contains { abs($0.px - v.px) + abs($0.py - v.py) + abs($0.pz - v.pz) < 1e-5 && $0.u == v.u && $0.v == v.v })
        }
        XCTAssertEqual(try XCTUnwrap(board.vertices.map(\.v).min()), 0.525, accuracy: 1e-3)
    }

    func testAShaftOverTheBoardHasNoGardenPart() {
        XCTAssertEqual(surfaces(to: [0, 0, 0.1], from: [0, 0.3, 0.05], overGarden: true).count, 1)
    }

    /// Only Heir Apparent asks for it; Ascended Monarch's shaft is as it was.
    @MainActor
    func testOnlyHeirApparentAsksForIt() {
        for freeze in EffectRegistry.gallery {
            var canvas = EffectCanvas(eye: eye, pitch: 1.22173)
            let controller = MatchController(setup: .effectGallery(freeze), settings: AppStore.demo().profile.settings)
            _ = freeze.draw(on: &canvas, board: EffectStage(controller.projection, owner: .white, viewer: .white))
            let asks = canvas.batches.contains { $0.style.overGarden }
            if freeze.card != "heirApparent" { XCTAssertFalse(asks, freeze.text) }
        }
        XCTAssertEqual(surfaces(to: [0, 0, 0], from: [-0.75, 2, -1.7], overGarden: false).count, 2, "back and front layer")
    }
}
