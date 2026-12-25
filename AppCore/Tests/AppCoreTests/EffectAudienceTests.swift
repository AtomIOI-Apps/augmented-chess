import ChessCore
import Foundation
import XCTest
@testable import AppCore

/// Whose opening clips a board plays, after real drafts of the engine.
@MainActor
final class EffectAudienceTests: XCTestCase {
    private static let engine = ChessEngine()
    /// The usual board (no room for Reinforcements: its Pawn waits), and one with room for both players.
    private static let boards: [String?] = [nil, "r1bqkbnr/ppp1pppp/2n5/8/8/5N2/PPPP1PPP/RNBQKB1R w KQkq - 0 1"]
    private static let withPick = EffectRegistry.list.filter { $0.clips[.pick] != nil }.map(\.id)

    private final class Board: EffectHost {
        var projection: MatchProjection
        let viewer: PlayerColor
        var canvas = EffectCanvas(), mood = EffectMood()
        var posed: [PieceID: EffectPiece] = [:]
        var open: Set<Square> = [], heights: [Square: Float] = [:]
        /// Every clip that was drawn, in order.
        var clips: [String] = []
        private(set) var director: EffectDirector!

        init(_ projection: MatchProjection, viewer: PlayerColor, level: EffectLevel) {
            (self.projection, self.viewer) = (projection, viewer)
            director = EffectDirector(host: self, level: level)
            director.watcher = { [unowned self] _, now in for clip in now where !clips.contains(clip) { clips.append(clip) } }
        }
        func effectStage() -> EffectStage? { EffectStage(projection, owner: viewer, viewer: viewer) }
        func effectCamera() -> (eye: SIMD3<Float>, pitch: Float) { ([0, 3.545396, 1.328283], 1.22173) }
        func effectMarkers() -> [SIMD2<Float>] { [] }
        func show(_ canvas: EffectCanvas, mood: EffectMood) { (self.canvas, self.mood) = (canvas, mood) }
        func pose(_ pieces: [EffectPiece], open: Set<Square>) {
            for piece in pieces { posed[piece.id] = piece }
            self.open = open
        }
        func raise(_ tiles: [Square: Float]) { heights = tiles }
        func restore(_ pieces: Set<PieceID>) { for id in pieces { posed[id] = nil } }
        func runClock(_ on: Bool) {}
        func endMood() { mood = EffectMood() }

        func show(_ match: UUID, _ projection: MatchProjection, _ audience: EffectAudience, held: Bool = false) {
            self.projection = projection
            director.update(match: match, batch: MoveAnimationBatch(sequence: 0, events: [], mover: nil), projection: projection,
                            held: held, audience: audience)
            director.settled(moving: false)
        }
        func run(_ seconds: Double) { for _ in 0..<Int((seconds * 20).rounded()) { director.tick(0.05) } }
    }

    /// A draft in which each player is offered one card (nil: none), before and after both took it.
    private func draft(white: AugmentID?, black: AugmentID?, fen: String?) throws -> (open: MatchState, done: MatchState) {
        var state = try Self.engine.newMatch(makeConfig(makeSetup(), fen: fen, drafts: true))
        guard case .draft(var draft) = state.phase else { throw XCTSkip("no draft") }
        for (color, card) in [(PlayerColor.white, white), (.black, black)] {
            draft[color].offers = card.map { [DraftSlot(current: $0)] } ?? []
            draft[color].locked = card == nil
        }
        state.phase = .draft(draft)
        let open = state
        for (color, card) in [(PlayerColor.white, white), (.black, black)] where card != nil {
            try Self.engine.apply(.draftPick(slot: 0), by: color, to: &state)
        }
        XCTAssertNil(state.draft)
        return (open, state)
    }

    /// The board of one player who sees the draft close; `held` for a moment under its panel.
    private func watch(_ states: (open: MatchState, done: MatchState), _ audience: EffectAudience, seat: PlayerColor,
                       level: EffectLevel = .full) -> Board {
        let match = UUID(), board = Board(Self.engine.projection(states.open, viewer: seat), viewer: seat, level: level)
        board.show(match, board.projection, audience)
        let done = Self.engine.projection(states.done, viewer: seat)
        board.show(match, done, audience, held: true)
        board.show(match, done, audience)
        return board
    }

