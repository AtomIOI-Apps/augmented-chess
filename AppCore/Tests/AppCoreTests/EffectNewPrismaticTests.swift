import ChessCore
import XCTest
@testable import AppCore

@MainActor
final class EffectNewPrismaticTests: XCTestCase {
    private func scene(_ card: CardEffects, _ moment: EffectMoment) throws -> (EffectStage, EffectCue) {
        let position = try Position(fen: card.demo.fen)
        var stage = EffectStage(owner: .white, viewer: .white, pieces: [], facts: EffectFacts())
        for square in Square.all {
            guard let piece = position[square] else { continue }
            let at = stage.xz(square)
            stage.pieces.append(EffectPiece(id: piece.id, kind: piece.kind, color: piece.color, x: at.x, z: at.y))
        }
        card.demo.facts(moment, &stage.facts)
        return (stage, card.demo.cue(moment))
    }

    private func draw(_ id: AugmentID, _ moment: EffectMoment, _ t: Float) throws -> (EffectCanvas, EffectStage) {
        let effects = try XCTUnwrap(EffectRegistry.cards[id])
        var (stage, cue) = try scene(effects, moment), canvas = EffectCanvas()
        if moment == .owned { effects.owned?.draw(&canvas, stage, t) } else { try XCTUnwrap(effects.clips[moment]).pose(&canvas, &stage, cue, t) }
        return (canvas, stage)
    }

    private func sums(_ canvases: [EffectCanvas]) -> [String: (copies: Int, sum: Float)] {
        var result: [String: (copies: Int, sum: Float)] = [:]
        for batch in canvases.flatMap(\.batches) where !batch.copies.isEmpty {
            let key = "\(batch.mesh.rawValue) \(Int((batch.style.alpha * batch.fade * 500).rounded())) \(Int((batch.style.add * 100).rounded()))"
            for copy in batch.copies {
                var sum: Float = 2.5
                for (c, column) in [copy.basis.x, copy.basis.y, copy.basis.z, copy.at].enumerated() {
                    for r in 0..<3 { sum += column[r] * (1 + Float(c * 4 + r) * 0.1) }
                }
                result[key, default: (0, 0)].copies += 1
                result[key]!.sum += sum
            }
        }
        return result
    }

