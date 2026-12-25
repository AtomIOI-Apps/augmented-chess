import ChessCoreTestSupport
import Foundation
import XCTest

@testable import ChessCore

private let e = ChessEngine()
private let shattered = ShatteredBoard.id
/// Kings on inner squares, out of the way of every group.
private let quiet = "8/8/2k5/8/8/5K2/8/8 w - - 0 1"

private func card(_ s: MatchState, _ key: String, _ color: PlayerColor = .white) -> Int {
    s.owned(shattered, by: color)!.counter(key)
}

private func hud(_ s: MatchState, _ color: PlayerColor = .white) -> String? {
    e.catalog.behavior(shattered)!.hudCounter(owner: color, state: s)
}

private func voids(_ s: MatchState) -> Set<String> {
    Set(Square.all.filter { s.tiles[$0.index].kind == .void }.map(\.name))
}

private func cracked(_ s: MatchState, viewer: PlayerColor = .white) -> Set<String> {
    Set(e.projection(s, viewer: viewer).squares.filter { $0.overlays.contains(.cracking) }.map(\.square.name))
}

private func names(_ group: Int) -> Set<String> { Set(ShatteredBoard.squares(inGroup: group).map(\.name)) }

private func effects(_ s: MatchState) -> [String] {
    s.lastEffects.map { "\($0.kind.rawValue) \($0.square?.name ?? "-")\($0.toSquare.map { ">" + $0.name } ?? "")" }
}

/// Plays one quiet turn: the first legal move by a King or Knight to an inner square.
private func idle(_ s: inout MatchState, _ turns: Int = 1, engine: ChessEngine = e) throws {
    for _ in 0..<turns {
        let move = engine.legalActions(s, for: s.sideToMove).first { action in
            guard case .move(let m) = action, let piece = s.position[m.from] else { return false }
            return (piece.kind == .king || piece.kind == .knight) && !m.to.isEdge && s.position[m.to] == nil
        }
        try engine.apply(try XCTUnwrap(move), by: s.sideToMove, to: &s)
    }
}

/// Puts `color`'s card one turn end before the fall of `group`.
private func arm(_ s: inout MatchState, group: Int, _ color: PlayerColor = .white) {
    s.updateAugment(shattered, owner: color) {
        $0.counters[ShatteredBoard.ticksKey] = 5
        $0.counters[ShatteredBoard.crackKey] = group
    }
}

private func fall(
    _ fen: String, group: Int, move: String, white: [AugmentID] = [shattered], black: [AugmentID] = []
) throws -> MatchState {
    var s = try makeState(fen, white: white, black: black)
    arm(&s, group: group)
    play(e, &s, move)
    return s
}

private func king(_ s: MatchState, _ color: PlayerColor) -> String? { s.position.kingSquare(of: color)?.name }

private func canTakeKing(_ s: MatchState) -> Bool {
    e.legalActions(s, for: s.sideToMove).contains { action in
        guard case .move(let m) = action else { return false }
        return s.position[m.to]?.kind == .king
    }
}

final class ShatteredBoardTests: XCTestCase {
    func testTheGroupsCoverTheEdgeOnce() {
        let all = (1...7).flatMap { ShatteredBoard.squares(inGroup: $0) }
        XCTAssertEqual(all.count, 28)
        XCTAssertEqual(Set(all), Set(Square.all.filter(\.isEdge)))
        XCTAssertEqual(names(1), ["a1", "h1", "a8", "h8"])
        XCTAssertEqual(names(4), ["d1", "e1", "d8", "e8"])
        XCTAssertEqual(names(5), ["a2", "h2", "a7", "h7"])
        XCTAssertEqual(names(7), ["a4", "h4", "a5", "h5"])
    }

    func testDefinition() throws {
        let b = try XCTUnwrap(e.catalog.behavior(shattered))
        XCTAssertEqual(b.definition.tier, .prismatic)
        XCTAssertEqual(b.definition.params, ["turns": 3, "warning": 1, "collapses": 3])
        XCTAssertFalse(b.modifiesMoves)
    }

