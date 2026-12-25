import ChessCore
import XCTest
@testable import AppCore

/// Shattered Board: the picture against the approved page, and whole matches played by the engine.
@MainActor
final class EffectNewGroundTests: XCTestCase {
    private typealias Table = EffectNewGoldTests.Table
    private let card = ShatteredBoardEffects.card

    private func stage(_ moment: EffectMoment) throws -> EffectStage {
        let position = try Position(fen: card.demo.fen)
        var stage = EffectStage(owner: .white, viewer: .white, pieces: [], facts: EffectFacts())
        for square in Square.all {
            guard let piece = position[square] else { continue }
            let at = stage.xz(square)
            stage.pieces.append(EffectPiece(id: piece.id, kind: piece.kind, color: piece.color, x: at.x, z: at.y))
        }
        card.demo.facts(moment, &stage.facts)
        return stage
    }

    func testMatchesTheApprovedPage() throws {
        for line in goldenNewGround.split(separator: "\n") {
            let part = line.split(separator: "|"), head = part[0].split(separator: " "), t = Float(head[1])!
            let moment: EffectMoment = head[0] == "warning" ? .extra("warning") : EffectMoment(name: String(head[0]))
            var stage = try stage(moment), canvas = EffectCanvas()
            card.clips[moment]?.pose(&canvas, &stage, card.demo.cue(moment), t)
            for (value, want) in zip([canvas.dusk, canvas.push, canvas.shake], head[2...]) {
                XCTAssertEqual(value, Float(want)!, accuracy: 2e-3, "\(head)")
            }
            var drawn: [String: (Int, Float)] = [:]
            for batch in canvas.batches {
                for copy in batch.copies {
                    var sum: Float = 2.5
                    for (c, column) in [copy.basis.x, copy.basis.y, copy.basis.z, copy.at].enumerated() {
                        for r in 0..<3 { sum += column[r] * (1 + Float(c * 4 + r) * 0.1) }
                    }
                    let old = drawn[batch.mesh.rawValue] ?? (0, 0)
                    drawn[batch.mesh.rawValue] = (old.0 + 1, old.1 + sum)
                }
            }
            for draw in part[1].split(separator: ";") {
                let f = draw.split(separator: " "), mesh = String(f[0]), have = drawn.removeValue(forKey: mesh) ?? (0, 0)
                XCTAssertEqual(have.0, Int(f[1])!, "\(head) \(mesh)")
                XCTAssertEqual(have.1, Float(f[2])!, accuracy: 0.05 + Float(f[2])! * 2e-3, "\(head) \(mesh)")
            }
            // The app's board has dropped the squares by then, so their parts hold together from the start.
            if moment == .use, t < 0.3 { for i in 0..<4 { XCTAssertEqual(drawn.removeValue(forKey: "chunk\(i)")?.0, 4) } }
            XCTAssertTrue(drawn.isEmpty, "\(head) \(drawn.keys)")
            for tile in part[2].split(separator: ";") {
                let f = tile.split(separator: " "), square = Square.named(String(f[0]))
                XCTAssertEqual(stage.openSquares.contains(square), f[2] == "0" || moment == .use && t < 0.3 && f[0] != "a1" && f[0] != "h4", "\(head) \(f[0])")
                if f[2] == "1", moment != .use { XCTAssertEqual(stage.tileHeights[square] ?? 0, Float(f[1])!, accuracy: 1e-3, "\(head) \(f[0])") }
            }
        }
    }

