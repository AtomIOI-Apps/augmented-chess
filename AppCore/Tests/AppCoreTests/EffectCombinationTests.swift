import ChessCore
import XCTest
@testable import AppCore

/// New Gold and new Prismatic cards in one match, played by the engine.
@MainActor
final class EffectCombinationTests: XCTestCase {
    private typealias Table = EffectNewGoldTests.Table

    private func double(_ fen: String, with card: AugmentID, heirs: [String] = []) -> Table {
        let t = Table(fen, [DoubleTime.id, card], viewer: .white) { state, owner in
            state.updateAugment(DoubleTime.id, owner: owner) { $0.counters[DoubleTime.turnsKey] = 4 }
            for square in heirs { state.markHeir(.named(square), owner: owner, source: HeirApparent.id) }
        }
        t.start()
        return t
    }

    /// The board draws the first move, takes it back, or changes after a pick.
    private func look(_ t: Table) {
        t.update()
        t.place()
        t.director.settled(moving: false)
    }

    private func crowns(_ t: Table) -> Set<String> {
        Set(t.places(.crown).map { at in Square.all.first { abs(t.xz($0.name).x - at.x) < 0.02 && abs(t.xz($0.name).y - at.z) < 0.02 }?.name ?? "between" })
    }

    /// Plays the second move and watches a piece: it goes on from square to square and never back.
    private func finish(_ t: Table, _ id: PieceID, from: String, to: String, line: UInt = #line) {
        tapMove(t.c, from, to)
        XCTAssertEqual(t.c.animationBatch.events.count, 2, line: line)
        let a = t.xz(from), way = t.xz(to) - a, long = (way * way).sum()
        var far: Float = 0, back: Float = 0
        func watch() {
            guard let at = t.seen(id) else { return XCTFail("gone", line: line) }
            let now = ((at - a) * way).sum() / long
            back = max(back, far - now)
            far = max(far, now)
        }
        t.show(each: watch)
        t.run(2, each: watch)
        XCTAssertLessThan(back, 0.02, "it jumped back", line: line)
        XCTAssertEqual(far, 1, accuracy: 0.01, line: line)
        XCTAssertTrue(t.canvas.figures.isEmpty, "an after-image is left", line: line)
        rest(t, line: line)
    }

    private func rest(_ t: Table, line: UInt = #line) {
        XCTAssertFalse(t.director.isRunning, line: line)
        XCTAssertTrue(t.posed.isEmpty, line: line)
        XCTAssertTrue(t.open.isEmpty, line: line)
    }

    // MARK: Double Time

    func testACrownFollowsThePreviewAndGoesBack() throws {
        let t = double("4k3/p7/8/8/8/5N2/2P4P/4K3 w - - 0 1", with: HeirApparent.id, heirs: ["c2", "h2"])
        XCTAssertEqual(crowns(t), ["c2", "h2"])
        let pawn = try XCTUnwrap(t.id("c2"))
        tapMove(t.c, "c2", "c4")
        XCTAssertNotNil(t.c.drawnStep)
        look(t)
        t.run(1.2) { XCTAssertEqual(self.crowns(t), ["c4", "h2"]) }

        t.c.takeBackFirstStep()
        look(t)
        t.run(0.2) { XCTAssertEqual(self.crowns(t), ["c2", "h2"]) }

        tapMove(t.c, "c2", "c4")
        look(t)
        t.run(1.2)
        finish(t, pawn, from: "c4", to: "c5")
        XCTAssertEqual(crowns(t), ["c5", "h2"])
    }

    /// The first move takes an Heir to its goal; the new Queen makes the second one too, or another piece does.
    func testAnHeirArrivesWithTheFirstMove() throws {
        for (from, to) in [("c6", "c4"), ("f3", "e5")] {
            let t = double("4k3/p7/8/2P5/8/5N2/7P/4K3 w - - 0 1", with: HeirApparent.id, heirs: ["c5", "h2"])
            tapMove(t.c, "c5", "c6")
            XCTAssertEqual(t.c.drawnStep?.move.promotion, .queen)
            look(t)
            t.run(1.2)
            XCTAssertEqual(crowns(t), ["h2"], "a Queen wears none")
            let mover = try XCTUnwrap(from == "c6" ? t.id("c5") : t.id(from))
            finish(t, mover, from: from, to: to)
            XCTAssertEqual(crowns(t), ["h2"])
        }
    }