    /// The crack shows for the third full turn, the squares fall at its end, and so on three times.
    func testTimingAfterPicksAtEachStage() throws {
        for picked in [0, 7, 14] {
            var s = try makeState(quiet)
            s.turnsTaken = 2 * picked
            acquire(shattered, by: .white, state: &s)
            var groups: [Int] = []
            for collapse in 1...3 {
                for (ply, counter) in [(1, "3"), (2, "2"), (3, "2")] {
                    try idle(&s)
                    XCTAssertEqual(hud(s), counter, "\(picked) \(collapse) ply \(ply)")
                    XCTAssertEqual(cracked(s), [])
                    XCTAssertEqual(s.lastEffects, [])
                }
                try idle(&s)
                let group = card(s, ShatteredBoard.crackKey)
                XCTAssertFalse(groups.contains(group))
                groups.append(group)
                XCTAssertEqual(s.turnsTaken, 2 * (picked + 3 * collapse - 1))
                XCTAssertEqual(effects(s).map { String($0.dropLast(3)) }, Array(repeating: "tileCracked", count: 4))
                XCTAssertEqual(Set(s.lastEffects.compactMap(\.square?.name)), names(group))
                XCTAssertEqual(hud(s), "Cracking")
                XCTAssertEqual(cracked(s), names(group))
                XCTAssertEqual(cracked(s, viewer: .black), names(group))
                try idle(&s)
                XCTAssertEqual(cracked(s), names(group))
                XCTAssertEqual(voids(s).count, 4 * (collapse - 1))
                try idle(&s)
                XCTAssertEqual(voids(s), Set(groups.flatMap { names($0) }))
                XCTAssertEqual(cracked(s), [])
                XCTAssertEqual(hud(s), collapse < 3 ? "3" : nil)
                assertHealthy(e, s)
            }
            // Never a fourth, and never expiring.
            try idle(&s, 14)
            XCTAssertEqual(voids(s).count, 12)
            XCTAssertNil(hud(s))
            XCTAssertEqual(cracked(s), [])
        }
    }

    func testEverySeedLeavesTwoPromotionSquaresPerSide() throws {
        var backRankHit = false
        for seed in UInt64(0)..<60 {
            var s = try makeState(quiet)
            s.config.seed = MatchSeed(seed)
            acquire(shattered, by: .white, state: &s)
            try idle(&s, 24)
            XCTAssertEqual(voids(s).count, 12, "seed \(seed)")
            XCTAssertEqual(card(s, ShatteredBoard.fallenKey).nonzeroBitCount, 3)
            for rank in [0, 7] {
                let left = (0..<8).filter { s.tiles[Square(file: $0, rank: rank)!.index].kind != .void }.count
                XCTAssertGreaterThanOrEqual(left, 2)
                if left < 8 { backRankHit = true }
            }
        }
        XCTAssertTrue(backRankHit)
    }

    func testADraftAtTheSameMomentOpensAfterTheCollapse() throws {
        var config = MatchConfig(seed: MatchSeed(3))
        config.draft.stagesAfterFullTurns = [3]
        config.startFEN = quiet
        var s = try draftEngine.newMatch(config)
        acquire(shattered, by: .white, state: &s, engine: draftEngine)
        try idle(&s, 6, engine: draftEngine)
        XCTAssertNotNil(s.draft)
        XCTAssertEqual(voids(s).count, 4)
        XCTAssertEqual(effects(s).filter { $0.hasPrefix("tileCollapsed") }.count, 4)
    }