    private func assertSame(_ a: Board, _ b: Board, _ name: String, line: UInt = #line) {
        XCTAssertEqual(a.canvas.batches, b.canvas.batches, "\(name): looks", line: line)
        XCTAssertEqual(a.canvas.figures, b.canvas.figures, "\(name): figures", line: line)
        XCTAssertEqual(a.posed, b.posed, "\(name): pieces", line: line)
        XCTAssertEqual(a.open, b.open, "\(name): open squares", line: line)
        XCTAssertEqual(a.heights, b.heights, "\(name): heights", line: line)
        XCTAssertEqual(a.mood, b.mood, "\(name): dusk and push", line: line)
    }

    private func assertAtRest(_ board: Board, _ name: String, line: UInt = #line) {
        XCTAssertFalse(board.director.isRunning, name, line: line)
        XCTAssertFalse(board.director.isBusy, name, line: line)
        XCTAssertTrue(board.posed.isEmpty, "\(name) keeps a piece", line: line)
        XCTAssertEqual(board.mood, EffectMood(), name, line: line)
    }

    /// Every card, both seats, at full and with Reduce Motion.
    private func everyCard(_ body: (AugmentID, PlayerColor, EffectLevel, String?, String) throws -> Void) rethrows {
        XCTAssertEqual(Self.withPick.count, 21)
        for card in Self.withPick {
            for seat in PlayerColor.allCases {
                for level in [EffectLevel.full, .still] {
                    for (n, fen) in Self.boards.enumerated() where n == 0 || card == "reinforcements" {
                        try body(card, seat, level, fen, "\(card.rawValue), seat \(seat), \(level), board \(n)")
                    }
                }
            }
        }
    }

    // MARK: Online

    func testOnlineTheOtherPlayersPickIsJustThere() throws {
        try everyCard { card, seat, level, fen, name in
            let states = try draft(white: seat == .white ? nil : card, black: seat == .white ? card : nil, fen: fen)
            let online = watch(states, EffectAudience(isOnline: true, viewer: seat), seat: seat, level: level)
            assertAtRest(online, name)
            // At once what a player sees who comes to the finished draft.
            let fresh = Board(Self.engine.projection(states.done, viewer: seat), viewer: seat, level: level)
            fresh.show(UUID(), fresh.projection, EffectAudience(isOnline: true, viewer: seat))
            assertSame(online, fresh, "\(name), at once")
            for effect in online.projection.effects where effect.kind == .pieceSummoned {
                XCTAssertTrue(online.director.claims(try XCTUnwrap(effect.piece).id), "\(name): the board must not drop it")
            }
            // And the same as after the clip.
            let local = watch(states, EffectAudience(viewer: seat), seat: seat, level: level)
            XCTAssertTrue(local.director.isBusy, name)
            local.run(3)
            online.run(3)
            XCTAssertEqual(local.clips.count, 1, "\(name): \(local.clips)")
            XCTAssertEqual(online.clips, [], name)
            assertAtRest(local, name)
            assertSame(online, local, name)
        }
    }

    func testOnlineYourOwnPickPlays() throws {
        try everyCard { card, seat, level, fen, name in
            let other: AugmentID = card == GlassCannon.id ? "sixfoldCheck" : GlassCannon.id
            for theirs in [card, other] {
                let states = try draft(white: seat == .white ? card : theirs, black: seat == .white ? theirs : card, fen: fen)
                let online = watch(states, EffectAudience(isOnline: true, viewer: seat), seat: seat, level: level)
                XCTAssertTrue(online.director.isBusy, name)
                online.run(5)
                XCTAssertEqual(online.clips.count, 1, "\(name): \(online.clips)")
                XCTAssertTrue(online.clips.allSatisfy { $0.hasPrefix("own.\(card.rawValue):") }, "\(name): \(online.clips)")
                assertAtRest(online, name)
                let fresh = Board(online.projection, viewer: seat, level: level)
                fresh.show(UUID(), fresh.projection, EffectAudience(isOnline: true, viewer: seat))
                fresh.run(5)
                assertSame(online, fresh, "\(name) against \(theirs.rawValue)")
            }
        }
    }

    /// Back in the match while the draft is open: the rule still holds. Back after it: nothing plays.
    func testOnlineAfterARejoin() throws {
        for seat in PlayerColor.allCases {
            let mine = RecombobulatorEffects.id, theirs = ShatteredBoard.id, audience = EffectAudience(isOnline: true, viewer: seat)
            let states = try draft(white: seat == .white ? mine : theirs, black: seat == .white ? theirs : mine, fen: nil)
            let board = watch(states, audience, seat: seat)
            board.run(5)
            XCTAssertEqual(board.clips, ["own.recombobulator:pick"])
            board.show(UUID(), board.projection, audience)
            assertAtRest(board, "rejoined")
        }
    }