    func testAKnightLeavesItsGhostWithTheFirstMove() throws {
        for (from, to) in [("d5", "f6"), ("h2", "h4")] {
            let t = double("4k3/p7/8/8/8/2N5/7P/4K3 w - - 0 1", with: PhantomCavalry.id)
            tapMove(t.c, "c3", "d5")
            look(t)
            t.run(1.2) { XCTAssertEqual(t.count(.knight), 0, "the ghost comes with the move, not with its preview") }
            XCTAssertEqual(t.canvas.figures.filter { $0.glass != nil }.count, 1)
            let mover = try XCTUnwrap(from == "d5" ? t.id("c3") : t.id(from))
            finish(t, mover, from: from, to: to)
            let ghosts = EffectFacts(t.projection).ghosts.map(\.square)
            XCTAssertTrue(ghosts.contains(.named("c3")) || from == "d5")
            XCTAssertFalse(ghosts.isEmpty)
            XCTAssertEqual(t.places(.knight).count, ghosts.count)
            for square in ghosts {
                let at = t.xz(square.name)
                XCTAssertTrue(t.places(.knight).contains { abs($0.x - at.x) + abs($0.z - at.y) < 0.02 }, square.name)
            }
        }
    }

    // MARK: Recombobulator

    /// A real pick beside another card, for several armies.
    private func rebuilt(with card: AugmentID, _ body: @MainActor (Table, [EffectChange]) throws -> Void) throws {
        for seed: UInt64 in 1...6 {
            var setup = try XCTUnwrap(MatchSetup.uiTestCards("rebuild"))
            setup.seed = seed
            let c = MatchController(setup: setup, settings: GameSettings())
            c.state[player: .white].augments.append(OwnedAugment(id: card, stage: 0))
            let t = Table(c, viewer: .white)
            t.start()
            try t.c.pickForTest(RecombobulatorEffects.id)
            t.update(held: true)
            t.place()
            t.director.settled(moving: false)
            let cue = try XCTUnwrap(EffectTracker.picks(t.projection.effects, viewer: .white).first { $0.owner == .white && $0.card == RecombobulatorEffects.id })
            XCTAssertEqual(cue.changes.count, 4)
            try body(t, cue.changes)
        }
    }

    func testMistDoesNotGiveACocoonAway() throws {
        try rebuilt(with: PhantomCavalry.id) { t, changes in
            @MainActor func misty() -> Set<Square> {
                let mist = t.canvas.batches.filter { $0.style.color == FxLook.mist }.flatMap(\.copies)
                var found: Set<Square> = []
                for square in Square.all {
                    let at = t.xz(square.name)
                    if mist.contains(where: { abs($0.at.x - at.x) < 0.06 && abs($0.at.z - at.y) < 0.06 && $0.at.y < 0.05 }) { found.insert(square) }
                }
                return found
            }
            let old = Set(changes.filter { $0.old == .knight }.map(\.square))
            XCTAssertEqual(misty(), old, "behind the panel the old army stands there")
            let opens = RecombobulatorEffects.openings(4)
            t.update()
            t.director.settled(moving: false)
            var time: Float = 0
            t.run(1.9) {
                time += 1 / 60
                guard t.director.isRunning else { return }
                for (i, change) in changes.enumerated() where time < opens[i] - 0.02 {
                    if !old.contains(change.square) { XCTAssertFalse(misty().contains(change.square), "\(change.square) at \(time)") }
                    if time > 0.1 { XCTAssertFalse(misty().contains(change.square), "\(change.square) at \(time)") }
                }
            }
            t.run(3)
            let now = Set(t.projection.squares.filter { $0.piece?.kind == .knight && $0.piece?.color == .white }.map(\.square))
            XCTAssertTrue(now.isEmpty, "every Knight became a Rook or a Queen")
            XCTAssertEqual(misty(), now)
        }
    }