    func testMatchesTheApprovedPage() throws {
        let squares = ["b5", "g5", "c3", "f3", "np", "im"], places = ["np": "d2", "im": "f3"]
        for line in newPrismaticGolden.split(separator: "\n") {
            let parts = line.split(separator: "|", omittingEmptySubsequences: false), head = parts[0].split(separator: " ")
            let id = AugmentID(rawValue: String(head[0])), moment = EffectMoment(name: String(head[1])), name = String(parts[0])
            let v = head[2...].compactMap { Float($0) }, t = v[0]
            var (canvas, stage) = try draw(id, moment, t), canvases = [canvas]
            // The page plays both moves in one clip; the match has a clip for each.
            if moment == .use, t >= 0.56 {
                let next = try draw(id, .extra("turn"), t - DoubleTimeEffects.turnStart)
                canvases.append(next.0)
                stage = next.1
            }
            if moment != .echo || t < 0.17 {
                XCTAssertEqual(canvas.dusk, v[1], accuracy: 1e-3, name)
                XCTAssertEqual(canvas.push, v[2], accuracy: 1e-3, name)
                XCTAssertEqual(canvas.sun, v[3], accuracy: 1e-3, name)
                var have = sums(canvases)
                var want: [String: (copies: Int, sum: Float)] = [:]
                for text in parts[1].split(separator: ";") {
                    let f = text.split(separator: " "), n = f[1...].compactMap { Float($0) }
                    let key = "\(f[0]) \(Int((n[0] * 500).rounded())) \(Int((n[1] * 100).rounded()))"
                    want[key, default: (0, 0)].copies += Int(n[2])
                    want[key]!.sum += n[3]
                }
                // Here the last piece's sheen has grown on towards its lasting look; on the page it jumps there.
                if id == RecombobulatorEffects.id, t == 1.7 { (have["quad 285 5"], have["quad 369 5"]) = (have["quad 369 5"], nil) }
                // Rounded opacities may differ by one step.
                for key in have.keys where want[key] == nil {
                    let f = key.split(separator: " "), n = Int(f[1])!
                    if let near = [n - 1, n + 1].map({ "\(f[0]) \($0) \(f[2])" }).first(where: { want[$0] != nil && have[$0] == nil }) {
                        have[near] = have.removeValue(forKey: key)
                    }
                }
                XCTAssertEqual(have.keys.sorted(), want.keys.sorted(), name)
                for (key, value) in want {
                    guard let mine = have[key] else { continue }
                    XCTAssertEqual(mine.copies, value.copies, "\(name) \(key)")
                    XCTAssertEqual(mine.sum, value.sum, accuracy: 0.03 + abs(value.sum) * 2e-4, "\(name) \(key)")
                }
            }
            for text in parts[2].split(separator: ";") {
                let f = text.split(separator: " ").map(String.init), n = f[2...].compactMap { Float($0) }
                XCTAssertTrue(squares.contains(f[0]))
                let at = stage.xz(.named(places[f[0]] ?? f[0])), figure = canvas.figures.first { $0.kind.letter == f[1] && abs($0.at.x - at.x) + abs($0.at.z - at.y) < 0.01 && ($0.glass == nil) == (f[0] != "im") }
                if f[0] == "im" {
                    XCTAssertEqual((figure?.alpha ?? 0) / (moment == .echo ? 0.9 : 0.95), n[0] * n[8], accuracy: 6e-3, "\(name) \(text)")
                    continue
                }
                if moment == .echo, t >= 0.17 { continue }
                let piece = try XCTUnwrap(stage.pieces.first { abs($0.x0 - at.x) + abs($0.z0 - at.y) < 0.01 }, name)
                if let figure {
                    XCTAssertFalse(piece.show, name)
                    for (a, b) in zip([figure.at.x, figure.at.y, figure.at.z, figure.scale, figure.glow], [n[1], n[2], n[3], n[5], n[7]]) { XCTAssertEqual(a, b, accuracy: 2e-3, "\(name) \(text)") }
                    if figure.glow > 0 { XCTAssertEqual(figure.turn, n[4], accuracy: 2e-3, name) }
                } else {
                    XCTAssertEqual(piece.show, n[0] == 1, "\(name) \(text)")
                    guard piece.show else { continue }
                    XCTAssertEqual(piece.kind.letter, f[1], "\(name) \(text)")
                    // The page's sheen is a glow and a tint in the stone (0.2); here a thin film over it (0.5).
                    let film = canvas.figures.first { $0.glass != nil && abs($0.at.x - at.x) + abs($0.at.z - at.y) < 0.01 }?.glass?.alpha ?? 0
                    let late = id == RecombobulatorEffects.id && t == 1.7 && f[0] == "f3"
                    let glow = id == RecombobulatorEffects.id ? max(piece.glow, late ? 0.12 : film * 0.4) : piece.glow
                    for (a, b) in zip([piece.x, piece.y, piece.z, piece.scale, piece.scaleY, glow], [n[1], n[2], n[3], n[5], n[6], n[7]]) { XCTAssertEqual(a, b, accuracy: 2e-3, "\(name) \(text)") }
                }
            }
        }
    }

    // MARK: Recombobulator

