import ChessCore
import XCTest
@testable import AppCore

final class EffectSilverTests: XCTestCase {
    private static let ids: [AugmentID] = ["forwardMarch", "flankGuard", "sidestep", "crossover", "bountyHunter", "quickCastling", "reinforcements", "twinStep"]

    private func flip(_ square: Square) -> Square { Square(file: square.file, rank: 7 - square.rank)! }

    /// The demo board and cue of a card. `black` turns both round, so Black owns the card.
    private func scene(_ card: CardEffects, _ moment: EffectMoment, black: Bool = false, viewer: PlayerColor = .white) throws -> (EffectStage, EffectCue) {
        let position = try Position(fen: card.demo.fen), owner: PlayerColor = black ? .black : .white
        var stage = EffectStage(owner: owner, viewer: viewer, pieces: [], facts: EffectFacts()), cue = card.demo.cue(moment)
        for square in Square.all {
            guard let piece = position[square] else { continue }
            let at = stage.xz(black ? flip(square) : square)
            stage.pieces.append(EffectPiece(id: piece.id, kind: piece.kind, color: black ? (piece.color == .white ? .black : .white) : piece.color, x: at.x, z: at.y))
        }
        card.demo.facts(moment, &stage.facts)
        if black {
            cue.owner = .black
            (cue.from, cue.to, cue.otherAt) = (cue.from.map(flip), cue.to.map(flip), cue.otherAt.map(flip))
            cue.squares = cue.squares.map(flip)
            stage.facts.counters[.black] = stage.facts.counters[.white]
            stage.facts.usesLeft[.black] = stage.facts.usesLeft[.white]
            stage.facts.waiting[.black] = stage.facts.waiting[.white]
        }
        return (stage, cue)
    }

    private func card(_ id: AugmentID) throws -> CardEffects { try XCTUnwrap(EffectRegistry.cards[id]) }

    private func draw(_ id: AugmentID, _ moment: EffectMoment, _ t: Float, black: Bool = false, viewer: PlayerColor = .white) throws -> (EffectCanvas, EffectStage, EffectCue) {
        let effects = try card(id), (start, cue) = try scene(effects, moment, black: black, viewer: viewer)
        var canvas = EffectCanvas(), stage = start
        if moment == .owned { effects.owned?.draw(&canvas, stage, t) } else { try XCTUnwrap(effects.clips[moment]).pose(&canvas, &stage, cue, t) }
        return (canvas, stage, cue)
    }

    private func sum(_ batch: EffectBatch) -> Float {
        batch.copies.reduce(0) { total, copy in
            var sum = total + 2.5
            for (c, column) in [copy.basis.x, copy.basis.y, copy.basis.z, copy.at].enumerated() {
                for r in 0..<3 { sum += column[r] * (1 + Float(c * 4 + r) * 0.1) }
            }
            return sum
        }
    }

    func testMatchesTheApprovedPage() throws {
        var frames = 0
        for line in silverGolden.split(separator: "\n") {
            let parts = line.split(separator: "|", omittingEmptySubsequences: false), head = parts[0].split(separator: " ")
            let id = AugmentID(rawValue: String(head[0])), moment = EffectMoment(name: String(head[1])), t = try XCTUnwrap(Float(head[2])), black = head[3] == "1"
            let name = String(parts[0])
            let (canvas, stage, cue) = try draw(id, moment, t, black: black, viewer: black ? .black : .white)
            let moves = moment == .use || moment == .echo
            for text in parts[2].split(separator: ";") {
                let v = text.split(separator: " ").compactMap { Float($0) }
                let i = try XCTUnwrap(stage.pieces.firstIndex { abs($0.x0 - v[0]) + abs($0.z0 - v[1]) < 0.01 }, name)
                // The page shows both pawns of Twin Step at once; here each step has its own clip.
                if id == "twinStep", moves, i != stage.mover(cue) { continue }
                let p = stage.pieces[i]
                // Castling to the other side, King and Rook lean into their turn; the page leans one fixed way.
                let lean = id == "quickCastling" && black ? -p.rz : p.rz
                for (have, want) in zip([p.x, p.y, p.z, p.rx, lean, p.scale, p.scaleY, p.glow], v[2...]) { XCTAssertEqual(have, want, accuracy: 2e-3, "\(name) pose \(text)") }
            }
            frames += 1
            if id == "twinStep", moves { continue }
            var drawn = canvas.batches.filter { !$0.copies.isEmpty }
            // The marks under the pawns stay during the short Sidestep; the page drops them.
            if id == "sidestep", moment == .echo { drawn.removeAll { $0.mesh == .dash } }
            // The page's dew outline is a second pawn model; the kit has none, so three drops stand for it.
            if id == "sidestep", moment == .use { drawn.removeAll { $0.mesh == .ball } }
            let want = parts[1].split(separator: ";").map { $0.split(separator: " ") }
            XCTAssertEqual(drawn.map { "\($0.mesh.rawValue) \($0.copies.count)" }, want.map { "\($0[0]) \($0[1])" }, name)
            for (batch, w) in zip(drawn, want) {
                XCTAssertEqual(batch.style.alpha * batch.fade, try XCTUnwrap(Float(w[2])), accuracy: 2e-3, "\(name) \(w[0])")
                XCTAssertEqual(batch.style.add, try XCTUnwrap(Float(w[3])), accuracy: 1e-3, "\(name) \(w[0])")
                let total = try XCTUnwrap(Float(w[4]))
                XCTAssertEqual(sum(batch), total, accuracy: 0.02 + abs(total) * 1e-4, "\(name) \(w[0])")
            }
        }
        XCTAssertEqual(frames, 120)
    }