    func testTheDeepIsSeenOnlyThroughItsOwnSquare() {
        let stage = EffectStage(owner: .white, viewer: .white, pieces: [], facts: EffectFacts())
        for name in ["a1", "h1", "a8", "e8", "h5"] {
            var canvas = EffectCanvas()
            canvas.hole(stage, .named(name))
            let c = stage.xz(.named(name)), eye = canvas.eye
            for surface in EffectSurface.surfaces(of: canvas) {
                XCTAssertFalse(surface.vertices.isEmpty, name)
                for v in surface.vertices {
                    let k = eye.y / (eye.y - v.py)
                    XCTAssertLessThanOrEqual(v.py, 0.001)
                    XCTAssertLessThan(abs(eye.x + (v.px - eye.x) * k - c.x), 0.066, name)
                    XCTAssertLessThan(abs(eye.z + (v.pz - eye.z) * k - c.y), 0.066, name)
                }
            }
        }
    }

    // MARK: Whole matches

    private let fen = "rn1q1rk1/ppp2p1p/3p1np1/4p3/4P3/3P1NP1/PPP2P1P/RN1Q1RK1 w - - 0 1"
    private func names(_ squares: Set<Square>) -> Set<String> { Set(squares.map(\.name)) }

    /// One turn before the cracks (`crack` 0) or before the fall of that group.
    private func match(viewer: PlayerColor, crack: Int = 0, ticks: Int = 5, heirs: [String] = [], fen: String? = nil) -> Table {
        Table(fen ?? self.fen, [ShatteredBoard.id] + (heirs.isEmpty ? [] : [HeirApparent.id]), viewer: viewer) { state, owner in
            state.updateAugment(ShatteredBoard.id, owner: owner) {
                $0.counters[ShatteredBoard.ticksKey] = ticks
                $0.counters[ShatteredBoard.crackKey] = crack
            }
            for square in heirs { state.markHeir(.named(square), owner: owner, source: HeirApparent.id) }
        }
    }

    func testTheWarningOpensTheEnginesSquares() {
        for viewer in PlayerColor.allCases {
            let t = match(viewer: viewer, ticks: 3)
            t.start()
            XCTAssertEqual(t.places(.crack).count, 0)
            tapMove(t.c, "a2", "a3")
            var most = 0, dipped = false
            t.show {
                most = max(most, t.places(.crack).count)
                dipped = dipped || !t.raised.isEmpty
            }
            t.run(2) {
                most = max(most, t.places(.crack).count)
                dipped = dipped || !t.raised.isEmpty
            }
            XCTAssertEqual(most, 4)
            XCTAssertTrue(dipped)
            XCTAssertFalse(t.director.isRunning)
            XCTAssertTrue(t.raised.isEmpty)
            let cracked = Set(t.projection.squares.filter(\.isCracked).map(\.square))
            XCTAssertEqual(cracked.count, 4)
            XCTAssertEqual(t.places(.crack).count, 4, "the cracks stay")
        }
    }

    func testTheFallTakesWhatStoodThere() throws {
        for viewer in PlayerColor.allCases {
            let t = match(viewer: viewer, crack: 2)
            t.start()
            XCTAssertEqual(t.places(.crack).count, 4)
            XCTAssertEqual(t.places(.well).count, 0)
            let king = try XCTUnwrap(t.id("g1")), old = t.xz("g1")
            var kinds: Set<PieceKind> = [], deepest: Float = 0, highest: Float = 0, parts = 0, first: SIMD2<Float>?
            tapMove(t.c, "a2", "a3")
            func watch() {
                for figure in t.canvas.figures {
                    kinds.insert(figure.kind)
                    deepest = min(deepest, figure.at.y)
                }
                if let p = t.posed[king] {
                    if first == nil { first = [p.x, p.z] }
                    highest = max(highest, p.y)
                }
                parts = max(parts, t.places(.chunk0).count)
            }
            t.show(each: watch)
            t.run(2, each: watch)
            XCTAssertEqual(kinds, [.knight])
            XCTAssertLessThan(deepest, -0.5)
            XCTAssertGreaterThan(highest, 0.1, "the King leaps")
            XCTAssertLessThan(abs(try XCTUnwrap(first).x - old.x) + abs(try XCTUnwrap(first).y - old.y), 0.05, "from its old square")
            XCTAssertEqual(parts, 4)
            XCTAssertFalse(t.director.isRunning)
            XCTAssertTrue(t.canvas.figures.isEmpty && t.open.isEmpty && t.posed.isEmpty)
            XCTAssertEqual(names(t.canvas.holes), ["b1", "g1", "b8", "g8"])
            XCTAssertEqual(t.places(.crack).count, 0)
        }
    }