    func testAChangedPieceKeepsItsSheenOnTheTurntable() throws {
        try rebuilt(with: VanguardSwap.id) { t, changes in
            t.update()
            t.director.settled(moving: false)
            t.run(4)
            XCTAssertFalse(t.director.isRunning)
            @MainActor func sheens() -> [SIMD2<Float>] { t.canvas.figures.filter { $0.glass != nil && $0.color == .white }.map { [$0.at.x, $0.at.z] } }
            XCTAssertEqual(sheens().count, 4)
            // Two of a kind cannot change places: then the Rook on c1 goes with the old Queen.
            @MainActor func kind(_ square: String) -> PieceKind? { t.c.state.position[.named(square)]?.kind }
            let other = kind("b1") == kind("c1") ? "d1" : "b1"
            let one = try XCTUnwrap(t.id("c1")), two = try XCTUnwrap(t.id(other))
            t.c.beginSwap()
            t.c.tapSquare(.named("c1"))
            t.c.tapSquare(.named(other))
            XCTAssertTrue(t.c.state.lastEffects.contains { $0.kind == .piecesSwapped })
            var far: Float = 0, most: Float = 0
            t.show()
            t.run(0.9) {
                let all = sheens()
                XCTAssertEqual(all.count, 4)
                for id in other == "b1" ? [one, two] : [one] {
                    guard let at = t.seen(id) else { return XCTFail("gone") }
                    far = max(far, all.map { abs($0.x - at.x) + abs($0.y - at.y) }.min() ?? 9)
                    most = max(most, t.posed[id]?.y ?? 0)
                }
            }
            XCTAssertGreaterThan(most, 0.06, "the turntable carried them")
            XCTAssertLessThan(far, 0.04, "the sheen stays on its piece")
            rest(t)
            XCTAssertEqual(t.id(other), one)
        }
    }

    // MARK: Shattered Board

    /// One turn before a group of squares falls, with cards and marks of White.
    private func crumbling(_ fen: String, group: Int, ticks: Int = 5, with cards: [AugmentID], heirs: [String] = [],
                           armoured: [String] = [], broken: [String] = []) -> Table {
        let t = Table(fen, [ShatteredBoard.id] + cards, viewer: .white) { state, owner in
            state.updateAugment(ShatteredBoard.id, owner: owner) {
                $0.counters[ShatteredBoard.ticksKey] = ticks
                $0.counters[ShatteredBoard.crackKey] = group
            }
            for square in heirs { state.markHeir(.named(square), owner: owner, source: HeirApparent.id) }
            for square in armoured + broken {
                guard let id = state.position[.named(square)]?.id else { continue }
                state.updateStatus(id) {
                    $0.tags[GlassCannon.glassTag] = 1
                    if broken.contains(square) { $0.tags[GlassCannon.regrowTag] = 3 } else { $0.shield = 1 }
                }
            }
        }
        t.start()
        return t
    }

    private func armour(_ t: Table) -> [SIMD3<Float>] { t.places(.armr) + t.places(.armb) }
    private func rings(_ t: Table) -> [SIMD3<Float>] {
        t.canvas.batches.filter { $0.mesh == .quad && $0.style.cell == .dew }.flatMap(\.copies).map(\.at)
    }
    private func holds(_ places: [SIMD3<Float>], _ t: Table, _ square: String) -> Bool {
        let at = t.xz(square)
        return places.contains { abs($0.x - at.x) + abs($0.z - at.y) < 0.03 }
    }