    /// Silver limits: small, quick, plain daylight.
    func testSilverLimits() throws {
        for id in Self.ids {
            let effects = try card(id)
            for (moment, clip) in effects.clips {
                var peak = [0, 0, 0, 0], surfaces = 0
                for step in 0...60 {
                    let canvas = try draw(id, moment, clip.length * Float(step) / 60).0
                    peak = zip(peak, [canvas.flyingCount, canvas.triangleCount, canvas.batches.filter { !$0.copies.isEmpty }.count, canvas.lights.count]).map(max)
                    surfaces = max(surfaces, EffectSurface.surfaces(of: canvas).count)
                    XCTAssertEqual([canvas.dusk, canvas.warm, canvas.push, canvas.shake], [0, 0, 0, 0], "\(id) \(moment.name)")
                }
                for (have, limit) in zip(peak, [24, 15_000, 12, 1]) { XCTAssertLessThanOrEqual(have, limit, "\(id.rawValue) \(moment.name) \(peak)") }
                print("PEAK \(id.rawValue) \(moment.name) \(clip.length) s, lands \(clip.lands ?? 0): flying \(peak[0]), triangles \(peak[1]), swarms \(peak[2]), surfaces \(surfaces), lights \(peak[3])")
                let limit: Float = moment == .pick ? 1 : moment == .echo ? 0.35 : moment == .extra("waiting") ? 0.8 : 0.7
                XCTAssertLessThanOrEqual(clip.length, limit, "\(id) \(moment.name)")
            }
        }
    }

    /// A Black card seen from White's seat is the same clip turned towards the viewer.
    func testBlackOwnerFromWhitesSeat() throws {
        let fixed: Set<EffectMesh> = [.arrow, .dash, .dot, .knot, .cross, .cup, .coin, .box]
        for id in Self.ids {
            let effects = try card(id)
            for (moment, length) in effects.clips.map({ ($0.key, $0.value.length) }) + [(.owned, 0)] {
                for step in 0...12 {
                    let t = length * Float(step) / 12, name = "\(id.rawValue) \(moment.name) \(t)"
                    let (a, near, _) = try draw(id, moment, t), (b, far, _) = try draw(id, moment, t, black: true)
                    XCTAssertEqual([near.forward, far.forward], [-1, 1])
                    for p in near.pieces where p.color == .white {
                        let q = try XCTUnwrap(far.pieces.first { $0.id == p.id })
                        XCTAssertEqual(p.show, q.show, name)
                        for (x, y) in [(p.x, q.x), (p.y, q.y), (p.z, -q.z), (p.rx, -q.rx), (p.rz, q.rz), (p.scaleY, q.scaleY)] { XCTAssertEqual(x, y, accuracy: 1e-4, name) }
                    }
                    func places(_ canvas: EffectCanvas) -> [(EffectMesh, SIMD3<Float>)] { canvas.batches.filter { fixed.contains($0.mesh) && $0.style != FxLook.earth }.flatMap { b in b.copies.map { (b.mesh, $0.at) } } }
                    let here = places(a), there = places(b)
                    XCTAssertEqual(here.count, there.count, name)
                    // Settings and coins sit on the owner's right hand, so they turn round instead of mirroring.
                    let turned = id == "bountyHunter"
                    for (mesh, at) in here where !(turned && mesh == .coin) {
                        XCTAssertTrue(there.contains { $0.0 == mesh && abs($0.1.x - (turned ? -at.x : at.x)) + abs($0.1.y - at.y) + abs($0.1.z + at.z) < 1e-3 }, "\(name) \(mesh)")
                    }
                }
            }
        }
    }