    // MARK: On one phone

    func testTheSameCardPlaysOnce() throws {
        try everyCard { card, seat, level, fen, name in
            let states = try draft(white: card, black: card, fen: fen)
            // Nil: two players share the phone, and White's side plays.
            for viewer in [seat, nil] {
                let board = watch(states, EffectAudience(viewer: viewer), seat: seat, level: level)
                XCTAssertTrue(board.director.isBusy, name)
                board.run(5)
                XCTAssertEqual(board.clips.count, 1, "\(name): \(board.clips)")
                let side = (viewer ?? .white) == seat ? "own" : "other"
                XCTAssertTrue(board.clips.allSatisfy { $0.hasPrefix("\(side).\(card.rawValue):") }, "\(name): \(board.clips)")
                assertAtRest(board, name)
                let fresh = Board(board.projection, viewer: seat, level: level)
                fresh.show(UUID(), fresh.projection, EffectAudience(viewer: viewer))
                fresh.run(5)
                assertSame(board, fresh, name)
            }
        }
    }

    func testDifferentCardsBothPlay() throws {
        try everyCard { card, seat, level, fen, name in
            let other: AugmentID = card == GlassCannon.id ? "sixfoldCheck" : GlassCannon.id
            let states = try draft(white: card, black: other, fen: fen)
            let board = watch(states, EffectAudience(viewer: seat), seat: seat, level: level)
            board.run(5)
            XCTAssertEqual(Set(board.clips.map { $0.split(separator: ":")[0] }),
                           ["\(seat == .white ? "own" : "other").\(card.rawValue)", "\(seat == .black ? "own" : "other").\(other.rawValue)"], name)
            XCTAssertEqual(board.clips.count, 2, name)
            assertAtRest(board, name)
        }
    }

    /// The frame of Shattered Board is one for both: it must not stand there before the clip has drawn it.
    func testTheSharedFrameWaitsForItsClip() throws {
        for seat in PlayerColor.allCases {
            for isOnline in [true, false] {
                let states = try draft(white: ShatteredBoard.id, black: ShatteredBoard.id, fen: nil)
                let board = watch(states, EffectAudience(isOnline: isOnline, viewer: seat), seat: seat)
                let panel = Board(Self.engine.projection(states.open, viewer: seat), viewer: seat, level: .full), match = UUID()
                panel.show(match, panel.projection, EffectAudience(isOnline: isOnline, viewer: seat))
                panel.show(match, board.projection, EffectAudience(isOnline: isOnline, viewer: seat), held: true)
                XCTAssertTrue(panel.canvas.batches.isEmpty, "seat \(seat), under the draft panel")
                let alone = watch(try draft(white: seat == .white ? ShatteredBoard.id : nil, black: seat == .black ? ShatteredBoard.id : nil, fen: nil),
                                  EffectAudience(isOnline: isOnline, viewer: seat), seat: seat)
                for _ in 0..<4 {
                    XCTAssertEqual(board.canvas.batches, alone.canvas.batches, "seat \(seat), online \(isOnline)")
                    board.run(0.3)
                    alone.run(0.3)
                    XCTAssertTrue(board.director.isRunning)
                }
            }
        }
    }

    // MARK: Matches

    func testTheMatchSaysWhoWatches() {
        XCTAssertEqual(duel().effectAudience, EffectAudience())
        XCTAssertEqual(vsBot(white: true).effectAudience, EffectAudience(viewer: .white))
        XCTAssertEqual(vsBot(white: false).effectAudience, EffectAudience(viewer: .black))
        for white in [true, false] {
            var setup = makeSetup(white: white)
            setup.isRemote = true
            XCTAssertEqual(MatchController(setup: setup, settings: GameSettings()).effectAudience,
                           EffectAudience(isOnline: true, viewer: white ? .white : .black))
        }
    }

    /// Only picks: everything later is for both players, online too.
    func testOnlyPicksAreLeftOut() {
        let online = EffectAudience(isOnline: true, viewer: .white)
        for card in EffectRegistry.list {
            for moment in card.clips.keys {
                var cue = card.demo.cue(moment)
                cue.owner = .black
                let isPick = moment == .pick || moment == .extra("waiting")
                XCTAssertEqual(online.plays(cue, among: [cue]), !isPick, "\(card.id.rawValue) \(moment)")
                cue.owner = .white
                XCTAssertTrue(online.plays(cue, among: [cue]))
            }
        }
    }
}