    /// Armour, ring and number go down with their piece; those beside the hole stay.
    func testArmourFallsWithItsPiece() throws {
        for broken in [false, true] {
            // Two armoured Rooks: a1 falls, d1 stays. A broken shield has half of its glass back.
            let t = crumbling("4k3/p7/8/8/8/8/4P3/R2RK3 w - - 0 1", group: 1, with: [GlassCannon.id],
                              armoured: broken ? ["d1"] : ["a1", "d1"], broken: broken ? ["a1"] : [])
            t.run(0.1)
            XCTAssertEqual(rings(t).count, broken ? 1 : 2)
            XCTAssertTrue(holds(armour(t), t, "a1") && holds(armour(t), t, "d1"))
            let rook = try XCTUnwrap(t.id("a1"))
            XCTAssertEqual(EffectFacts(t.projection).glass[rook], broken ? 3 : 6)
            tapMove(t.c, "e2", "e3")
            XCTAssertNil(t.c.state.position[.named("a1")])
            var deep: Float = 0, off: Float = 0, low: Float = 0
            func watch() {
                let all = armour(t).filter { abs($0.x - t.xz("a1").x) < 0.1 }
                XCTAssertLessThanOrEqual(all.count, 1, "never twice")
                XCTAssertLessThanOrEqual(rings(t).count, broken ? 1 : 2)
                deep = min(deep, all.first?.y ?? 0)
                low = min(low, rings(t).map(\.y).min() ?? 0)
                let stone = t.canvas.figures.first { $0.kind == .rook }
let stands = t.spots[rook] != nil && t.posed[rook]?.show != false
                XCTAssertEqual(stone != nil || stands, !all.isEmpty, "glass and stone are there together")
                if let stone, let glass = all.first { off = max(off, Fx.length(stone.at - glass)) }
            }
            t.show(each: watch)
            t.run(2.5, each: watch)
            rest(t)
            XCTAssertLessThan(deep, -0.5, "the glass goes down")
            XCTAssertEqual(off, 0, accuracy: 0.001)
            XCTAssertEqual(low < -0.03, !broken, "and so does the ring")
            XCTAssertEqual(armour(t).count, 1)
            XCTAssertEqual(rings(t).count, 1)
            XCTAssertTrue(holds(armour(t), t, "d1") && holds(rings(t), t, "d1"))
            XCTAssertNil(EffectFacts(t.projection).glass[rook], "no number without its piece")
            XCTAssertFalse(t.projection.squares.contains { $0.piece?.id == rook })
        }
    }

    /// The King jumps off the d and e files' squares while an Heir reaches the end of the board, with mist,
    /// armour and seeds about. Everything ends where the engine has it.
    func testAKingJumpsWhileAnHeirCrowns() throws {
        let cards: [AugmentID] = [HeirApparent.id, PhantomCavalry.id, GlassCannon.id, NecromancersToll.id]
        let t = crumbling("7k/p7/8/2P5/8/5N2/6PP/R3K3 w - - 0 1", group: 4, with: cards, heirs: ["c5", "h2"], armoured: ["a1"])
        t.c.state.updateAugment(NecromancersToll.id, owner: .white) { $0.counters[NecromancersToll.soulsKey] = 2 }
        t.start()
        t.run(0.1)
        func mist() -> Int { t.canvas.batches.filter { $0.style.color == FxLook.mist }.flatMap(\.copies).count }
        XCTAssertGreaterThan(mist(), 0)
        let king = try XCTUnwrap(t.id("e1")), heir = try XCTUnwrap(t.id("c5"))
        XCTAssertEqual(crowns(t), ["c5", "h2"])
        tapMove(t.c, "c5", "c6")
        XCTAssertEqual(t.c.state.position[.named("c6")]?.kind, .queen)
        XCTAssertNil(t.c.state.position[.named("e1")])
        var high: Float = 0
        func watch() { high = max(high, t.posed[king]?.y ?? 0) }
        t.show(each: watch)
        t.run(6, each: watch)
        rest(t)
        XCTAssertGreaterThan(high, 0.1, "the King leaps")
        XCTAssertEqual(crowns(t), ["h2"], "the Queen wears none")
        XCTAssertEqual(t.places(.well).count, 4)
        XCTAssertEqual(armour(t).count, 1)
        XCTAssertTrue(holds(armour(t), t, "a1") && holds(rings(t), t, "a1"))
        XCTAssertGreaterThan(mist(), 0, "the mist stays at the Knight's feet")
        XCTAssertEqual(t.lit(.ball), 2, "both seeds are still there")
        for id in [king, heir] {
            let square = try XCTUnwrap(Square.all.first { t.c.state.position[$0]?.id == id })
            let at = try XCTUnwrap(t.seen(id)) - t.xz(square.name)
            XCTAssertLessThan(abs(at.x) + abs(at.y), 0.001)
        }
    }

