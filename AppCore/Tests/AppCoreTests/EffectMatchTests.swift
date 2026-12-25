import ChessCore
import Foundation
import XCTest
@testable import AppCore

/// Real moves through the director, on a table that behaves like the 3D board.
@MainActor
final class EffectMatchTests: XCTestCase {
    /// Every cue whose clip was drawn, in order.
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [EffectCue] = []
        func add(_ cue: EffectCue) { lock.withLock { if !list.contains(cue) { list.append(cue) } } }
        var cues: [EffectCue] { lock.withLock { list } }
        var names: Set<String> { Set(cues.map { "\($0.card.rawValue):\($0.moment.name)" }) }
    }

    @MainActor
    private final class Table: EffectHost {
        var projection: MatchProjection
        let viewer: PlayerColor
        var live: [PieceID: EffectPiece] = [:]
        /// The last pose a clip gave a piece, before the board took it back.
        var last: [PieceID: EffectPiece] = [:]
        var held: Set<PieceID> = []
        /// Leaves of the waiting sprout, one number per picture.
        var leaves: [Int] = []
        var jump: Float = 0

        init(_ projection: MatchProjection, viewer: PlayerColor) {
            (self.projection, self.viewer) = (projection, viewer)
            settle()
        }
        var rest: EffectStage { EffectStage(projection, owner: viewer, viewer: viewer) }
        /// The board after a move: everything on its square, new pieces added, taken ones gone.
        func settle() { live = Dictionary(uniqueKeysWithValues: rest.pieces.map { ($0.id, $0) }) }
        func put(_ id: PieceID, _ piece: EffectPiece, x: Float, z: Float) {
            live[id] = EffectPiece(id: id, kind: piece.kind, color: piece.color, x: x, z: z)
        }

        func effectStage() -> EffectStage? {
            var stage = rest
            stage.pieces = live.values.map { EffectPiece(id: $0.id, kind: $0.kind, color: $0.color, x: $0.x, z: $0.z, y: $0.y) }
                .sorted { ($0.z0, $0.x0) < ($1.z0, $1.x0) }
            return stage
        }
        func effectCamera() -> (eye: SIMD3<Float>, pitch: Float) { ([0, 3.545396, 1.328283], 1.22173) }
        func effectMarkers() -> [SIMD2<Float>] { [] }
        func show(_ canvas: EffectCanvas, mood: EffectMood) {
            leaves.append(canvas.batches.filter { $0.mesh == .petal && $0.style == FxLook.leaf }
                .flatMap(\.copies).filter { abs(abs($0.at.z) - 0.511) < 0.001 && abs($0.at.x) < 0.001 }.count)
        }
        func pose(_ pieces: [EffectPiece], open: Set<Square>) {
            for piece in pieces {
                guard let old = live[piece.id] else { continue }
                if old.show, piece.show { jump = max(jump, abs(piece.x - old.x), abs(piece.z - old.z)) }
                (live[piece.id], last[piece.id]) = (piece, piece)
                held.insert(piece.id)
            }
        }
        func restore(_ pieces: Set<PieceID>) {
            func centre(_ v: Float) -> Float { ((v / Fx.square + 3.5).rounded() - 3.5) * Fx.square }
            for id in pieces {
                held.remove(id)
                if let piece = live[id] { put(id, piece, x: centre(piece.x), z: centre(piece.z)) }
            }
        }
        func runClock(_ on: Bool) {}
        func endMood() {}
    }

    private struct Played { let table: Table, director: EffectDirector, log: Log }

    private func run(_ director: EffectDirector, _ seconds: Float) {
        for _ in 0..<Int((seconds * 60).rounded(.up)) { director.tick(1.0 / 60) }
    }

    /// Plays one turn of the side to move in `fen`, as `ChessBoard3DView.animate` does.
    /// `draft`: the next draft opens the moment the move is over.
    private func play(_ cards: [AugmentID], _ fen: String, _ moves: [(String, String)], viewer: PlayerColor, checks: Int = 2,
                      draft: Bool = false, file: StaticString = #filePath, line: UInt = #line) throws -> Played {
        let c = duel(fen: fen), engine = ChessEngine(), owner = c.state.sideToMove
        c.state[player: owner].augments = cards.map { OwnedAugment(id: $0, stage: 0) }
        for card in cards {
            c.state.updateAugment(card, owner: owner) {
                switch card {
                case TwinStep.id, QuickCastling.id: $0.usesRemaining = 1
                case SixfoldCheck.id: $0.counters[SixfoldCheck.counterKey] = checks
                case Reinforcements.id: $0.counters[Reinforcements.waitingKey] = 1
                default: break
                }
            }
        }
        if cards.contains(SanctuaryTiles.id) {
            c.state.placeTile(TileState(.sanctuary, owner: owner, source: SanctuaryTiles.id), at: .named(moves[0].1), owner: owner)
        }
        let table = Table(engine.projection(c.state, viewer: viewer), viewer: viewer), log = Log(), match = UUID()
        let spied = EffectRegistry.cards.mapValues { card in
            CardEffects(id: card.id, owned: card.owned, clips: card.clips.mapValues { clip in
                EffectClip(length: clip.length, lands: clip.lands, turns: clip.turns) { canvas, stage, cue, t in
                    log.add(cue)
                    clip.pose(&canvas, &stage, cue, t)
                }
            }, still: card.still, before: card.before, demo: card.demo)
        }
        let director = EffectDirector(host: table, cards: spied)
        director.update(match: match, batch: c.animationBatch, projection: table.projection, held: false)
        director.settled(moving: false)

        if cards.contains(TwinStep.id) { c.beginTwinStep() }
        for move in moves { tapMove(c, move.0, move.1) }
        let batch = c.animationBatch
        XCTAssertEqual(batch.events.count, moves.count, "the move should be legal", file: file, line: line)
        table.leaves = []
        table.projection = engine.projection(c.state, viewer: viewer)
        director.update(match: match, batch: batch, projection: table.projection, held: false)
        director.settled(moving: true)
        for (step, event) in batch.events.enumerated() {
            if let lands = director.carry(step: step) {
                run(director, lands)
            } else {
                run(director, 0.28)
                let to = table.rest.xz(event.landedOn)
                if let piece = table.live[event.pieceID] { table.put(piece.id, piece, x: to.x, z: to.y) }
            }
            director.landed(step: step)
            if !event.shieldAbsorbed, let id = event.captured?.id { table.live[id] = nil }
            run(director, 0.09)
        }
        for (id, piece) in Dictionary(uniqueKeysWithValues: table.rest.pieces.map { ($0.id, $0) }) where table.live[id] == nil || !table.held.contains(id) {
            table.live[id] = piece
        }
        table.live = table.live.filter { id, _ in table.rest.index(id) != nil }
        if draft {
            director.update(match: match, batch: batch, projection: table.projection, held: true)
            director.settled(moving: false)
            run(director, 0.5)
        }
        director.update(match: match, batch: batch, projection: table.projection, held: false)
        director.settled(moving: false)
        return Played(table: table, director: director, log: log)
    }

    /// Everything is over, and every piece stands visible on its square.
    private func assertAtRest(_ played: Played, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let table = played.table
        XCTAssertFalse(played.director.isRunning, name, file: file, line: line)
        XCTAssertTrue(table.held.isEmpty, "\(name) keeps a piece", file: file, line: line)
        XCTAssertEqual(table.live.count, table.rest.pieces.count, name, file: file, line: line)
        XCTAssertLessThan(table.jump, 0.06, "\(name): a piece jumps", file: file, line: line)
        for piece in table.rest.pieces {
            XCTAssertEqual(table.live[piece.id], piece, "\(name): \(piece.kind)", file: file, line: line)
            guard let last = table.last[piece.id] else { continue }
            XCTAssertTrue(last.show && last.alpha > 0.99, "\(name): the clip leaves \(piece.kind) unseen", file: file, line: line)
            XCTAssertLessThan(max(abs(last.x - piece.x), abs(last.z - piece.z)), 0.005, "\(name): the clip leaves \(piece.kind) beside its square", file: file, line: line)
        }
    }

    private struct Case { let name: String, cards: [AugmentID], white: (String, [(String, String)]), black: (String, [(String, String)]), shown: Set<String>, checks: Int }

    private func check(_ item: Case) throws {
        for (fen, moves) in [item.white, item.black] {
            for viewer in PlayerColor.allCases {
                let name = "\(item.name), \(moves[0].0), seen by \(viewer)"
                let played = try play(item.cards, fen, moves, viewer: viewer, checks: item.checks)
                run(played.director, 3)
                XCTAssertEqual(played.log.names, item.shown, name)
                assertAtRest(played, name)
            }
        }
    }

    func testTwoCardsOnOneMove() throws {
        let takes = (white: ("4k3/8/8/3p4/4P3/8/P7/4K3 w - - 0 1", [("e4", "d5"), ("a2", "a3")]),
                     black: ("4k3/p7/8/4p3/3P4/8/8/4K3 b - - 0 1", [("e5", "d4"), ("a7", "a6")]))
        let ahead = (white: ("4k3/8/8/8/4p3/4P3/8/4K3 w - - 0 1", [("e3", "e4")]), black: ("4k3/8/4p3/4P3/8/8/8/4K3 b - - 0 1", [("e6", "e5")]))
        try check(Case(name: "Twin Step, Bounty Hunter first", cards: ["twinStep", "bountyHunter"], white: takes.white, black: takes.black,
                       shown: ["twinStep:use", "bountyHunter:use"], checks: 0))
        try check(Case(name: "Twin Step, Bounty Hunter second", cards: ["twinStep", "bountyHunter"],
                       white: (takes.white.0, takes.white.1.reversed()), black: (takes.black.0, takes.black.1.reversed()),
                       shown: ["twinStep:use", "bountyHunter:use"], checks: 0))
        try check(Case(name: "Forward March, Sanctuary", cards: ["forwardMarch", "sanctuaryTiles"], white: ahead.white, black: ahead.black,
                       shown: ["forwardMarch:use", "sanctuaryTiles:use"], checks: 0))
        try check(Case(name: "Forward March, Sanctuary, Bounty Hunter", cards: ["forwardMarch", "sanctuaryTiles", "bountyHunter"],
                       white: ahead.white, black: ahead.black, shown: ["forwardMarch:use", "sanctuaryTiles:use", "bountyHunter:use"], checks: 0))
    }

    func testACarriedMoveGivesCheck() throws {
        let step = (white: ("4k3/8/8/8/1B6/8/8/4K3 w - - 0 1", [("b4", "b5")]), black: ("4k3/8/8/1b6/8/8/8/4K3 b - - 0 1", [("b5", "b4")]))
        for (checks, moment) in [(2, "use"), (5, "sixth")] {
            try check(Case(name: "Crossover, check \(checks + 1)", cards: ["crossover", "sixfoldCheck"], white: step.white, black: step.black,
                           shown: ["crossover:use", "sixfoldCheck:\(moment)"], checks: checks))
        }
        try check(Case(name: "Quick Castling, check", cards: ["quickCastling", "sixfoldCheck"],
                       white: ("5k2/8/8/8/8/8/8/4K2R w - - 0 1", [("e1", "h1")]), black: ("4k2r/8/8/8/8/8/8/5K2 b - - 0 1", [("e8", "h8")]),
                       shown: ["quickCastling:use", "sixfoldCheck:use"], checks: 2))
    }

    func testTwinStepKnowsTheOtherPawn() throws {
        let sides = [("4k3/8/8/8/8/8/2P2P2/4K3 w - - 0 1", [("c2", "c4"), ("f2", "f3")], ["f2", "c4"]),
                     ("4k3/2p2p2/8/8/8/8/8/4K3 b - - 0 1", [("c7", "c5"), ("f7", "f6")], ["f7", "c5"])]
        for (fen, moves, others) in sides {
            for viewer in PlayerColor.allCases {
                let played = try play(["twinStep"], fen, moves, viewer: viewer)
                run(played.director, 2)
                XCTAssertEqual(played.log.cues.map(\.squares), others.map { [Square.named($0)] })
                XCTAssertEqual(played.log.cues.map(\.progress?.value), [1, 2])
                assertAtRest(played, moves[0].0)
            }
        }
    }

    /// The sprout stands on the frame until the late clip lifts it off: always one, never none, never two.
    func testTheSproutWaitsForItsClip() throws {
        let plain = [("4k3/8/8/8/8/8/PPPPPPPP/4K3 w - - 0 1", [("a2", "a3")]), ("4k3/pppppppp/8/8/8/8/8/4K3 b - - 0 1", [("a7", "a6")])]
        let march = [("4k3/8/8/8/8/4p3/PPPPPPPP/4K3 w - - 0 1", [("e2", "e3")]), ("4k3/pppppppp/4P3/8/8/8/8/4K3 b - - 0 1", [("e7", "e6")])]
        let cases: [(cards: [AugmentID], fen: String, moves: [(String, String)])] =
            plain.map { (["reinforcements"], $0.0, $0.1) } + march.map { (["reinforcements", "forwardMarch"], $0.0, $0.1) }
        for (cards, fen, moves) in cases {
            for viewer in PlayerColor.allCases {
                for draft in [false, true] {
                    let name = "\(cards.count) cards, \(moves[0].0), seen by \(viewer), draft \(draft)"
                    let played = try play(cards, fen, moves, viewer: viewer, draft: draft), table = played.table
                    XCTAssertGreaterThan(table.leaves.count, 15, name)
                    XCTAssertEqual(Set(table.leaves), [4], "\(name): the sprout while the move plays")
                    let cue = try XCTUnwrap(played.log.cues.first { $0.moment == .extra("late") }, name)
                    XCTAssertEqual(try XCTUnwrap(table.live[try XCTUnwrap(cue.piece)]).show, false, "\(name): the Pawn is not there yet")
                    run(played.director, 2)
                    XCTAssertEqual(table.leaves.last, 0, "\(name): the sprout has left")
                    XCTAssertTrue(table.leaves.allSatisfy { $0 == 4 || $0 == 0 }, "\(name): two sprouts")
                    let gone = try XCTUnwrap(table.leaves.firstIndex(of: 0))
                    XCTAssertFalse(table.leaves[gone...].contains(4), "\(name): the sprout comes back")
                    assertAtRest(played, name)
                }
            }
        }
    }
}