    func testPiecesAreDestroyedShieldOrNotWithoutCredit() throws {
        var s = try makeState("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1", white: [shattered], black: [BountyHunter.id])
        s.updateStatus(s.position[sq("a1")]!.id) { $0.shield = 1 }
        arm(&s, group: 1)
        play(e, &s, "e1e2")
        for square in ["a1", "h1", "a8", "h8"] { XCTAssertNil(s.position[sq(square)], square) }
        XCTAssertEqual(s.position.castling, [])
        XCTAssertEqual(s[player: .white].captured, [])
        XCTAssertEqual(s[player: .black].captured, [])
        XCTAssertEqual(s[player: .black].augment(BountyHunter.id)?.counters ?? [:], [:])
        XCTAssertEqual(
            effects(s),
            ["a1", "h1", "a8", "h8"].map { "pieceDestroyed \($0)" }
                + ["a1", "h1", "a8", "h8"].map { "tileCollapsed \($0)" })
        assertHealthy(e, s)
    }

    func testVoidsReplaceGhostsAndSanctuariesAndStay() throws {
        var s = try makeState(quiet, white: [shattered])
        s.tiles[sq("a4").index] = TileState(.ghost, source: PhantomCavalry.id, expiresAtTurn: 2)
        s.tiles[sq("h5").index] = TileState(.sanctuary, owner: .white, source: SanctuaryTiles.id)
        arm(&s, group: 7)
        var picture = BoardPicture(s)
        play(e, &s, "f3e3")
        picture.repaint(events: s.lastEvents, effects: s.lastEffects, turnsTaken: s.turnsTaken)
        XCTAssertEqual(picture, BoardPicture(s))
        try idle(&s, 4)
        XCTAssertEqual(voids(s), names(7))
        for square in names(7) { XCTAssertNil(s.tiles[sq(square).index].expiresAtTurn) }
    }

    func testAPushedKingPrefersInnerThenStraight() throws {
        let s = try fall("8/8/2k5/8/8/8/8/4K3 w - - 0 1", group: 4, move: "e1d1")
        // d1 falls: d2 is straight ahead and inner.
        XCTAssertEqual(king(s, .white), "d2")
        XCTAssertEqual(effects(s).last, "kingDisplaced d1>d2")
        XCTAssertEqual(s.kingCaptureBanTurns, 1)
        assertHealthy(e, s)
    }

    func testACrowdedKingGoesFurtherAndNeverIntoAFallingSquare() throws {
        // From a2 the edge square a1 beats anything two away.
        let near = try fall("8/8/2k5/8/8/PP6/KP6/1N4N1 w - - 0 1", group: 5, move: "g1f3")
        XCTAssertEqual(king(near, .white), "a1")
        // Every neighbour is taken; c2 is two away, inner and straight.
        let full = try fall("8/8/2k5/8/8/PP6/KP6/NN4N1 w - - 0 1", group: 5, move: "g1f3")
        XCTAssertEqual(king(full, .white), "c2")
        // e1 is free and next to d1, but falls with it.
        let falling = try fall("8/8/2k5/8/8/8/2PPP3/2NK3N w - - 0 1", group: 4, move: "h1g3")
        XCTAssertEqual(king(falling, .white), "d3")
        // Inner squares two away and none straight: the lowest square number.
        let corner = try fall("6NK/6PP/8/2k5/8/8/1N6/8 w - - 0 1", group: 1, move: "b2d3")
        XCTAssertEqual(king(corner, .white), "f6")
    }

    func testBothKingsAtOnceWhiteFirst() throws {
        let s = try fall("4k3/8/8/8/8/8/8/4K3 w - - 0 1", group: 4, move: "e1d1")
        XCTAssertEqual(king(s, .white), "d2")
        XCTAssertEqual(king(s, .black), "e7")
        XCTAssertEqual(effects(s).suffix(2), ["kingDisplaced d1>d2", "kingDisplaced e8>e7"])
        XCTAssertEqual(
            effects(s).map { String($0.prefix(while: { $0 != " " })) },
            Array(repeating: "tileCollapsed", count: 4) + Array(repeating: "kingDisplaced", count: 2))
        assertHealthy(e, s)
    }