    /// Pieces change places on squares that are cracked: the light stays in the squares.
    func testTheCracksStayUnderASwap() throws {
        let t = crumbling("4k3/p7/8/8/8/8/P7/RB2K3 w - - 0 1", group: 1, ticks: 4, with: [VanguardSwap.id])
        let cracked = ["a1", "h1", "a8", "h8"], rook = try XCTUnwrap(t.id("a1"))
        for name in cracked { XCTAssertTrue(holds(t.places(.crack), t, name), name) }
        t.c.beginSwap()
        t.c.tapSquare(.named("a1"))
        t.c.tapSquare(.named("b1"))
        XCTAssertEqual(t.id("b1"), rook, "the engine swapped them")
        func watch() {
            for name in cracked { XCTAssertTrue(self.holds(t.places(.crack), t, name), name) }
            XCTAssertEqual(t.places(.crack).count, 4)
        }
        t.show(each: watch)
        t.run(1.5, each: watch)
        rest(t)
        XCTAssertEqual(t.seen(rook), t.xz("b1"))
    }

    // MARK: Glass Cannon

    /// The pick takes the Knights: neither a horse of mist nor an after-image is left without one, and the
    /// armour goes along with both moves of a double turn.
    func testGlassBesideMistAndADoubleTurn() throws {
        let t = Table("4k3/p7/8/8/8/2N5/7P/R3K2B w - - 0 1", [PhantomCavalry.id, DoubleTime.id, GlassCannon.id], viewer: .white) { state, owner in
            state.updateAugment(DoubleTime.id, owner: owner) { $0.counters[DoubleTime.turnsKey] = 4 }
            var rng = DeterministicRNG(seed: 7)
            GlassCannon().onAcquire(owner: owner, state: &state, rng: &rng)
        }
        t.start()
        t.run(0.1)
        XCTAssertNil(t.id("c3"))
        XCTAssertEqual(t.count(.knight), 0)
        XCTAssertEqual(armour(t).count, 2)
        let rook = try XCTUnwrap(t.id("a1"))
        tapMove(t.c, "a1", "a4")
        look(t)
        t.run(1.2)
        XCTAssertTrue(holds(armour(t), t, "a4") && holds(rings(t), t, "a4"), "glass and ring follow the first move")
        XCTAssertFalse(holds(armour(t), t, "a1"))
        tapMove(t.c, "a4", "d4")
        var far: Float = 0
        func watch() {
            guard let at = t.seen(rook) else { return XCTFail("gone") }
            far = max(far, armour(t).map { abs($0.x - at.x) + abs($0.z - at.y) }.min() ?? 9)
        }
        t.show(each: watch)
        t.run(2, each: watch)
        XCTAssertLessThan(far, 0.06, "the glass stays on its piece")
        rest(t)
        XCTAssertEqual(armour(t).count, 2)
        XCTAssertTrue(holds(armour(t), t, "d4") && holds(rings(t), t, "d4"))
    }

    // MARK: Whose piece it is

    /// Black stays dark under both lasting glasses, alone and together: no pale body, and colour only at the edge.
    func testGlassLeavesBlackPiecesDark() {
        for (color, dark) in [(PlayerColor.white, false), (.black, true)] {
            var stage = EffectStage(owner: color, viewer: .white, pieces: [], facts: EffectFacts()), canvas = EffectCanvas()
            let piece = EffectPiece(id: PieceID(1), kind: .rook, color: color, x: 0, z: 0)
            stage.pieces = [piece]
            stage.facts.glass = [piece.id: 6]
            stage.facts.changed = [piece.id]
            for id in [GlassCannon.id, RecombobulatorEffects.id] { EffectRegistry.cards[id]?.owned?.draw(&canvas, stage, 0) }
            var styles = canvas.batches.filter { $0.mesh == .armr }.map(\.style)
            XCTAssertEqual(styles.count, 1)
            styles += canvas.figures.compactMap(\.glass)
            XCTAssertEqual(styles.count, 2)
            for style in styles { XCTAssertEqual(style.smoked, dark) }
            for surface in EffectSurface.surfaces(of: canvas) where surface.look == .glass {
                XCTAssertEqual(surface.tint.max() < 0.2, dark)
            }
        }
    }

