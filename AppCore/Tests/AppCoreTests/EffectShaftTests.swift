import ChessCore
import XCTest
@testable import AppCore

/// The shaft that also crosses the garden (`EffectStyle.overGarden`).
final class EffectShaftTests: XCTestCase {
    private let eye: SIMD3<Float> = [0, 3.545396, 1.328283]

    private func surfaces(to target: SIMD3<Float>, from source: SIMD3<Float>, radius: Float = 0.10) -> [EffectSurface] {
        var canvas = EffectCanvas(eye: eye, pitch: 1.22173)
        canvas.shaft([1, 0.88, 0.5], 0.75, to: target, from: source, radius: radius)
        return EffectSurface.surfaces(of: canvas)
    }

    /// Where the line from the eye through a corner meets the plane of the frame's top.
    private func seen(_ v: EffectVertex) -> SIMD2<Float> {
        let t = (eye.y - EffectSurface.boardTop) / (eye.y - v.py)
        return [eye.x + (v.px - eye.x) * t, eye.z + (v.pz - eye.z) * t]
    }

    func testTheShaftIsCutWhereTheBoardEnds() throws {
        try assertCut(surfaces(to: [0.06, 0, -0.30], from: [-0.49, 1.7, -1.5]))
        // Ascended Monarch's two, down to a King on its first square.
        try assertCut(surfaces(to: [0.06, -0.01, 0.42], from: [-0.69, 2, -1.28], radius: 0.105))
        try assertCut(surfaces(to: [0.06, 0, 0.42], from: [-0.69, 2, -1.28], radius: 0.05))
    }

    private func assertCut(_ parts: [EffectSurface]) throws {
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
        XCTAssertEqual(surfaces(to: [0, 0, 0.1], from: [0, 0.3, 0.05]).count, 1)
    }

    /// The slanting shafts only: the upright beams of other cards are drawn as they were.
    @MainActor
    func testOnlyTheSlantingShaftsAreCut() {
        var cut: Set<String> = []
        for freeze in EffectRegistry.gallery {
            var canvas = EffectCanvas(eye: eye, pitch: 1.22173)
            let controller = MatchController(setup: .effectGallery(freeze), settings: AppStore.demo().profile.settings)
            _ = freeze.draw(on: &canvas, board: EffectStage(controller.projection, owner: .white, viewer: .white))
            if canvas.batches.contains(where: { $0.style.overGarden }) { cut.insert("\(freeze.card.rawValue):\(freeze.moment.name)") }
        }
        XCTAssertEqual(cut, ["ascendedMonarch:pick", "heirApparent:use"])
    }
}
