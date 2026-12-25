import Foundation
import XCTest
import ChessCore
@testable import AppCore

final class EffectCardTests: XCTestCase {
    private func board(_ fen: String, viewer: PlayerColor = .white, turned: Bool = false) throws -> EffectStage {
        var position = try Position(fen: fen)
        if turned {
            let old = position
            for square in Square.all {
                position[square] = old[Self.across(square)].map { Piece($0.kind, $0.color.opponent, id: $0.id) }
            }
        }
        var stage = EffectStage(owner: viewer, viewer: viewer, pieces: [], facts: EffectFacts())
        for square in Square.all {
            guard let piece = position[square] else { continue }
            let at = stage.xz(square)
            stage.pieces.append(EffectPiece(id: piece.id, kind: piece.kind, color: piece.color, x: at.x, z: at.y))
        }
        return stage
    }

    private static func across(_ square: Square) -> Square { Square(file: square.file, rank: 7 - square.rank)! }

    private func moments(_ card: CardEffects) -> [(EffectMoment, EffectClip)] {
        card.clips.sorted { $0.key.name < $1.key.name }.map { ($0.key, $0.value) }
    }

    /// The port draws what the approved page draws, copy by copy. (The page's own flower size.)
    func testMatchesTheApprovedPage() throws {
        for golden in goldenFrames + goldenGold + goldenNewGold {
            let card = try golden.card == "sanctuaryTiles" ? SanctuaryEffects.make(bloom: 1) : XCTUnwrap(EffectRegistry.cards[AugmentID(golden.card)])
            let moment = EffectMoment(name: golden.moment), name = "\(golden.card):\(golden.moment):\(golden.seconds)"
            var stage = try board(card.demo.fen, viewer: golden.black ? .black : .white, turned: golden.black), cue = card.demo.cue(moment)
            card.demo.facts(moment, &stage.facts)
            if golden.black {
                // The page turns the whole card to Black's seat.
                cue.owner = .black
                cue.squares = cue.squares.map(Self.across)
                (cue.from, cue.to, cue.otherAt) = (cue.from.map(Self.across), cue.to.map(Self.across), cue.otherAt.map(Self.across))
                stage.facts.ghosts = stage.facts.ghosts.map { .init(square: Self.across($0.square), owner: $0.owner.opponent) }
            }
            if name.hasPrefix("phantomCavalry:expire") {
                // On the page the Knight has left f3 already; the app's picture takes an empty square.
                (cue.from, cue.to) = (.named("f3"), .named("f3"))
                let i = try XCTUnwrap(stage.index(at: .named("f3"))), g5 = stage.xz(.named("g5"))
                (stage.pieces[i].x, stage.pieces[i].z) = (g5.x, g5.y)
            }
            var canvas = EffectCanvas()
            if moment == .owned { card.owned?.draw(&canvas, stage, golden.seconds) } else { card.clips[moment]?.pose(&canvas, &stage, cue, golden.seconds) }
            XCTAssertEqual(canvas.dusk, golden.dusk, accuracy: 1e-3, name)
            // The page keeps its horse of mist, with its shadow, outside the canvas.
            let drawn = canvas.batches.filter { !$0.copies.isEmpty && $0.mesh != .knight && !(golden.card == "phantomCavalry" && $0.style.cell == .blob) }
            XCTAssertEqual(drawn.map(\.mesh.rawValue), golden.draws.map(\.mesh), name)
            for (batch, want) in zip(drawn, golden.draws) {
                XCTAssertEqual(batch.copies.count, want.copies, "\(name) \(want.mesh)")
                XCTAssertEqual(batch.style.alpha * batch.fade, want.alpha, accuracy: 2e-3, "\(name) \(want.mesh)")
                XCTAssertEqual(batch.style.add, want.add, accuracy: 1e-3, "\(name) \(want.mesh)")
                var sum: Float = 0
                for copy in batch.copies {
                    let columns = [copy.basis.x, copy.basis.y, copy.basis.z, copy.at]
                    for (c, column) in columns.enumerated() {
                        for r in 0..<3 { sum += column[r] * (1 + Float(c * 4 + r) * 0.1) }
                        if c == 3 { sum += 2.5 }
                    }
                }
                XCTAssertEqual(sum, want.sum, accuracy: 0.02 + abs(want.sum) * 1e-4, "\(name) \(want.mesh)")
            }
        }
    }