    // MARK: The frame

    /// Things that lie on the owner's frame keep clear of each other, whatever cards come together.
    func testTheTwoDialsKeepTheirPlaces() throws {
        let others: [AugmentID] = [NecromancersToll.id, "bountyHunter", "sixfoldCheck"]
        for set in [[]] + others.map({ [$0] }) + [others] {
            let cards = [DoubleTime.id, VanguardSwap.id] + set
            func place(_ card: AugmentID) throws -> [Float] {
                var stage = EffectStage(owner: .white, viewer: .white, pieces: [], facts: EffectFacts()), canvas = EffectCanvas()
                stage.facts.cards[.white] = Set(cards)
                stage.facts.counters[.white] = [card: HUDProgress(value: 1, goal: card == "sixfoldCheck" ? 6 : 4)]
                try XCTUnwrap(EffectRegistry.cards[card]?.owned).draw(&canvas, stage, 0)
                return canvas.batches.filter { $0.mesh != .quad }.flatMap(\.copies).filter { $0.at.z > 0.48 }.map(\.at.x)
            }
            let swap = try place(VanguardSwap.id), double = try place(DoubleTime.id)
            let swapAt = swap.reduce(0, +) / Float(swap.count), doubleAt = double.reduce(0, +) / Float(double.count)
            XCTAssertGreaterThan(abs(swapAt - doubleAt), 0.055, "\(set)")
            for other in set {
                for x in try place(other) {
                    XCTAssertGreaterThan(abs(x - swapAt), 0.045, "\(other) at \(x), swap at \(swapAt)")
                    XCTAssertGreaterThan(abs(x - doubleAt), 0.045, "\(other) at \(x), double at \(doubleAt)")
                }
            }
        }
    }

    /// Shattered Board's crack runs around the squares, on the same frame as the two dials.
    func testTheDialsStandOnTheRainbowCrack() throws {
        for viewer in PlayerColor.allCases {
            let t = Table(viewer == .white ? "4k3/p7/8/8/8/8/P7/4K3 w - - 0 1" : "4k3/p7/8/8/8/8/P7/4K3 b - - 0 1",
                          [ShatteredBoard.id, DoubleTime.id, VanguardSwap.id], viewer: viewer)
            t.start()
            t.run(0.1)
            XCTAssertEqual(t.places(.rim).count, 1)
            // The crack passes under the dials: whatever belongs to them is above it.
            let crack = try XCTUnwrap(t.places(.rim).first).y
            var dials = 0
            for batch in t.canvas.batches where ![.quad, .rim].contains(batch.mesh) {
                for copy in batch.copies where copy.at.z > 0.46 {
                    dials += 1
                    let top = EffectGeometry.of(batch.mesh).positions.map { (copy.basis($0) + copy.at).y }.max() ?? 0
                    XCTAssertGreaterThan(top, crack + 0.0005, "\(batch.mesh) lies in the crack")
                }
            }
            XCTAssertGreaterThan(dials, 8, "both dials are there")
        }
    }

    /// Ready and not ready differ by more than one small dot.
    func testOnlyAReadyDialGleams() throws {
        func dial(_ wait: Int) throws -> EffectCanvas {
            var stage = EffectStage(owner: .white, viewer: .white, pieces: [], facts: EffectFacts()), canvas = EffectCanvas()
            stage.facts.cooldowns[.white] = [VanguardSwap.id: wait]
            try XCTUnwrap(EffectRegistry.cards[VanguardSwap.id]?.owned).draw(&canvas, stage, 0)
            return canvas
        }
        for wait in 0...4 {
            let glows = try dial(wait).batches.filter { $0.style.kind == .picture && !$0.copies.isEmpty }
            XCTAssertEqual(glows.isEmpty, wait > 0, "\(wait)")
        }
    }
}