    /// Flank Guard and Quick Castling carry their pieces from start to landing, for both colours and both seats.
    func testCarryingMovesStartAndLand() throws {
        for (id, squares) in [("flankGuard", [("d1", "d6")]), ("quickCastling", [("f1", "g1"), ("h1", "f1")])] as [(AugmentID, [(String, String)])] {
            // Flank Guard has no short form: every jump is the full one.
            for moment in id == "flankGuard" ? [EffectMoment.use] : [.use, .echo] {
                let clip = try XCTUnwrap(try card(id).clips[moment]), lands = try XCTUnwrap(clip.lands)
                // An ordinary Rook move over two squares lands after 0.21 s; castling hops King and Rook in turn, about 0.5 s.
                XCTAssertLessThanOrEqual(lands, id == "flankGuard" ? 0.39 : 0.42)
                for black in [false, true] {
                    for viewer in [PlayerColor.white, .black] {
                        for (from, to) in squares {
                            let a = black ? flip(.named(from)) : .named(from), b = black ? flip(.named(to)) : .named(to)
                            for (t, square) in [(0, a), (lands, b), (clip.length, b)] {
                                let stage = try draw(id, moment, t, black: black, viewer: viewer).1, i = try XCTUnwrap(stage.index(at: a)), p = stage.pieces[i], want = stage.xz(square)
                                XCTAssertEqual(abs(p.x - want.x) + abs(p.y) + abs(p.z - want.y), 0, accuracy: 1e-3, "\(id) \(moment.name) \(from) \(t)")
                                XCTAssertTrue(p.show)
                            }
                        }
                    }
                }
            }
        }
        // The Rook clears the pawn it jumps, and only that pawn ducks.
        let half = try draw("flankGuard", .use, 0.195).1, rook = half.pieces[try XCTUnwrap(half.index(at: .named("d1")))], pawn = half.pieces[try XCTUnwrap(half.index(at: .named("d4")))]
        XCTAssertGreaterThan(rook.y, 0.25)
        XCTAssertLessThan(pawn.scaleY, 0.5)
        XCTAssertEqual(half.pieces.filter { $0.scaleY != 1 }.map(\.id), [pawn.id])
    }

    /// The long way: the King on e1 goes to c1, and the Rook on a1, not the one on h1, to d1.
    func testQuickCastlingToTheQueenside() throws {
        let effects = try card("quickCastling"), position = try Position(fen: "4k3/8/8/8/8/8/8/R3K2R w - - 0 1")
        var stage = EffectStage(owner: .white, viewer: .white, pieces: [], facts: EffectFacts()), canvas = EffectCanvas()
        for square in Square.all {
            guard let piece = position[square] else { continue }
            stage.pieces.append(EffectPiece(id: piece.id, kind: piece.kind, color: piece.color, x: stage.xz(square).x, z: stage.xz(square).y))
        }
        let clip = try XCTUnwrap(effects.clips[.use])
        clip.pose(&canvas, &stage, EffectCue("quickCastling", .use, owner: .white, step: 0, from: .named("e1"), to: .named("c1")), clip.length)
        for (from, to) in [("e1", "c1"), ("a1", "d1"), ("h1", "h1")] {
            XCTAssertEqual(stage.pieces[try XCTUnwrap(stage.index(at: .named(from)))].x, stage.xz(.named(to)).x, accuracy: 1e-4, from)
        }
    }

    func testReinforcementsMoments() throws {
        for black in [false, true] {
            let square = black ? flip(.named("e2")) : .named("e2")
            for (moment, hidden, up, end) in [(EffectMoment.pick, 0.1, 0.45, 1), (.extra("late"), 0.2, 0.392, 0.7)] as [(EffectMoment, Float, Float, Float)] {
                func pawn(_ t: Float) throws -> (EffectPiece, EffectStage) {
                    let stage = try draw("reinforcements", moment, t, black: black).1
                    return (stage.pieces[try XCTUnwrap(stage.index(at: square))], stage)
                }
                XCTAssertFalse(try pawn(0).0.show)
                XCTAssertFalse(try pawn(hidden).0.show)
                let (rising, open) = try pawn(up), (standing, closed) = try pawn(end)
                XCTAssertTrue(rising.show)
                XCTAssertLessThan(rising.scaleY, 1)
                XCTAssertEqual(open.openSquares, [square])
                XCTAssertTrue(standing.show && closed.openSquares.isEmpty)
                XCTAssertEqual(abs(standing.y) + abs(standing.scaleY - 1) + abs(standing.rz), 0, accuracy: 1e-3)
            }
            // Waiting: a sprout on the owner's own side of the frame, and no piece moves.
            let (canvas, stage, _) = try draw("reinforcements", .extra("waiting"), 0.8, black: black), (rest, _) = try scene(try card("reinforcements"), .extra("waiting"), black: black)
            XCTAssertEqual(stage.pieces, rest.pieces)
            let leaves = try XCTUnwrap(canvas.batches.first { $0.mesh == .petal })
            XCTAssertEqual(leaves.copies.map(\.at.z), Array(repeating: black ? -0.511 : 0.511, count: 4))
            // It then stands exactly where the clip leaves it, until the pawn has come.
            let owned = try draw("reinforcements", .owned, 0, black: black).0
            XCTAssertEqual(owned.batches.first { $0.mesh == .petal }?.copies, leaves.copies)
            var gone = rest, empty = EffectCanvas()
            gone.facts.waiting = [:]
            try card("reinforcements").owned?.draw(&empty, gone, 0)
            XCTAssertTrue(empty.batches.isEmpty)
        }
    }