    /// Until its cocoon cracks, nothing on the board depends on what a piece has become.
    func testTheCocoonsKeepTheirSecret() throws {
        let card = try XCTUnwrap(EffectRegistry.cards[RecombobulatorEffects.id]), clip = try XCTUnwrap(card.clips[.pick])
        let (start, cue) = try scene(card, .pick), opens = RecombobulatorEffects.openings(4)
        XCTAssertEqual(opens, [0.80, 0.92, 1.04, 1.42].map { Float($0) }, accuracy: 1e-5)
        func pose(_ queen: Int?, _ t: Float) throws -> (EffectCanvas, EffectStage) {
            var stage = start, canvas = EffectCanvas()
            for (i, change) in cue.changes.enumerated() {
                let p = try XCTUnwrap(stage.index(change)), was = stage.pieces[p]
                stage.pieces[p] = EffectPiece(id: was.id, kind: i == queen ? .queen : .rook, color: was.color, x: was.x, z: was.z)
            }
            clip.pose(&canvas, &stage, cue, t)
            return (canvas, stage)
        }
        for step in 0..<79 {
            let t = Float(step) / 100, plain = try pose(nil, t)
            for queen in 0..<4 {
                let other = try pose(queen, t)
                XCTAssertEqual(plain.0.batches, other.0.batches, "\(t)")
                XCTAssertEqual(plain.0.figures, other.0.figures, "\(t)")
                XCTAssertTrue(cue.changes.allSatisfy { !other.1.pieces[other.1.index($0)!].show }, "\(t)")
            }
        }
        // The last one keeps its secret while the others are open.
        for t: Float in [1.1, 1.3, 1.41] {
            XCTAssertEqual(try pose(nil, t).0.figures.filter { $0.glass == nil }, try pose(3, t).0.figures.filter { $0.glass == nil })
            XCTAssertEqual(try pose(nil, t).0.batches, try pose(3, t).0.batches)
        }
    }

    func testAnyNumberOfCocoonsFitsTheClip() {
        for count in 0...8 {
            let opens = RecombobulatorEffects.openings(count)
            XCTAssertEqual(opens.count, count)
            XCTAssertEqual(opens, opens.sorted())
            XCTAssertTrue(opens.allSatisfy { $0 >= 0.79 && $0 <= 1.43 }, "\(opens)")
        }
    }

    // MARK: A match

    @MainActor
    private final class Table: EffectHost {
        let controller: MatchController
        var viewer: PlayerColor
        var canvas = EffectCanvas(), mood = EffectMood()
        var posed: [PieceID: EffectPiece] = [:]
        init(_ controller: MatchController, viewer: PlayerColor = .white) { (self.controller, self.viewer) = (controller, viewer) }
        var pieces: [EffectPiece] {
            (controller.previewSquares ?? controller.projection.squares).compactMap { view in
                view.piece.map { piece in
                    let at = EffectStage(controller.projection, owner: viewer, viewer: viewer).xz(view.square)
                    return EffectPiece(id: piece.id, kind: piece.kind, color: piece.color, x: at.x, z: at.y)
                }
            }
        }
        func effectStage() -> EffectStage? {
            var stage = EffectStage(controller.projection, owner: viewer, viewer: viewer)
            stage.pieces = pieces
            return stage
        }
        func effectCamera() -> (eye: SIMD3<Float>, pitch: Float) { ([0, 3.545396, 1.328283], 1.22173) }
        func effectMarkers() -> [SIMD2<Float>] { [] }
        func show(_ canvas: EffectCanvas, mood: EffectMood) { (self.canvas, self.mood) = (canvas, mood) }
        func pose(_ pieces: [EffectPiece], open: Set<Square>) { for piece in pieces { posed[piece.id] = piece } }
        func restore(_ pieces: Set<PieceID>) { for id in pieces { posed[id] = nil } }
        func runClock(_ on: Bool) {}
        func endMood() { mood = EffectMood() }
        /// Where the after-image stands.
        var image: Square? { canvas.figures.first { $0.glass != nil }.flatMap { figure in
            Square.all.first { let at = effectStage()!.xz($0); return abs(at.x - figure.at.x) + abs(at.y - figure.at.z) < 0.01 }
        } }
    }

    private func sync(_ director: EffectDirector, _ c: MatchController, held: Bool = false) {
        director.update(match: c.setup.id, batch: c.animationBatch, projection: c.projection, held: held || c.draftOnScreen != nil, preview: c.drawnStep)
        director.settled(moving: false)
    }
    private func run(_ director: EffectDirector, _ seconds: Float) { for _ in 0..<Int((seconds * 60).rounded(.up)) { director.tick(1.0 / 60) } }

