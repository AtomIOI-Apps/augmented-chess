import ChessCore
import XCTest
@testable import AppCore

/// Glass Cannon: the approved page, and real turns of the engine.
@MainActor
final class EffectNewGlassTests: XCTestCase {
    private typealias Table = EffectNewGoldTests.Table
    private typealias Sums = [String: (copies: Int, sum: Float)]
    private let card = GlassCannonEffects.card

    /// A moment as the match shows it: its clip, and beside it whatever the clip does not draw itself.
    private func draw(_ moment: EffectMoment, _ t: Float) throws -> (canvases: [EffectCanvas], stage: EffectStage) {
        let position = try Position(fen: card.demo.fen)
        var stage = EffectStage(owner: .white, viewer: .white, pieces: [], facts: EffectFacts())
        for square in Square.all {
            guard let piece = position[square] else { continue }
            let at = stage.xz(square)
            stage.pieces.append(EffectPiece(id: piece.id, kind: piece.kind, color: piece.color, x: at.x, z: at.y))
        }
        card.demo.facts(moment, &stage.facts)
        let cue = card.demo.cue(moment)
        var canvas = EffectCanvas(), rest = EffectCanvas()
        if moment == .owned {
            card.owned?.draw(&canvas, stage, t)
            GlassCannonEffects.lasting(&rest, stage, except: [], armour: false)
        } else {
            let start = stage
            try XCTUnwrap(card.clips[moment]).pose(&canvas, &stage, cue, t)
            GlassCannonEffects.lasting(&rest, start, except: GlassCannonEffects.carried(cue, start))
        }
        return ([canvas, rest], stage)
    }

    private func key(_ mesh: Substring, _ alpha: Float, _ add: Float) -> String { "\(mesh) \(Int((alpha * 500).rounded())) \(Int((add * 100).rounded()))" }

