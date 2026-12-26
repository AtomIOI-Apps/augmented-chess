import ChessCore
import XCTest
@testable import AppCore

/// Phantom Cavalry, Heir Apparent, Necromancer's Toll and Vanguard Swap: real turns of the engine, played
/// through the director on a table that behaves like the 3D board.
@MainActor
final class EffectNewGoldTests: XCTestCase {
    @MainActor
    final class Table: EffectHost {
        let match = UUID(), engine = ChessEngine(), viewer: PlayerColor
        let c: MatchController
        lazy var director = EffectDirector(host: self)
        var projection: MatchProjection
        /// Where the board has every piece, and what a clip has made of some of them.
        var spots: [PieceID: SIMD2<Float>] = [:]
        /// A promoted Pawn stays a Pawn until its move is done, as on the board.
        var kinds: [PieceID: PieceKind] = [:]
        var posed: [PieceID: EffectPiece] = [:]
        var open: Set<Square> = []
        var raised: [Square: Float] = [:]
        func raise(_ tiles: [Square: Float]) { raised = tiles }
        var canvas = EffectCanvas(), clockRuns = false
        private var previewed: Move?
        private var known: [PieceID: EffectPiece] = [:]

        init(_ fen: String, _ cards: [AugmentID], viewer: PlayerColor, prepare: (inout MatchState, PlayerColor) -> Void = { _, _ in }) {
            c = duel(fen: fen)
            self.viewer = viewer
            let owner = c.state.sideToMove
            c.state[player: owner].augments = cards.map { OwnedAugment(id: $0, stage: 0) }
            prepare(&c.state, owner)
            projection = engine.projection(c.state, viewer: viewer)
            place()
        }
        init(_ controller: MatchController, viewer: PlayerColor) {
            (c, self.viewer) = (controller, viewer)
            projection = engine.projection(c.state, viewer: viewer)
            place()
        }
        /// Starts as a first look at a running match.
        func start() { update(held: false); director.settled(moving: false) }
        func update(held: Bool = false) {
            projection = engine.projection(c.state, viewer: viewer)
            director.update(match: match, batch: c.animationBatch, projection: projection, held: held, preview: c.drawnStep)
            if let step = c.drawnStep { previewed = step.move } else if c.animationBatch.events.first?.move != previewed { previewed = nil }
        }
        /// The board puts every piece on its square.
        func place() {
            var rest = EffectStage(projection, owner: viewer, viewer: viewer)
            if let drawn = c.previewSquares {
                rest.pieces = drawn.compactMap { view in
                    let at = rest.xz(view.square)
                    return view.piece.map { EffectPiece(id: $0.id, kind: $0.kind, color: $0.color, x: at.x, z: at.y) }
                }
            }
            spots = Dictionary(uniqueKeysWithValues: rest.pieces.map { ($0.id, [$0.x, $0.z]) })
            kinds = Dictionary(uniqueKeysWithValues: rest.pieces.map { ($0.id, $0.kind) })
        }

        /// The last turn as `ChessBoard3DView` shows it. `each` looks at every frame.
        func show(held: Bool = false, each: () -> Void = {}) {
            update(held: held)
            let events = c.animationBatch.events
            guard !events.isEmpty else {
                place()
                director.settled(moving: false)
                return each()
            }
            director.settled(moving: true)
            for (step, event) in events.enumerated() {
                if step == 0, events.count == 2, event.move == previewed {
                    director.landed(step: 0)
                    continue
                }
                run(director.carry(step: step) ?? 0.28, each: each)
                let to = EffectStage(projection, owner: viewer, viewer: viewer).xz(event.landedOn)
                spots[event.pieceID] = [to.x, to.y]
                director.landed(step: step)
                if !event.shieldAbsorbed, let id = event.captured?.id { spots[id] = nil }
                run(0.09, each: each)
            }
            place()
            update(held: held)
            director.settled(moving: false)
            each()
        }
        func run(_ seconds: Float, each: () -> Void = {}) {
            for _ in 0..<Int((seconds * 60).rounded(.up)) { director.tick(1.0 / 60); each() }
        }