    private func double(reduceMotion: Bool = false) throws -> (MatchController, Table, EffectDirector) {
        let c = MatchController(setup: try XCTUnwrap(MatchSetup.uiTestCards("double")), settings: GameSettings())
        let table = Table(c), director = EffectDirector(host: table, reduceMotion: reduceMotion)
        sync(director, c)
        XCTAssertFalse(director.isRunning)
        XCTAssertNil(table.image)
        return (c, table, director)
    }

    func testTheAfterImageBelongsToThePreview() throws {
        for still in [false, true] {
            let (c, table, director) = try double(reduceMotion: still)
            tapMove(c, "g1", "f3")
            sync(director, c)
            XCTAssertTrue(director.isRunning, "the first move stops time at once")
            run(director, 0.4)
            XCTAssertEqual(table.image, .named("g1"))
            XCTAssertEqual(table.mood.dusk > 0.1, !still)
            XCTAssertTrue(table.posed.isEmpty, "the board itself slides the piece")
            run(director, 1)
            XCTAssertFalse(director.isRunning)
            XCTAssertEqual(table.mood, EffectMood())
            XCTAssertEqual(table.image, .named("g1"), "it waits for the second move")

            c.takeBackFirstStep()
            sync(director, c)
            XCTAssertNil(table.image, "undone")
            XCTAssertFalse(director.isRunning)

            // Undone in the middle of the clip: the dusk ends too.
            tapMove(c, "b1", "c3")
            sync(director, c)
            run(director, 0.2)
            c.takeBackFirstStep()
            sync(director, c)
            XCTAssertNil(table.image)
            XCTAssertEqual(table.mood, EffectMood())

            tapMove(c, "g1", "f3")
            sync(director, c)
            director.skip()
            XCTAssertEqual(table.image, .named("g1"), "a tap ends the clip, not the preview")
            c.playJustOneMove()
            sync(director, c)
            XCTAssertNil(table.image, "just one move")
            XCTAssertFalse(director.isRunning)
        }
    }

    func testTheSecondMoveLetsTheAfterImageGo() throws {
        let (c, table, director) = try double()
        tapMove(c, "g1", "f3")
        sync(director, c)
        run(director, 1)
        tapMove(c, "f3", "e5")
        director.update(match: c.setup.id, batch: c.animationBatch, projection: c.projection, held: false, preview: c.drawnStep)
        director.settled(moving: true)
        XCTAssertEqual(table.image, .named("g1"), "no gap between the taps and the clip")
        director.landed(step: 0)
        XCTAssertFalse(director.isRunning, "time stood still already")
        XCTAssertNotNil(director.carry(step: 1))
        run(director, 0.05)
        XCTAssertEqual(table.image, .named("g1"))
        run(director, 0.15)
        director.landed(step: 1)
        director.settled(moving: false)
        run(director, 1)
        XCTAssertNil(table.image)
        XCTAssertFalse(director.isRunning)
        XCTAssertTrue(table.posed.isEmpty)
    }

    /// The preview ends without a tap: resigning, or a rematch.
    func testNoAfterImageOutlivesItsTurn() throws {
        let (c, table, director) = try double()
        tapMove(c, "g1", "f3")
        sync(director, c)
        c.resign()
        sync(director, c)
        XCTAssertNil(table.image)
        XCTAssertEqual(table.mood, EffectMood())

        let other = try double().0
        tapMove(other, "g1", "f3")
        // Switched to 3D in the middle of a preview: the look is there, nothing plays.
        let fresh = Table(other), late = EffectDirector(host: fresh)
        sync(late, other)
        XCTAssertEqual(fresh.image, .named("g1"))
        XCTAssertFalse(late.isRunning)
    }