    func testMatchesTheApprovedPage() throws {
        for line in newGlassGolden.split(separator: "\n") {
            let parts = line.split(separator: "|", omittingEmptySubsequences: false), head = parts[0].split(separator: " ")
            let moment = EffectMoment(name: String(head[1])), name = String(parts[0]), v = head[2...].compactMap { Float($0) }
            // The page plays the six turns in one go; the demo shows the third.
            let (canvases, stage) = try draw(moment, moment.name == "growing" ? v[0] - 1 : v[0]), canvas = canvases[0]
            XCTAssertEqual(canvas.dusk, v[1], accuracy: 1e-3, name)
            XCTAssertEqual(canvas.push, v[2], accuracy: 1e-3, name)
            var have: Sums = [:], want: Sums = [:]
            for batch in canvases.flatMap(\.batches) where !batch.copies.isEmpty {
                let key = key(batch.mesh.rawValue[...], batch.style.alpha * batch.fade, batch.style.add)
                for copy in batch.copies {
                    var sum: Float = 2.5
                    for (c, column) in [copy.basis.x, copy.basis.y, copy.basis.z, copy.at].enumerated() {
                        for r in 0..<3 { sum += column[r] * (1 + Float(c * 4 + r) * 0.1) }
                    }
                    have[key, default: (0, 0)].copies += 1
                    have[key]!.sum += sum
                }
            }
            for text in parts[1].split(separator: ";") {
                let f = text.split(separator: " "), board = 0.35 * Fx.bell(Fx.seg(v[0], 0.6, 1.3))
                var n = f[1...].compactMap { Float($0) }
                if moment == .pick, f[0] == "quad", n[2] == 1, abs(n[0] - board) < 1e-3 { n[0] *= GlassCannonEffects.veil }
                let key = key(f[0], n[0], n[1])
                want[key, default: (0, 0)].copies += Int(n[2])
                want[key]!.sum += n[3]
            }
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
                XCTAssertEqual(mine.sum, value.sum, accuracy: 0.03 + abs(value.sum) * 3e-4, "\(name) \(key)")
            }
            for text in parts[2].split(separator: ";") {
                let f = text.split(separator: " ").map(String.init), n = f[2...].compactMap { Float($0) }, at = stage.xz(.named(f[0]))
                if f[1] == "n" {
                    let figure = canvas.figures.first { abs($0.at.x - at.x) + abs($0.at.z - at.y) < 0.01 }
                    XCTAssertEqual(figure != nil, n[0] == 1, "\(name) \(text)")
                    guard let figure else { continue }
                    for (a, b) in zip([figure.at.y, figure.scale, figure.glow, Fx.length(figure.tilt)], [n[2], n[5], n[7], Fx.length([n[9], 0, n[10]])]) {
                        XCTAssertEqual(a, b, accuracy: 2e-3, "\(name) \(text)")
                    }
                } else {
                    let p = try XCTUnwrap(stage.pieces.first { abs($0.x0 - at.x) + abs($0.z0 - at.y) < 0.01 }, name)
                    for (a, b) in zip([p.x, p.y, p.z, p.glow, p.rx], [n[1], n[2], n[3], n[7], n[9]]) { XCTAssertEqual(a, b, accuracy: 2e-3, "\(name) \(text)") }
                }
            }
        }
    }

    // MARK: The engine

    private func flip(_ square: String) -> String { "\(square.first!)\(9 - Int(String(square.last!))!)" }
    private func flipped(_ fen: String) -> String {
        fen.split(separator: "/").reversed().map { row in
            String(row.map { $0.isUppercase ? Character($0.lowercased()) : Character($0.uppercased()) })
        }.joined(separator: "/")
    }
    /// Both owners, both seats. The owner is to move.
    private func everySeat(_ body: (PlayerColor, PlayerColor, (String) -> String, (String) -> String, String) throws -> Void) rethrows {
        for owner in PlayerColor.allCases {
            for viewer in PlayerColor.allCases {
                let white = owner == .white
                try body(owner, viewer, { white ? $0 : self.flip($0) }, { white ? $0 + " w - - 0 1" : self.flipped($0) + " b - - 0 1" }, "\(owner), seen by \(viewer)")
            }
        }
    }
    private func armour(_ t: Table) -> Int { t.count(.armr) + t.count(.armb) }
    private func rings(_ t: Table) -> Int {
        t.canvas.batches.filter { $0.mesh == .quad && $0.style.cell == .dew }.reduce(0) { $0 + $1.copies.count }
    }
    /// How far up the lowest armour reaches.
    private func height(_ t: Table) -> Float {
        t.canvas.batches.filter { [.armr, .armb].contains($0.mesh) && !$0.copies.isEmpty }.map(\.style.grow).min() ?? 0
    }
    /// The card as a real pick: the engine gives up the Knights and hands out the shields.
    private func acquire(_ state: inout MatchState, _ owner: PlayerColor) {
        var rng = DeterministicRNG(seed: 7)
        state[player: owner].augments.append(OwnedAugment(id: GlassCannon.id, stage: 0))
        GlassCannon().onAcquire(owner: owner, state: &state, rng: &rng)
    }

    /// A hit breaks the glass, and each of the owner's six turns brings back a sixth. No ring without a shield.
    func testBreaksAndGrowsBackInSixTurns() throws {
        try everySeat { owner, viewer, sq, fen, name in
            let t = Table(fen("k2r4/p7/8/8/8/8/7P/B2R2K1"), [], viewer: viewer, prepare: acquire)
            t.start()
            t.run(0.1)
            XCTAssertEqual(armour(t), 2, name)
            XCTAssertEqual(rings(t), 2, name)
            tapMove(t.c, sq("h2"), sq("h3"))
            t.show()
            tapMove(t.c, sq("d8"), sq("d1"))
            XCTAssertTrue(t.c.animationBatch.events.last?.shieldAbsorbed == true, name)
            var shards = 0, flowers = 0
            t.show { shards = max(shards, t.count(.shard)); flowers = max(flowers, t.count(.petal) + t.count(.daisy)) }
            t.run(0.8) { shards = max(shards, t.count(.shard)) }
            XCTAssertEqual(shards, 58, "\(name): the glass bursts")
            XCTAssertEqual(flowers, 0, "\(name): no Sanctuary flowers")
            XCTAssertEqual(armour(t), 1, name)
            XCTAssertEqual(rings(t), 1, name)
            let king = ["g1", "h1"], other = ["a8", "b8"]
            for turn in 1...6 {
                let there = turn % 2
                tapMove(t.c, sq(king[1 - there]), sq(king[there]))
                let id = try XCTUnwrap(t.id(sq("d1"))), left = t.c.state.status(of: id).tags[GlassCannon.regrowTag]
                XCTAssertEqual(left, turn < 6 ? 6 - turn : nil, name)
                XCTAssertEqual(t.c.state.lastEffects.contains { $0.kind == .shieldRegrown }, turn == 6, name)
                t.show()
                t.run(0.7)
                XCTAssertFalse(t.director.isRunning, name)
                XCTAssertEqual(armour(t), 2, "\(name), turn \(turn)")
                XCTAssertEqual(height(t), turn < 6 ? (Float(turn) / 6 * 20).rounded() / 20 + 0.001 : 1, accuracy: 1e-4, "\(name), turn \(turn)")
                XCTAssertEqual(rings(t), turn < 6 ? 1 : 2, "\(name), turn \(turn)")
                if turn == 6 { break }
                tapMove(t.c, sq(other[1 - there]), sq(other[there]))
                t.show()
                t.run(0.3)
                XCTAssertEqual(armour(t), 2, "\(name): the other side's turn changes nothing")
            }
        }
    }

    /// A real draft: the Knights stay until their clip, no armour shows early, and the glass ends up on all four.
    func testAPickInADraft() throws {
        let c = MatchController(setup: try XCTUnwrap(MatchSetup.uiTestCards("rebuild")), settings: GameSettings()), t = Table(c, viewer: .white)
        t.start()
        try c.pickForTest(GlassCannon.id)
        let cue = try XCTUnwrap(EffectTracker.picks(c.projection.effects, viewer: .white).first)
        XCTAssertEqual(cue.card, GlassCannon.id)
        XCTAssertEqual(cue.gone.map(\.square), [.named("b1"), .named("g1")])
        XCTAssertEqual(cue.guarded.count, 4)
        t.place()
        t.update(held: true)
        t.director.settled(moving: false)
        XCTAssertEqual(t.canvas.figures.filter { $0.color == .white && $0.kind == .knight }.count, 2, "behind the panel")
        XCTAssertEqual(armour(t), 0)
        XCTAssertEqual(rings(t), 0)
        t.update()
        t.director.settled(moving: false)
        var time: Float = 0, shards = 0
        t.run(1.78) {
            time += 1 / 60
            let knights = t.canvas.figures.filter { $0.color == .white && $0.kind == .knight }.count
            if time < 0.64 { XCTAssertEqual(knights, 2, "\(time)") } else if time > 0.7 { XCTAssertEqual(knights, 0, "\(time)") }
            if time < 1.3 { XCTAssertEqual(armour(t), 0, "\(time)") } else if time > 1.4 { XCTAssertEqual(armour(t), 4, "\(time)") }
            shards = max(shards, t.count(.shard))
        }
        XCTAssertEqual(shards, 68)
        t.run(6)
        XCTAssertFalse(t.director.isRunning)
        XCTAssertEqual(armour(t), 4)
        XCTAssertEqual(rings(t), 4)
        XCTAssertEqual(height(t), 1)
    }

    /// The match that is filmed: the pick, a Bishop hit on g5, and its glass back after six turns.
    func testTheWholeMatch() throws {
        let c = MatchController(setup: try XCTUnwrap(MatchSetup.uiTestCards("glass")), settings: GameSettings()), t = Table(c, viewer: .white)
        t.start()
        try c.pickForTest(GlassCannon.id)
        t.place()
        t.update()
        t.director.settled(moving: false)
        t.run(8)
        XCTAssertEqual(armour(t), 4)
        let moves = [["d2", "d4"], ["c1", "g5"], ["g5", "e3"], ["a2", "a3"], ["b2", "b3"], ["c2", "c3"], ["f2", "f3"], ["g2", "g3"]]
        // The bot may take Glass Cannon in the second draft.
        func theirs() -> Int {
            Square.all.filter { sq in c.state.position[sq].map { $0.color == .black && c.state.status(of: $0.id).tags[GlassCannon.glassTag] != nil } ?? false }.count
        }
        for (turn, move) in moves.enumerated() {
            if turn == 7 {
                // The next draft: the other card changes pieces in armour, one of them still growing it back.
                try c.pickForTest(RecombobulatorEffects.id)
                t.update()
                t.place()
                t.director.settled(moving: false)
                t.run(8)
                XCTAssertEqual(armour(t), 4 + theirs(), "after the Recombobulator")
                XCTAssertEqual(height(t), 0.851, accuracy: 1e-4)
                let at = t.xz("e3"), kind = try XCTUnwrap(c.state.position[.named("e3")]).kind
                XCTAssertTrue(t.places(GlassArmour(kind).mesh).contains { abs($0.x - at.x) + abs($0.z - at.y) < 0.01 })
            }
            XCTAssertNil(c.projection.draft, "turn \(turn)")
            tapMove(c, move[0], move[1])
            t.show()
            t.run(1)
            let request = try XCTUnwrap(c.botSearchRequest(), "turn \(turn)")
            XCTAssertTrue(c.applyBotAction(try XCTUnwrap(MatchController.searchBotAction(request)), for: request))
            XCTAssertEqual(c.animationBatch.events.last?.shieldAbsorbed == true, turn == 1, "only h6xg5 is absorbed")
            t.show()
            t.run(1)
            XCTAssertEqual(armour(t), (turn == 1 ? 3 : 4) + theirs(), "turn \(turn)")
            XCTAssertEqual(height(t), turn < 2 || turn == 7 ? 1 : (Float(turn - 1) / 6 * 20).rounded() / 20 + 0.001, accuracy: 1e-4, "turn \(turn)")
        }
        XCTAssertEqual(rings(t), 4 + theirs())
    }

    /// Mist belongs to a Knight's hooves and goes when the Knights do. The Recombobulator changes armoured pieces:
    /// their glass is gone inside the cocoon and comes back in the new shape, on the pieces the engine names.
    func testWithOtherCards() throws {
        try everySeat { owner, viewer, sq, fen, name in
            let t = Table(fen("k7/p7/8/8/8/8/7P/2BR2K1"), [PhantomCavalry.id], viewer: viewer, prepare: acquire)
            t.start()
            XCTAssertEqual(armour(t), 2, name)
            XCTAssertFalse(t.canvas.batches.contains { $0.style.color == FxLook.mist && !$0.copies.isEmpty }, name)
            let bishop = try XCTUnwrap(t.id(sq("c1"))), at = t.xz(sq("c1"))
            var rng = DeterministicRNG(seed: 3)
            Recombobulator().onAcquire(owner: owner, state: &t.c.state, rng: &rng)
            t.update()
            t.place()
            let kind = try XCTUnwrap(t.c.state.position[.named(sq("c1"))]).kind
            XCTAssertNotEqual(kind, .bishop, name)
            XCTAssertEqual(t.id(sq("c1")), bishop, "\(name): the same piece in a new shape")
            t.director.settled(moving: false)
            t.run(4)
            XCTAssertEqual(armour(t), 2, name)
            XCTAssertEqual(rings(t), 2, name)
            XCTAssertTrue(t.places(GlassArmour(kind).mesh).contains { abs($0.x - at.x) + abs($0.z - at.y) < 0.01 }, "\(name): \(kind)")
        }
    }

    /// The armour goes with its piece, and with a piece that is taken.
    func testTheArmourTravelsWithItsPiece() throws {
        try everySeat { _, viewer, sq, fen, name in
            let t = Table(fen("k7/p7/8/8/8/8/7P/3R2K1"), [], viewer: viewer, prepare: acquire)
            t.start()
            let id = try XCTUnwrap(t.id(sq("d1")))
            tapMove(t.c, sq("d1"), sq("d5"))
            t.show {
                guard let at = t.places(.armr).first, let seen = t.seen(id) else { return XCTFail("\(name): bare for a moment") }
                XCTAssertLessThan(abs(at.x - seen.x) + abs(at.z - seen.y), 0.02, name)
            }
            let at = t.xz(sq("d5")), seen = try XCTUnwrap(t.places(.armr).first)
            XCTAssertLessThan(abs(seen.x - at.x) + abs(seen.z - at.y), 0.01, name)
        }
    }

    /// A Sanctuary under a piece without glass still breaks in flowers.
    func testSanctuaryKeepsItsOwnBreak() throws {
        let t = Table("k2r4/p7/8/8/8/8/7P/3Q2K1 w - - 0 1", [], viewer: .white) { state, owner in
            state.grantShield(.named("d1"), owner: owner, source: "sanctuaryTiles")
        }
        t.start()
        tapMove(t.c, "h2", "h3")
        t.show()
        tapMove(t.c, "d8", "d1")
        var shards = 0
        t.show { shards = max(shards, t.count(.shard)) }
        t.run(1) { shards = max(shards, t.count(.shard)) }
        XCTAssertEqual(shards, 0)
        XCTAssertEqual(armour(t), 0)
    }
}