    func testNothingIsDrawnTwice() {
        for (crack, ticks) in [(2, 5), (0, 3)] {
            let t = match(viewer: .white, crack: crack, ticks: ticks)
            t.start()
            tapMove(t.c, "a2", "a3")
            func watch() {
                XCTAssertEqual(t.places(.rim).count, 1)
                for mesh in [EffectMesh.well, .crack] {
                    let at = t.places(mesh).map { "\($0.x) \($0.z)" }
                    XCTAssertEqual(Set(at).count, at.count, "\(mesh)")
                }
            }
            t.show(each: watch)
            t.run(2, each: watch)
        }
    }

    func testARejoinShowsTheHolesAtOnce() {
        let t = match(viewer: .white, crack: 2)
        t.start()
        tapMove(t.c, "a2", "a3")
        let again = Table(t.c, viewer: .black)
        again.start()
        XCTAssertFalse(again.director.isRunning)
        XCTAssertEqual(names(again.canvas.holes), ["b1", "g1", "b8", "g8"])
        XCTAssertEqual(again.places(.rim).count, 1)
    }

    func testReduceMotionShowsTheResultWithoutTravel() {
        let t = match(viewer: .white, crack: 2)
        t.director = EffectDirector(host: t, reduceMotion: true)
        t.start()
        tapMove(t.c, "a2", "a3")
        t.show()
        t.run(0.2) {
            XCTAssertTrue(t.posed.isEmpty && t.canvas.figures.isEmpty && t.raised.isEmpty)
            XCTAssertEqual(self.names(t.canvas.holes), ["b1", "g1", "b8", "g8"])
        }
        t.run(1)
        XCTAssertEqual(t.places(.well).count, 4)
    }

    func testACrownFallsWithItsPiece() {
        let t = match(viewer: .white, crack: 5, heirs: ["a2", "c2"])
        t.start()
        XCTAssertEqual(t.places(.crown).count, 2)
        tapMove(t.c, "d3", "d4")
        t.show()
        t.run(0.6)
        XCTAssertEqual(t.places(.crown).count, 1, "no crown over the hole")
        t.run(2)
        XCTAssertEqual(t.places(.crown).count, 1)
    }

    func testTheFirstFallIsTheWholeClipAndACalmOneTheShort() {
        var lengths: [Int] = []
        for (level, dusk) in [(EffectLevel.full, true), (.calm, false)] {
            let t = match(viewer: .white, crack: 2)
            t.director = EffectDirector(host: t, level: level)
            t.start()
            tapMove(t.c, "a2", "a3")
            var dark: Float = 0, frames = 0
            func watch() {
                dark = max(dark, t.mood.dusk)
                if t.director.isRunning { frames += 1 }
                // Sheer stone makes the board pause when it is first drawn.
                XCTAssertTrue(t.canvas.figures.allSatisfy { $0.alpha == 1 })
            }
            t.show(each: watch)
            t.run(2, each: watch)
            XCTAssertEqual(dark > 0.5, dusk, "\(level)")
            lengths.append(frames)
        }
        XCTAssertGreaterThan(lengths[1], 0)
        XCTAssertGreaterThan(lengths[0], 2 * lengths[1])
    }

    func testSlowFramesOfASimulatorDoNotCalmTheMatch() {
        for counts in [true, false] {
            let memory = EffectMemory()
            memory.countsFrames = counts
            for _ in 0..<2 {
                for _ in 0..<40 { memory.frame(0.05, running: true) }
                memory.frame(0.05, running: false)
            }
            XCTAssertEqual(memory.isRough, counts)
        }
    }
}