    func testEffectsAreDestroyedThenCollapsedThenDisplaced() throws {
        let s = try fall("4k3/8/8/8/8/8/8/3QK3 w - - 0 1", group: 4, move: "e1f2")
        XCTAssertEqual(
            s.lastEffects.map(\.kind),
            [.pieceDestroyed] + Array(repeating: .tileCollapsed, count: 4) + [.kingDisplaced])
    }

    /// "Safe for one turn": the very next player may not take any King, the one after may.
    func testAPushedKingIsSafeForExactlyOneTurn() throws {
        // As in play, at the end of Black's move: White may take Black's King only a turn later.
        var black = try fall("4k3/8/8/8/p7/8/3R4/7K b - - 0 1", group: 4, move: "e8d8")
        XCTAssertEqual(king(black, .black), "d7")
        XCTAssertFalse(canTakeKing(black))
        play(e, &black, "h1g1")
        play(e, &black, "a4a3")
        XCTAssertTrue(canTakeKing(black))
        // The same for White's King, with the fall at the end of White's move.
        var white = try fall("8/1p1r4/6k1/8/8/8/P7/4K3 w - - 0 1", group: 4, move: "e1d1")
        XCTAssertEqual(king(white, .white), "d2")
        XCTAssertFalse(canTakeKing(white))
        play(e, &white, "b7b6")
        play(e, &white, "a2a3")
        XCTAssertTrue(canTakeKing(white))
    }

    func testNoPushNoBan() throws {
        let s = try fall(quiet, group: 1, move: "f3e3")
        XCTAssertEqual(s.kingCaptureBanTurns, 0)
    }

    func testBothPlayersShareOneSchedule() throws {
        var one = try makeState(quiet)
        acquire(shattered, by: .white, state: &one)
        var two = one
        acquire(shattered, by: .black, state: &two)
        for _ in 0..<18 {
            try idle(&one)
            try idle(&two)
            XCTAssertEqual(voids(two), voids(one))
            XCTAssertEqual(cracked(two), cracked(one))
            XCTAssertEqual(two.lastEffects, one.lastEffects)
            XCTAssertEqual(hud(two, .black), hud(two, .white))
            XCTAssertEqual(hud(two, .white), hud(one))
        }
        XCTAssertEqual(two.owned(shattered, by: .black)?.counters ?? [:], [:])
        // The earlier pick keeps the schedule, even Black's.
        var later = try makeState(quiet, black: [shattered])
        later[player: .white].augments = [OwnedAugment(id: shattered, stage: 1)]
        try idle(&later, 4)
        XCTAssertNotEqual(card(later, ShatteredBoard.crackKey, .black), 0)
        XCTAssertEqual(card(later, ShatteredBoard.crackKey, .white), 0)
    }

    func testTheSameSeedGivesTheSameCracks() throws {
        var seen: Set<Int> = []
        for seed in UInt64(0)..<60 {
            var groups: [Int] = []
            for _ in 0..<2 {
                var s = try makeState(quiet, white: [shattered])
                s.config.seed = MatchSeed(seed)
                try idle(&s, 4)
                groups.append(card(s, ShatteredBoard.crackKey))
            }
            XCTAssertEqual(groups[0], groups[1])
            seen.insert(groups[0])
        }
        XCTAssertEqual(seen, Set(1...7))
    }

    func testAFallingEnPassantSquareIsCleared() throws {
        let s = try fall("4k3/p7/8/1P6/8/8/8/4K3 b - - 0 1", group: 6, move: "a7a5")
        XCTAssertNil(s.position.enPassant)
        XCTAssertNotNil(s.position[sq("a5")])
        XCTAssertNil(e.resolveMove(s, from: sq("b5"), to: sq("a6")))
        assertHealthy(e, s)
    }

    func testAVoidOnThePathStopsCastling() throws {
        let s = try fall("4k3/8/8/8/8/8/8/R3K2R b KQ - 0 1", group: 2, move: "e8e7")
        XCTAssertEqual(voids(s), ["b1", "g1", "b8", "g8"])
        XCTAssertNil(e.resolveMove(s, from: sq("e1"), to: sq("g1")))
        XCTAssertNil(e.resolveMove(s, from: sq("e1"), to: sq("c1")))
        assertHealthy(e, s)
    }