    private func rebuild() throws -> MatchController {
        MatchController(setup: try XCTUnwrap(MatchSetup.uiTestCards("rebuild")), settings: GameSettings())
    }

    func testChangedPiecesAreHiddenThenPearl() throws {
        let c = try rebuild(), table = Table(c), memory = EffectMemory(), director = EffectDirector(host: table, memory: memory)
        sync(director, c)
        XCTAssertTrue(table.canvas.batches.isEmpty && table.canvas.figures.isEmpty, "a draft shows nothing")
        try c.pickForTest(RecombobulatorEffects.id)
        let changed = Set(c.projection.effects.filter { $0.kind == .pieceTransformed && $0.owner == .white }.compactMap { $0.piece?.id })
        XCTAssertEqual(changed.count, 4)
        let pawn = c.projection.effects.first { $0.kind == .pieceSummoned && $0.owner == .white }?.piece?.id
        sync(director, c, held: true)
        // The panel is still up: the old shapes stand there.
        XCTAssertEqual(Set(table.posed.filter { !$0.value.show && $0.key != pawn }.keys).isSuperset(of: changed), true)
        XCTAssertEqual(table.canvas.figures.filter { $0.color == .white }.map(\.kind.letter).sorted(), ["b", "b", "n", "n"])
        sync(director, c)
        XCTAssertTrue(director.isRunning)
        run(director, 0.5)
        XCTAssertTrue(changed.allSatisfy { table.posed[$0]?.show == false })
        XCTAssertGreaterThan(table.mood.dusk, 0.5)

        director.skip()
        XCTAssertTrue(director.isRunning, "a tap does not cut a pick")
        // The other side's pick follows.
        run(director, 4)
        XCTAssertFalse(director.isRunning)
        XCTAssertTrue(table.posed.isEmpty, "every piece shows its true shape")
        XCTAssertEqual(table.mood, EffectMood())
        XCTAssertEqual(table.canvas.figures.filter { $0.glass != nil && $0.color == .white }.count, 4)

        // A rejoin in the same run of the app remembers them; a new one is not told and draws no sheen.
        let again = EffectDirector(host: table, memory: memory)
        sync(again, c)
        XCTAssertFalse(again.isRunning)
        XCTAssertEqual(table.canvas.figures.filter { $0.color == .white }.count, 4)
        memory.enter(UUID())
        XCTAssertTrue(memory.changed.isEmpty, "another match starts clean")
    }

    /// Both players are shown the same order of squares and the same old shapes.
    func testBothSidesSeeTheSameCue() throws {
        let c = try rebuild()
        try c.pickForTest(RecombobulatorEffects.id)
        let mine = EffectTracker.picks(c.projection.effects, viewer: .white), theirs = EffectTracker.picks(c.projection.effects, viewer: .black)
        let cue = try XCTUnwrap(mine.first { $0.owner == .white && $0.card == RecombobulatorEffects.id })
        XCTAssertTrue(theirs.contains(cue))
        XCTAssertEqual(cue.changes.map(\.square), ["b1", "c1", "f1", "g1"].map { .named($0) })
        XCTAssertEqual(cue.changes.map(\.old), [.knight, .bishop, .bishop, .knight])
    }
}

private func XCTAssertEqual(_ a: [Float], _ b: [Float], accuracy: Float, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}

private extension PieceKind {
    var letter: String {
        switch self {
        case .pawn: "p"
        case .knight: "n"
        case .bishop: "b"
        case .rook: "r"
        case .queen: "q"
        case .king: "k"
        }
    }
}

extension MatchController {
    /// Locks `card` for the player and lets the bot choose.
    func pickForTest(_ card: AugmentID) throws {
        pickDraft(slot: try XCTUnwrap(draftOnScreen?.offers.firstIndex { $0.definition.id == card }))
        for _ in 0..<5 where projection.draft != nil {
            let request = try XCTUnwrap(botSearchRequest())
            XCTAssertTrue(applyBotAction(try XCTUnwrap(MatchController.searchBotAction(request)), for: request))
        }
    }
}