        func effectStage() -> EffectStage? {
            var stage = EffectStage(projection, owner: viewer, viewer: viewer)
            // As on the board: a piece that has just been lost stands there until its move is done.
            for piece in stage.pieces { known[piece.id] = piece }
            // As on the board: a piece that a clip moves is where the last frame has put it.
            stage.pieces = spots.compactMap { id, spot in
                let at = posed[id].map { $0.at } ?? [spot.x, 0, spot.y]
                return known[id].map { EffectPiece(id: id, kind: kinds[id] ?? $0.kind, color: $0.color, x: at.x, z: at.z, y: at.y) }
            }
                .sorted { ($0.z0, $0.x0) < ($1.z0, $1.x0) }
            return stage
        }
        func effectCamera() -> (eye: SIMD3<Float>, pitch: Float) { ([0, 3.545396, 1.328283], 1.22173) }
        func effectMarkers() -> [SIMD2<Float>] { [] }
        var mood = EffectMood()
        func show(_ canvas: EffectCanvas, mood: EffectMood) { (self.canvas, self.mood) = (canvas, mood) }
        func pose(_ pieces: [EffectPiece], open: Set<Square>) {
            for piece in pieces { posed[piece.id] = piece }
            self.open = open
        }
        func restore(_ pieces: Set<PieceID>) { for id in pieces { posed[id] = nil } }
        func runClock(_ on: Bool) { clockRuns = on }
        func endMood() {}

        func count(_ mesh: EffectMesh) -> Int { canvas.batches.filter { $0.mesh == mesh }.reduce(0) { $0 + $1.copies.count } }
        func places(_ mesh: EffectMesh) -> [SIMD3<Float>] { canvas.batches.filter { $0.mesh == mesh }.flatMap(\.copies).map(\.at) }
        /// Seeds or dots that glow.
        func lit(_ mesh: EffectMesh) -> Int {
            canvas.batches.filter { $0.mesh == mesh && $0.style.emissive.x > 0.01 }.reduce(0) { $0 + $1.copies.count }
        }
        func xz(_ square: String) -> SIMD2<Float> { EffectStage(projection, owner: viewer, viewer: viewer).xz(.named(square)) }
        func id(_ square: String) -> PieceID? { c.state.position[.named(square)]?.id }
        /// Where a piece is seen.
        func seen(_ id: PieceID) -> SIMD2<Float>? { posed[id].map { [$0.x, $0.z] } ?? spots[id] }
    }

    private func assertAtRest(_ t: Table, _ name: String, line: UInt = #line) {
        XCTAssertFalse(t.director.isRunning, name, line: line)
        XCTAssertTrue(t.posed.isEmpty, "\(name) keeps a piece", line: line)
        XCTAssertTrue(t.open.isEmpty, "\(name) keeps a square open", line: line)
        for square in Square.all {
            guard let piece = t.c.state.position[square] else { continue }
            XCTAssertEqual(t.seen(piece.id), t.xz(square.name), "\(name): \(square)", line: line)
        }
    }

    /// The square as White or, turned over, as Black plays it.
    private func flip(_ square: String) -> String { "\(square.first!)\(9 - Int(String(square.last!))!)" }
    private func flipped(_ fen: String) -> String {
        let rows = fen.split(separator: " ")[0].split(separator: "/").reversed().map { row in
            String(row.map { $0.isUppercase ? Character($0.lowercased()) : Character($0.uppercased()) })
        }
        return rows.joined(separator: "/") + " b - - 0 1"
    }
    /// Both owners, both seats.
    private func everySeat(_ body: (PlayerColor, (String) -> String, (String) -> String, String) throws -> Void) rethrows {
        for owner in PlayerColor.allCases {
            for viewer in PlayerColor.allCases {
                let white = owner == .white
                try body(viewer, { white ? $0 : self.flip($0) }, { white ? $0 + " w - - 0 1" : self.flipped($0) }, "\(owner), seen by \(viewer)")
            }
        }
    }

    // MARK: Phantom Cavalry

    func testTheHorseOfMistIsTheEnginesGhost() throws {
        try everySeat { viewer, sq, fen, name in
            let t = Table(fen("4k3/p7/8/8/8/2N5/7P/4K3"), [PhantomCavalry.id], viewer: viewer)
            t.start()
            XCTAssertEqual(t.count(.knight), 0, name)
            tapMove(t.c, sq("c3"), sq("d5"))
            t.show()
            t.run(1)
            assertAtRest(t, name)
            let horse = try XCTUnwrap(t.places(.knight).first, name), at = t.xz(sq("c3"))
            XCTAssertEqual(t.count(.knight), 1, name)
            XCTAssertLessThan(abs(horse.x - at.x) + abs(horse.z - at.y), 0.01, name)
            // One turn of the other side, then the engine takes it away.
            tapMove(t.c, sq("a7"), sq("a6"))
            XCTAssertTrue(t.c.state.lastEffects.contains { $0.kind == .ghostExpired }, name)
            var most = 0
            t.show { most = max(most, t.count(.knight)) }
            t.run(0.1) { most = max(most, t.count(.knight)) }
            XCTAssertEqual(most, 1, "\(name): one horse until it blows away")
            t.run(1)
            XCTAssertEqual(t.count(.knight), 0, name)
            assertAtRest(t, name)
        }
    }