    func testTwinStepBothSteps() throws {
        let clip = try XCTUnwrap(try card("twinStep").clips[.use]), lands = try XCTUnwrap(clip.lands)
        for (moment, from, to, other) in [(EffectMoment.use, "e2", "e4", "d2"), (.extra("second"), "d2", "d4", "e2")] {
            for (t, square) in [(0, from), (lands, to), (clip.length, to)] as [(Float, String)] {
                let stage = try draw("twinStep", moment, t).1, p = stage.pieces[try XCTUnwrap(stage.index(at: .named(from)))]
                XCTAssertEqual(abs(p.x - stage.xz(.named(square)).x) + abs(p.z - stage.xz(.named(square)).y) + abs(p.y), 0, accuracy: 1e-3, "\(from) \(t)")
                let still = stage.pieces[try XCTUnwrap(stage.index(at: .named(other)))]
                XCTAssertEqual([still.x, still.z], [still.x0, still.z0])
            }
        }
        // The first ribbon is still tight when the second step takes it over.
        func ribbon(_ moment: EffectMoment, _ t: Float) throws -> Int { try draw("twinStep", moment, t).0.batches.filter { $0.mesh == .strip && $0.style.kind == .solid }.reduce(0) { $0 + $1.copies.count } }
        XCTAssertEqual([try ribbon(.use, 0.24), try ribbon(.extra("second"), 0), try ribbon(.extra("second"), 0.4)], [12, 12, 0])
        // A cue without the other pawn's square still works.
        var (stage, cue) = try scene(try card("twinStep"), .use), canvas = EffectCanvas()
        cue.squares = []
        clip.pose(&canvas, &stage, cue, 0.2)
        XCTAssertFalse(canvas.batches.isEmpty)
    }

    func testBountyCounter() throws {
        func coins(_ value: Int, _ t: Float) throws -> Int {
            var (stage, cue) = try scene(try card("bountyHunter"), .use), canvas = EffectCanvas()
            cue.progress = HUDProgress(value: value, goal: 2)
            try XCTUnwrap(try card("bountyHunter").clips[.use]).pose(&canvas, &stage, cue, t)
            return canvas.batches.filter { $0.mesh == .coin }.reduce(0) { $0 + $1.copies.count }
        }
        XCTAssertEqual([try coins(1, 0.05), try coins(1, 0.3), try coins(1, 0.7)], [0, 1, 1])
        XCTAssertEqual([try coins(2, 0.05), try coins(2, 0.3), try coins(2, 0.7)], [1, 2, 2])
        for value in 0...2 {
            var (stage, _) = try scene(try card("bountyHunter"), .owned), canvas = EffectCanvas()
            stage.facts.counters[.white] = ["bountyHunter": HUDProgress(value: value, goal: 2)]
            try card("bountyHunter").owned?.draw(&canvas, stage, 0)
            XCTAssertEqual(canvas.batches.first { $0.mesh == .coin }?.copies.count ?? 0, value)
        }
    }

    /// Marks that say "ready" go once the card is used.
    func testUsedCardsLoseTheirMarks() throws {
        for id in ["quickCastling", "twinStep"] as [AugmentID] {
            for (left, shown) in [(1, true), (0, false)] {
                var (stage, _) = try scene(try card(id), .owned), canvas = EffectCanvas()
                stage.facts.usesLeft[.white] = [id: left]
                try card(id).owned?.draw(&canvas, stage, 0)
                XCTAssertEqual(!canvas.batches.isEmpty, shown, id.rawValue)
            }
        }
    }
}