    /// Every registered card, by itself: pure in time, inside the budget, and back at rest when it ends.
    func testEveryCardKeepsTheRules() throws {
        for card in EffectRegistry.list {
            let stage = try board(card.demo.fen)
            for (moment, clip) in moments(card) {
                let name = "\(card.id.rawValue):\(moment.name)", cue = card.demo.cue(moment)
                XCTAssertLessThanOrEqual(clip.length, 2.5, name)
                if let lands = clip.lands { XCTAssertTrue(lands > 0 && lands <= clip.length, name) }
                func pose(_ t: Float, calm: Bool = false, markers: [SIMD2<Float>] = []) -> (EffectCanvas, EffectStage) {
                    var canvas = EffectCanvas(calm: calm, markers: markers), s = stage
                    card.demo.facts(moment, &s.facts)
                    clip.pose(&canvas, &s, cue, t)
                    return (canvas, s)
                }
                for step in 0...40 {
                    let t = clip.length * Float(step) / 40, (canvas, posed) = pose(t), again = pose(t).0
                    XCTAssertEqual(canvas.batches, again.batches, name)
                    XCTAssertLessThanOrEqual(canvas.triangleCount, 15_000, name)
                    XCTAssertLessThanOrEqual(canvas.lights.count, 2, name)
                    XCTAssertLessThanOrEqual(pose(t, calm: true).0.flyingCount, (canvas.flyingCount + 1) / 2 + 6, name)
                    XCTAssertEqual(pose(t, markers: [[9, 9]]).0.flyingCount, 0, name)
                    XCTAssertFalse(posed.pieces.contains { !$0.x.isFinite || !$0.y.isFinite || !$0.z.isFinite }, name)
                    for surface in EffectSurface.surfaces(of: canvas) {
                        XCTAssertFalse(surface.vertices.contains { !($0.px + $0.py + $0.pz + $0.nx + $0.ny + $0.nz).isFinite }, name)
                        XCTAssertFalse(surface.vertices.contains { !(0...1).contains($0.u) || !(0...1).contains($0.v) }, name)
                    }
                }
                let (canvas, end) = pose(clip.length)
                XCTAssertEqual([canvas.dusk, canvas.warm, canvas.push, canvas.shake].max()!, 0, accuracy: 1e-4, name)
                XCTAssertTrue(end.openSquares.isEmpty, name)
                for p in end.pieces {
                    XCTAssertTrue(p.show && p.alpha > 0.99, name)
                    XCTAssertEqual(abs(p.y) + abs(p.rx) + abs(p.rz) + abs(p.scale - 1) + abs(p.scaleY - 1) + p.glow, 0, accuracy: 1e-3, name)
                }
                // A carried piece is down on its square when it is said to land, and stays there.
                if let lands = clip.lands, let to = cue.to, moment != .extra("break"), !(card.id == GlassCannonEffects.id) {
                    for t in [lands, clip.length] {
                        let s = pose(t).1, i = try XCTUnwrap(s.mover(cue)), target = s.xz(to)
                        XCTAssertEqual(abs(s.pieces[i].x - target.x) + abs(s.pieces[i].y) + abs(s.pieces[i].z - target.y), 0, accuracy: 1e-3, name)
                    }
                }
            }
            XCTAssertFalse(card.demo.stills.isEmpty, card.id.rawValue)
            for (moment, seconds) in card.demo.stills {
                var canvas = EffectCanvas()
                _ = EffectFreeze(card: card.id, moment: moment, seconds: seconds).draw(on: &canvas, board: stage)
                XCTAssertFalse(canvas.batches.isEmpty, "\(card.id.rawValue):\(moment.name)")
            }
        }
    }