    func testASecondGhostIsShort() {
        let t = Table("4k3/p7/8/8/8/2N5/7P/4K3 w - - 0 1", [PhantomCavalry.id], viewer: .white)
        t.start()
        var lengths: [Int] = []
        for (from, to) in [("c3", "d5"), ("a7", "a6"), ("d5", "c3")] {
            tapMove(t.c, from, to)
            var frames = 0
            t.show { frames += t.director.isRunning ? 1 : 0 }
            t.run(2) { frames += t.director.isRunning ? 1 : 0 }
            lengths.append(frames)
        }
        XCTAssertGreaterThan(lengths[0], 45)
        XCTAssertLessThan(lengths[2], 25, "the second time is only an echo")
        XCTAssertEqual(t.count(.knight), 1)
    }

    // MARK: Heir Apparent

    private func heirs(_ squares: [String]) -> (inout MatchState, PlayerColor) -> Void {
        { state, owner in for square in squares { state.markHeir(.named(square), owner: owner, source: HeirApparent.id) } }
    }

    func testTheCrownRidesOnItsPawn() {
        everySeat { viewer, sq, fen, name in
            let t = Table(fen("4k3/p7/8/8/8/8/2P4P/4K3"), [HeirApparent.id], viewer: viewer, prepare: heirs([sq("c2"), sq("h2")]))
            t.start()
            XCTAssertEqual(t.count(.crown), 2, name)
            let id = t.id(sq("c2"))!
            // The board carries the Pawn away before a move is sent (a preview): the crown stays on it.
            for step in 0...10 {
                t.spots[id] = t.xz(sq("c2")) + (t.xz(sq("c4")) - t.xz(sq("c2"))) * (Float(step) / 10)
                t.director.drawFrame()
                XCTAssertTrue(t.places(.crown).contains { abs($0.x - t.spots[id]!.x) < 0.01 && abs($0.z - t.spots[id]!.y) < 0.01 }, name)
            }
            t.place()
            tapMove(t.c, sq("c2"), sq("c4"))
            t.show { XCTAssertEqual(t.count(.crown), 2, name) }
            XCTAssertFalse(t.director.isRunning, "an ordinary move plays nothing")
            assertAtRest(t, name)
        }
    }

    func testAnHeirRisesAndItsCrownIsGone() throws {
        everySeat { viewer, sq, fen, name in
            let t = Table(fen("4k3/7p/8/2P5/8/8/7P/4K3"), [HeirApparent.id], viewer: viewer, prepare: heirs([sq("c5"), sq("h2")]))
            t.start()
            tapMove(t.c, sq("c5"), sq("c6"))
            XCTAssertEqual(t.c.animationBatch.events.first?.move.promotion, .queen, name)
            t.update()
            t.director.settled(moving: true)
            XCTAssertEqual(t.count(.crown), 2, "\(name): the crown waits for its clip")
            t.show()
            XCTAssertNotNil(t.director.promotes, name)
            t.run(2)
            XCTAssertEqual(t.count(.crown), 1, name)
            assertAtRest(t, name)
        }
    }

    func testTheCrownOfATakenHeirRollsOff() {
        everySeat { viewer, sq, fen, name in
            let t = Table(fen("4k3/8/8/3p4/8/8/2P4P/4K3"), [HeirApparent.id], viewer: viewer, prepare: heirs([sq("c2"), sq("h2")]))
            t.start()
            tapMove(t.c, sq("c2"), sq("c4"))
            t.show()
            tapMove(t.c, sq("d5"), sq("c4"))
            XCTAssertNotNil(t.c.animationBatch.events.first?.captured, name)
            var least = 9, played = false
            t.show {
                played = played || t.director.isRunning
                if t.director.isRunning, t.canvas.batches.contains(where: { $0.mesh == .crown && $0.style.alpha > 0.5 }) { least = min(least, t.count(.crown)) }
            }
            XCTAssertTrue(played, name)
            XCTAssertEqual(least, 2, "\(name): the lost crown is still there")
            t.run(1)
            XCTAssertEqual(t.count(.crown), 1, name)
            assertAtRest(t, name)
        }
    }

    // MARK: Necromancer's Toll