    func testReturningAndNewPiecesSkipVoids() throws {
        var s = try makeState(quiet, white: [shattered])
        for file in 0..<8 where file != 4 { s.tiles[Square(file: file, rank: 1)!.index] = TileState(.void) }
        XCTAssertEqual(s.reinforcementSquare(for: .white)?.name, "e2")
        s.tiles[sq("e2").index] = TileState(.void)
        XCTAssertNil(s.reinforcementSquare(for: .white))
    }

    func testAPlayerWithNoMoveAfterTheCollapseLoses() throws {
        var s = try makeState("8/8/8/8/1k6/8/8/5K2 w - - 0 1", white: [shattered])
        for square in ["a3", "b3", "c3", "c4", "c5", "b5"] { s.tiles[sq(square).index] = TileState(.void) }
        arm(&s, group: 7)
        play(e, &s, "f1e2")
        XCTAssertEqual(s.outcome, MatchOutcome(winner: .white, reason: .noLegalAction))
    }

    func testARulesOneViewHasNoNewOverlayKey() throws {
        let s = try makeState(quiet)
        let data = try JSONEncoder().encode(e.projection(s, viewer: .white))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("cracking"))
    }
}

/// Random matches until the card is picked in drafts. `SOAK=1` runs 500 per card list.
final class ShatteredBoardSoakTests: XCTestCase {
    func testRandomMatchesStayValidAndShatterTheBoard() throws {
        let games = ProcessInfo.processInfo.environment["SOAK"] == "1" ? 500 : 40
        for (name, engine) in [("standard", e), ("fuzz", ChessEngine(catalog: TestAugments.fuzzCatalog()))] {
            var owned = 0
            var crackedIn = 0
            var collapsedIn = 0
            var pushedIn = 0
            var stuck = 0
            var stuckAfterCollapse = 0
            for seed in 0..<games {
                let report = RandomGame.play(engine: engine, seed: 60_000 + UInt64(seed), maxPlies: 250)
                XCTAssertEqual(report.violations, [], "\(name) seed \(seed)")
                let s = report.state
                let has = PlayerColor.allCases.contains { s.owned(shattered, by: $0) != nil }
                if has {
                    owned += 1
                    if report.effectCounts[.tileCracked, default: 0] > 0 { crackedIn += 1 }
                    if PlayerColor.allCases.contains(where: {
                        s.owned(shattered, by: $0)?.counter(ShatteredBoard.fallenKey) ?? 0 != 0
                    }) {
                        collapsedIn += 1
                    }
                    if report.effectCounts[.kingDisplaced, default: 0] > 0 { pushedIn += 1 }
                    if s.outcome?.reason == .noLegalAction {
                        stuck += 1
                        if s.lastEffects.contains(where: { $0.kind == .tileCollapsed && $0.source == shattered }) {
                            stuckAfterCollapse += 1
                        }
                    }
                }
                if name == "standard" { XCTAssertLessThanOrEqual(voids(s).count, 12) }
                if seed % max(1, games / 50) == 0 {
                    XCTAssertEqual(try engine.replay(config: s.config, log: s.log), s, "\(name) seed \(seed)")
                    XCTAssertEqual(
                        RandomGame.play(engine: engine, seed: 60_000 + UInt64(seed), maxPlies: 250).state, s)
                }
            }
            print(
                "soak \(name): \(games) games; shatteredBoard owned in \(owned), cracked in \(crackedIn), collapsed in "
                    + "\(collapsedIn), pushed a King in \(pushedIn), no legal action in \(stuck) "
                    + "(\(stuckAfterCollapse) right after a collapse)")
            for triggered in [owned, crackedIn, collapsedIn] { XCTAssertGreaterThan(triggered, 0, name) }
        }
    }
}