    /// The bounce point follows from both ends; with two ways the open one counts.
    func testTheBishopTurnsAtTheRail() {
        func turn(_ a: String, _ b: String, blocked: [String] = []) -> String? {
            RicochetEffects.bounce(from: .named(a), to: .named(b)) { square in !blocked.contains { .named($0) == square } }
                .map { "\("abcdefgh".map { $0 }[$0.file])\($0.rank + 1)" }
        }
        XCTAssertEqual(turn("e2", "f7"), "h5")
        XCTAssertEqual(turn("f7", "e2"), "h5")
        XCTAssertEqual(turn("b1", "b3"), "a2")
        XCTAssertEqual(turn("d1", "e8"), "h5")
        XCTAssertEqual(turn("d1", "e8", blocked: ["g4"]), "a4")
        XCTAssertNil(turn("c1", "e3"))
        // Shortest bounce: 0.185 s for the plain move plus 0.15 s.
        XCTAssertLessThanOrEqual(RicochetEffects.lands, 0.335)
    }

    /// Rays coloured by direction cover and add, like every other light; together they keep the strength.
    func testColouredRaysCoverAndAdd() {
        var canvas = EffectCanvas()
        var rays = EffectStyle.beam(.one, 0.8, add: 0.45)
        rays.wheel = [0, 0]
        canvas.ray(rays, from: [0.2, 0.1, 0], to: [0, 0.1, 0], width: 0.05)
        let surfaces = EffectSurface.surfaces(of: canvas)
        XCTAssertEqual(surfaces.map(\.additive), [false, true])
        XCTAssertEqual(surfaces[0].opacity, 0.8 * 0.55, accuracy: 1e-5)
        XCTAssertEqual(surfaces[1].opacity, 0.8 * 0.45, accuracy: 1e-5)
        XCTAssertEqual(surfaces[0].vertices, surfaces[1].vertices)
        // A streak: nothing at the rim of the sheet, full strength (half the ramp) in its narrow core.
        let ramp = surfaces[0].vertices.map(\.v)
        XCTAssertEqual(ramp.max() ?? 0, 0.5, accuracy: 1e-4)
        XCTAssertEqual(ramp.min() ?? 1, 0.005, accuracy: 1e-4)
        XCTAssertEqual(surfaces[0].vertices.map(\.px).min() ?? 0, 0, accuracy: 1e-5)
        XCTAssertEqual(surfaces[0].vertices.map(\.px).max() ?? 0, 0.2, accuracy: 1e-5)
    }

    func testFreezeText() {
        XCTAssertEqual(EffectFreeze("ascendedMonarch:pick:0.8"), EffectFreeze(card: "ascendedMonarch", moment: .pick, seconds: 0.8))
        XCTAssertEqual(EffectFreeze("sanctuaryTiles:break:0.2")?.moment, .extra("break"))
        XCTAssertNil(EffectFreeze("nobody:pick:0.8"))
        XCTAssertNil(EffectFreeze("ascendedMonarch:pick"))
        XCTAssertEqual(EffectRegistry.gallery.count, EffectRegistry.list.reduce(0) { $0 + $1.demo.stills.count })
        for freeze in EffectRegistry.gallery { XCTAssertEqual(EffectFreeze(freeze.text), freeze) }
    }

    /// The seat decides where a square is; the rules of forward follow the owner.
    func testStageSeats() throws {
        let white = try board("4k3/8/8/8/8/8/8/4K3 w - - 0 1"), black = try board("4k3/8/8/8/8/8/8/4K3 w - - 0 1", viewer: .black)
        XCTAssertEqual(white.xz(.named("a1")).x, -0.42, accuracy: 1e-5)
        XCTAssertEqual(black.xz(.named("a1")).x, 0.42, accuracy: 1e-5)
        XCTAssertEqual(black.xz(.named("e8")).y, 0.42, accuracy: 1e-5)
        var other = white
        other.owner = .black
        XCTAssertEqual([white.forward, black.forward, other.forward], [-1, -1, 1])
    }
}