    func testTheFourthSeedBringsTheEventsPieceBack() throws {
        for (kind, home) in [(PieceKind.rook, "a1"), (.bishop, "c1"), (.knight, "b1")] {
            try everySeat { viewer, sq, fen, side in
                let name = "\(kind) for \(side)"
                let t = Table(fen("7k/8/8/3p4/8/2N5/8/6K1"), [NecromancersToll.id], viewer: viewer) { state, owner in
                    state.updateAugment(NecromancersToll.id, owner: owner) { $0.counters[NecromancersToll.soulsKey] = 3 }
                    state[player: owner.opponent].captured = [Piece(kind, owner, id: PieceID(900))]
                }
                t.start()
                XCTAssertEqual(t.lit(.ball), 3, name)
                XCTAssertEqual(t.count(.ball), 4, name)
                tapMove(t.c, sq("c3"), sq("d5"))
                let event = try XCTUnwrap(t.c.state.lastEffects.first { $0.kind == .pieceSummoned }, name)
                XCTAssertEqual(event.square?.name, sq(home), name)
                let id = try XCTUnwrap(event.piece?.id, name)
                t.update()
                t.director.settled(moving: true)
                XCTAssertTrue(t.director.claims(id), "\(name): the board must not drop it")
                t.show()
                XCTAssertEqual(t.posed[id]?.show, false, "\(name): not seen before the roots bring it")
                var rose = false
                t.run(1.28) { rose = rose || (t.posed[id].map { $0.show && $0.y > 0.05 } ?? false) }
                XCTAssertTrue(rose, name)
                t.run(0.5)
                XCTAssertEqual(t.lit(.ball), 0, name)
                assertAtRest(t, name)
            }
        }
    }

    /// Three captures light one seed each; nothing else plays.
    func testSeedsFollowTheCounter() {
        let t = Table("7k/7p/8/3p4/8/2N5/8/6K1 w - - 0 1", [NecromancersToll.id], viewer: .white)
        t.start()
        XCTAssertEqual(t.lit(.ball), 0)
        tapMove(t.c, "c3", "d5")
        t.show()
        t.run(1)
        XCTAssertEqual(t.lit(.ball), 1)
        assertAtRest(t, "one capture")
    }

    // MARK: Vanguard Swap

    private func swapped(_ sq: (String) -> String, _ fen: String, viewer: PlayerColor, _ a: String, _ b: String) -> Table {
        let t = Table(fen, [VanguardSwap.id], viewer: viewer)
        t.start()
        t.c.beginSwap()
        t.c.tapSquare(.named(sq(a)))
        t.c.tapSquare(.named(sq(b)))
        return t
    }

    /// Half a turn does not bring five battlements back onto themselves: a Rook that turned would jump on landing.
    func testOnlyPiecesThatLookTheSameAfterHalfATurnGoRoundWithTheTurntable() throws {
        try everySeat { viewer, sq, fen, side in
            let t = swapped(sq, fen("4k3/p7/8/8/8/2P5/2R5/1NB1K3"), viewer: viewer, "c2", "c3")
            let rook = try XCTUnwrap(t.id(sq("c3")), side), pawn = try XCTUnwrap(t.id(sq("c2")), side)
            t.update()
            t.place()
            t.director.settled(moving: false)
            var turned: [PieceID: Float] = [:]
            t.run(0.8) {
                for id in [rook, pawn] { turned[id] = max(turned[id] ?? 0, abs(t.posed[id]?.ry ?? 0)) }
            }
            XCTAssertEqual(turned[rook], 0, side)
            XCTAssertGreaterThan(turned[pawn] ?? 0, 2, side)
        }
    }

    func testTheTurntableBringsBothPiecesOver() throws {
        for (a, b) in [("b1", "c1"), ("c2", "c3")] {
            try everySeat { viewer, sq, fen, side in
                let name = "\(a)\(b) \(side)", t = swapped(sq, fen("4k3/p7/8/8/8/2P5/2R5/1NB1K3"), viewer: viewer, a, b)
                XCTAssertTrue(t.c.state.lastEffects.contains { $0.kind == .piecesSwapped }, name)
                let one = try XCTUnwrap(t.id(sq(b)), name), two = try XCTUnwrap(t.id(sq(a)), name)
                t.update()
                XCTAssertTrue(t.director.turnsPieces, "\(name): the board does not slide them")
                t.place()
                t.director.settled(moving: false)
                XCTAssertFalse(t.director.turnsPieces, name)
                // They start where they stood and never jump.
                var last = [t.xz(sq(a)), t.xz(sq(b))], jump: Float = 0, high: Float = 0
                t.run(0.8) {
                    for (i, id) in [one, two].enumerated() {
                        guard let now = t.seen(id) else { return XCTFail(name) }
                        jump = max(jump, abs(now.x - last[i].x), abs(now.y - last[i].y))
                        last[i] = now
                        high = max(high, t.posed[id]?.y ?? 0)
                    }
                }
                XCTAssertLessThan(jump, 0.03, name)
                XCTAssertGreaterThan(high, 0.06, name)
                t.run(0.3)
                assertAtRest(t, name)
                XCTAssertEqual(t.count(.gem), 4, name)
                XCTAssertLessThan(t.lit(.gem), 4, "\(name): the dial waits")
            }
        }
    }