final class EffectTimelineTests: XCTestCase {
    private func stage() throws -> EffectStage {
        let position = try Position(fen: MonarchEffects.card.demo.fen)
        var stage = EffectStage(owner: .white, viewer: .white, pieces: [], facts: EffectFacts())
        for square in Square.all {
            guard let piece = position[square] else { continue }
            let at = stage.xz(square)
            stage.pieces.append(EffectPiece(id: piece.id, kind: piece.kind, color: piece.color, x: at.x, z: at.y))
        }
        stage.facts.cards = [.white: [MonarchEffects.id]]
        return stage
    }

    func testAClipEndsAndGivesThePieceBack() throws {
        var line = EffectTimeline(), stage = try stage()
        let cue = MonarchEffects.card.demo.cue(.use), king = stage.pieces[try XCTUnwrap(stage.mover(cue))].id
        XCTAssertFalse(line.start(EffectCue("nobody", .use, owner: .white), stage: stage, at: 10))
        XCTAssertTrue(line.start(cue, stage: stage, at: 10))
        XCTAssertEqual(line.end, 10.8, accuracy: 1e-5)
        var canvas = EffectCanvas()
        let frame = line.draw(on: &canvas, at: 10.3)
        XCTAssertEqual(frame.pieces.map(\.id), [king])
        XCTAssertGreaterThan(frame.mood.dusk, 0.5)
        XCTAssertTrue(line.prune(10.5).isEmpty)
        XCTAssertEqual(line.prune(10.81), [king])
        XCTAssertFalse(line.isRunning)
        // Cut short: the same piece comes back.
        line.start(cue, stage: stage, at: 20)
        _ = line.draw(on: &canvas, at: 20.2)
        XCTAssertEqual(line.finish(), [king])
        XCTAssertFalse(line.isRunning)
        stage.facts.cards = [:]
        XCTAssertFalse(line.isAnimated(stage.facts))
    }

    func testTheLastingLookWaitsForItsClip() throws {
        var line = EffectTimeline()
        let stage = try stage()
        func crowns() -> Int {
            var canvas = EffectCanvas()
            line.drawOwned(on: &canvas, live: stage, clock: 1)
            return canvas.batches.filter { $0.mesh == .crown }.count
        }
        XCTAssertTrue(line.isAnimated(stage.facts))
        XCTAssertEqual(crowns(), 1)
        line.start(MonarchEffects.card.demo.cue(.use), stage: stage, at: 0)
        XCTAssertEqual(crowns(), 0)
        _ = line.finish()
        XCTAssertEqual(crowns(), 1)
    }

    func testReduceMotionMovesNothing() throws {
        var line = EffectTimeline(reduceMotion: true)
        let stage = try stage()
        XCTAssertFalse(line.isAnimated(stage.facts))
        line.start(MonarchEffects.card.demo.cue(.use), stage: stage, at: 0)
        XCTAssertEqual(line.end, 0.5, accuracy: 1e-5)
        var canvas = EffectCanvas(reduceMotion: true)
        let frame = line.draw(on: &canvas, at: 0.25)
        XCTAssertTrue(frame.pieces.isEmpty)
        XCTAssertEqual(frame.mood, EffectMood())
        XCTAssertEqual(canvas.flyingCount, 0)
        XCTAssertTrue(canvas.batches.contains { $0.style.cell == .spectrum })
    }

    func testCalmTakesTheShortForm() {
        let cue = MonarchEffects.card.demo.cue(.use)
        XCTAssertEqual(EffectTimeline(calm: true).clip(for: cue)?.length, 0.35)
        XCTAssertEqual(EffectTimeline().clip(for: cue)?.length, 0.8)
    }
}