    /// A tap, the other side's quick answer, a draft and a new look at the board: always the right squares.
    func testASwapThatIsCutShort() throws {
        func turning() -> Table { swapped({ $0 }, "4k3/p7/8/8/8/8/2P5/1NB1K3 w - - 0 1", viewer: .white, "b1", "c1") }
        let tapped = turning()
        tapped.show()
        tapped.run(0.3)
        XCTAssertFalse(tapped.posed.isEmpty)
        tapped.director.skip()
        assertAtRest(tapped, "skipped")

        let answered = turning()
        answered.show()
        answered.run(0.3)
        tapMove(answered.c, "a7", "a6")
        answered.show()
        answered.run(0.2)
        assertAtRest(answered, "answered at once")

        let draft = turning()
        draft.show(held: true)
        XCTAssertFalse(draft.director.isRunning, "nothing plays under a draft")
        draft.update()
        draft.director.settled(moving: false)
        XCTAssertFalse(draft.director.isRunning, "and it is not played later")
        assertAtRest(draft, "under a draft")

        let left = turning()
        left.show()
        left.run(0.3)
        left.director.suspend()
        assertAtRest(left, "sent to the background")

        let gone = turning()
        gone.show()
        gone.run(0.3)
        gone.director.clear()
        XCTAssertTrue(gone.posed.isEmpty && gone.open.isEmpty)
        XCTAssertTrue(gone.canvas.batches.isEmpty)
    }

    // MARK: All four

    /// Coming back to a match, or to the 3D board: everything that lasts is there, nothing plays.
    func testRejoinShowsTheFinishedLooks() {
        let t = Table("4k3/p7/8/8/8/2N5/2P4P/1B2K3 w - - 0 1", [PhantomCavalry.id, HeirApparent.id, NecromancersToll.id, VanguardSwap.id],
                      viewer: .white) { state, owner in
            self.heirs(["c2", "h2"])(&state, owner)
            state.updateAugment(NecromancersToll.id, owner: owner) { $0.counters[NecromancersToll.soulsKey] = 2 }
            state.updateAugment(VanguardSwap.id, owner: owner) { $0.cooldown = 3 }
        }
        tapMove(t.c, "c3", "d5")
        t.projection = t.engine.projection(t.c.state, viewer: .white)
        t.place()
        t.start()
        XCTAssertFalse(t.director.isRunning)
        XCTAssertEqual(t.count(.knight), 1)
        XCTAssertEqual(t.count(.crown), 2)
        XCTAssertEqual(t.lit(.ball), 2)
        XCTAssertEqual(t.count(.gem), 4)
        XCTAssertEqual(t.lit(.gem), 4 - (t.c.state.owned(VanguardSwap.id, by: .white)?.cooldown ?? 0))
        assertAtRest(t, "rejoin")
        // The seeds and the dial lie beside each other.
        let dial = t.places(.gem).map(\.x).min() ?? 0, seeds = t.places(.ball).map(\.x).max() ?? 1
        XCTAssertGreaterThan(dial - seeds, 0.03)
    }

    /// Reduce Motion: the lasting looks stand still, and no clip hides or carries a piece.
    func testReduceMotion() {
        let t = Table("4k3/p7/8/8/8/2N5/7P/4K3 w - - 0 1", [PhantomCavalry.id], viewer: .white)
        t.director.level = .still
        t.start()
        tapMove(t.c, "c3", "d5")
        t.show { XCTAssertTrue(t.posed.isEmpty) }
        t.run(3)
        XCTAssertEqual(t.count(.knight), 1)
        let first = t.places(.knight)
        t.run(1)
        XCTAssertEqual(t.places(.knight), first)
    }

    func testAMatchWithoutTheseCardsDrawsNothing() {
        let t = Table("4k3/p7/8/3p4/8/2N5/7P/4K3 w - - 0 1", [], viewer: .white)
        t.start()
        tapMove(t.c, "c3", "d5")
        t.show { XCTAssertTrue(t.canvas.batches.allSatisfy(\.copies.isEmpty)) }
        XCTAssertFalse(t.clockRuns)
        assertAtRest(t, "no cards")
    }
}
