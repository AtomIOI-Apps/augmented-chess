import ChessCore
import ChessCoreTestSupport
import Foundation
import XCTest

private let toll = NecromancersToll.id
private let swap = VanguardSwap.id
private let e = ChessEngine()

private func souls(_ s: MatchState, _ color: PlayerColor = .white) -> Int {
    s.owned(toll, by: color)?.counter(NecromancersToll.soulsKey) ?? 0
}

private func fallen(_ kinds: [PieceKind], _ color: PlayerColor = .white) -> [Piece] {
    kinds.enumerated().map { Piece($0.element, color, id: 900 + $0.offset) }
}

private func summoned(_ s: MatchState) -> [String] {
    s.lastEffects.filter { $0.kind == .pieceSummoned }.map { "\($0.piece!.kind) \($0.square!.name)" }
}

private func effects(_ s: MatchState) -> [GameEffect.Kind] { s.lastEffects.map(\.kind) }

private func swaps(_ s: MatchState, _ engine: ChessEngine = e) -> [String] {
    engine.legalActions(s, for: s.sideToMove).compactMap {
        if case .ability(let a) = $0, a.source == swap { return a.squares.map(\.name).joined() }
        return nil
    }
}

private func doSwap(
    _ s: inout MatchState, _ a: String, _ b: String, file: StaticString = #filePath, line: UInt = #line
) throws {
    let action = Action.ability(AbilityActivation(source: swap, squares: [sq(a), sq(b)]))
    try e.apply(action, by: s.sideToMove, to: &s)
    assertHealthy(e, s, file: file, line: line)
}

final class NecromancersTollTests: XCTestCase {
    /// White captures on d5 with a Knight; `souls` captures are already counted.
    private func capture(
        souls: Int, fallen kinds: [PieceKind], fen: String = "7k/8/8/3p4/8/2N5/8/6K1 w - - 0 1"
    ) throws -> MatchState {
        var s = try makeState(fen, white: [toll])
        s.updateAugment(toll, owner: .white) { $0.counters[NecromancersToll.soulsKey] = souls }
        s[player: .black].captured = fallen(kinds)
        play(e, &s, "c3d5")
        assertHealthy(e, s)
        return s
    }

    func testTheFourthCaptureReturnsTheBestPiece() throws {
        let third = try capture(souls: 2, fallen: [.rook])
        XCTAssertEqual(souls(third), 3)
        XCTAssertEqual(summoned(third), [])
        XCTAssertEqual(e.catalog.behavior(toll)?.hudCounter(owner: .white, state: third), "3/4")

        let fourth = try capture(souls: 3, fallen: [.knight, .rook, .bishop])
        XCTAssertEqual(summoned(fourth), ["r a1"])
        XCTAssertEqual(effects(fourth), [.pieceSummoned])
        XCTAssertEqual(fourth.lastEffects.first?.source, toll)
        XCTAssertEqual(fourth.lastEffects.first?.step, 1)
        XCTAssertEqual(souls(fourth), 0)
        XCTAssertEqual(fourth[player: .black].captured.map(\.kind), [.knight, .bishop])
        XCTAssertFalse(fourth.position.castling.contains(.queenside(.white)))

        XCTAssertEqual(summoned(try capture(souls: 3, fallen: [.knight, .bishop])), ["b c1"])
        XCTAssertEqual(summoned(try capture(souls: 3, fallen: [.knight])), ["n b1"])
        XCTAssertEqual(souls(try capture(souls: 4, fallen: [.rook])), 1)
    }

    func testPawnsAndQueensNeverReturn() throws {
        var s = try capture(souls: 3, fallen: [.queen, .pawn])
        XCTAssertEqual(summoned(s), [])
        XCTAssertEqual(souls(s), 4)
        XCTAssertEqual(e.catalog.behavior(toll)?.hudCounter(owner: .white, state: s), "Waiting")
        XCTAssertEqual(
            e.catalog.behavior(toll)?.hudProgress(owner: .white, state: s), HUDProgress(value: 4, goal: 4))
        // Black's turn pays nothing; the end of White's next turn does.
        s[player: .black].captured.append(contentsOf: fallen([.knight]))
        play(e, &s, "h8g8")
        XCTAssertEqual(summoned(s), [])
        play(e, &s, "g1h1")
        XCTAssertEqual(summoned(s), ["n b1"])
    }

    func testSquareChoice() throws {
        // Both Knight squares are taken: nearest the centre, then the lower file.
        let knight = try capture(souls: 3, fallen: [.knight], fen: "7k/8/8/3p4/8/2N5/8/1B4BK w - - 0 1")
        XCTAssertEqual(summoned(knight), ["n d1"])
        // Full back rank: the 2nd rank.
        let second = try capture(souls: 3, fallen: [.rook], fen: "7k/8/8/3p4/8/2N5/8/RNBQKBNR w - - 0 1")
        XCTAssertEqual(summoned(second), ["r d2"])
        XCTAssertEqual(second.position.castling.rawValue, 0)
    }

    func testBothRanksFullWaits() throws {
        var s = try capture(
            souls: 3, fallen: [.rook], fen: "7k/8/8/3p4/8/2N5/PPPPPPPP/RNBQKBNR w - - 0 1")
        XCTAssertEqual(summoned(s), [])
        play(e, &s, "h8g8")
        play(e, &s, "e2e4")
        XCTAssertEqual(summoned(s), ["r e2"])
        XCTAssertEqual(souls(s), 0)
    }

    func testVoidAndGhostSquaresAreSkipped() throws {
        var s = try makeState("7k/8/8/3p4/8/2N5/8/6K1 w - - 0 1", white: [toll])
        s.updateAugment(toll, owner: .white) { $0.counters[NecromancersToll.soulsKey] = 3 }
        s[player: .black].captured = fallen([.rook])
        s.placeTile(TileState(.void), at: sq("a1"), owner: .white)
        s.placeTile(TileState(.ghost, owner: .black, expiresAtTurn: 9), at: sq("h1"), owner: .black)
        play(e, &s, "c3d5")
        XCTAssertEqual(summoned(s), ["r d1"])
    }

    func testEnPassantCountsAbsorbedAndEarlierCapturesDoNot() throws {
        var s = try makeState("7k/8/8/3pP3/8/8/8/6K1 w - d6 0 1", white: [toll])
        play(e, &s, "e5d6")
        XCTAssertEqual(souls(s), 1)

        var shielded = try makeState("7k/8/8/3p4/8/2N5/8/6K1 w - - 0 1", white: [toll])
        shielded.grantShield(sq("d5"), owner: .black, source: nil)
        play(e, &shielded, "c3d5")
        XCTAssertEqual(souls(shielded), 0)

        var late = try makeState("7k/8/8/3p4/8/2N5/8/6K1 w - - 0 1")
        play(e, &late, "c3d5")
        acquire(toll, by: .white, state: &late)
        XCTAssertEqual(souls(late), 0)
    }

    func testAReturningPieceGivesACheckThatCountsForSixfold() throws {
        var s = try makeState("k7/8/8/3p4/8/2N5/8/6K1 w - - 0 1", white: [toll, SixfoldCheck.id])
        s.updateAugment(toll, owner: .white) { $0.counters[NecromancersToll.soulsKey] = 3 }
        s[player: .black].captured = fallen([.rook])
        play(e, &s, "c3d5")
        XCTAssertEqual(summoned(s), ["r a1"])
        XCTAssertEqual(s.owned(SixfoldCheck.id, by: .white)?.counters.values.reduce(0, +), 1)
    }
}

final class VanguardSwapTests: XCTestCase {
    func testReadyAtOnceAndAgainOnTheFifthTurn() throws {
        var s = try makeState("7k/8/8/8/8/8/8/1NB3K1 w - - 0 1")
        acquire(swap, by: .white, state: &s)
        XCTAssertEqual(swaps(s), ["b1c1"])
        XCTAssertEqual(e.catalog.behavior(swap)?.hudCounter(owner: .white, state: s), "Ready")
        try doSwap(&s, "b1", "c1")
        XCTAssertEqual(s.position[sq("b1")]?.kind, .bishop)
        XCTAssertEqual(s.position[sq("c1")]?.kind, .knight)
        XCTAssertEqual(s.lastEvents, [])
        XCTAssertEqual(effects(s), [.piecesSwapped])
        XCTAssertEqual(e.catalog.behavior(swap)?.hudCounter(owner: .white, state: s), "3")
        // Turns 2 to 4.
        for (black, white) in [("h8g8", "g1h1"), ("g8h8", "h1g1"), ("h8g8", "g1h1")] {
            play(e, &s, black)
            XCTAssertEqual(swaps(s), [])
            play(e, &s, white)
        }
        play(e, &s, "g8h8")
        XCTAssertEqual(swaps(s), ["b1c1"])
    }

    func testPairsSkipSameKindsAndKeepPawnsOffTheEndRanks() throws {
        // a1/b1 are two Rooks, d1/d2 and e1/e2 would put a Pawn on the 1st rank.
        let s = try makeState("7k/8/8/8/8/8/3PP3/RR1NK3 w - - 0 1", white: [swap])
        XCTAssertEqual(swaps(s), ["d1e1"])
        let seventh = try makeState("1R5k/P7/8/8/8/8/8/6K1 w - - 0 1", white: [swap])
        XCTAssertEqual(swaps(seventh), [])
    }

    func testKingAndRookSwapsDropTheRightCastlingRights() throws {
        let fen = "4k3/8/8/8/8/8/8/RN2KB1R w KQ - 0 1"
        var rook = try makeState(fen, white: [swap])
        try doSwap(&rook, "a1", "b1")
        XCTAssertFalse(rook.position.castling.contains(.queenside(.white)))
        XCTAssertTrue(rook.position.castling.contains(.kingside(.white)))
        var king = try makeState(fen, white: [swap])
        try doSwap(&king, "e1", "f1")
        XCTAssertEqual(king.position.castling.rawValue, 0)

        var quick = try makeState("4k3/8/8/8/8/8/8/4KB1R w K - 0 1", white: [swap, QuickCastling.id])
        try doSwap(&quick, "e1", "f1")
        play(e, &quick, "e8d8")
        XCTAssertTrue(
            e.legalActions(quick, for: .white).contains {
                if case .move(let m) = $0 { return m.flag == .quickCastle }
                return false
            })
    }

    func testShieldAndCrownTravelAndEnPassantIsCleared() throws {
        var s = try makeState("7k/8/8/1NpP4/8/8/8/6K1 w - c6 0 1", white: [swap])
        s.grantShield(sq("d5"), owner: .white, source: nil)
        s.markHeir(sq("d5"), owner: .white, source: HeirApparent.id)
        let id = try XCTUnwrap(s.position[sq("d5")]?.id)
        s[player: .white].augments.append(OwnedAugment(id: HeirApparent.id, stage: 0))
        // c5 is Black's, so b5 has no neighbour; put the Knight beside the Pawn.
        s.position[sq("e5")] = s.position[sq("b5")]
        s.position[sq("b5")] = nil
        try doSwap(&s, "d5", "e5")
        XCTAssertEqual(s.position[sq("e5")]?.id, id)
        XCTAssertEqual(s.status(of: id).shield, 1)
        XCTAssertTrue(s.status(of: id).isHeir)
        XCTAssertNil(s.position.enPassant)
    }

    func testSanctuaryShieldAndOpenedCheckAtTurnEnd() throws {
        var s = try makeState("k7/8/8/8/8/8/8/RN4K1 w - - 0 1", white: [swap, SanctuaryTiles.id, SixfoldCheck.id])
        s.placeTile(TileState(.sanctuary, owner: .white, source: SanctuaryTiles.id), at: sq("b1"), owner: .white)
        s.placeTile(TileState(.void), at: sq("h8"), owner: .white)
        try doSwap(&s, "a1", "b1")
        XCTAssertEqual(effects(s), [.piecesSwapped, .shieldGained, .sanctuaryUsed])
        // The Rook left the a-file: no check. Swapping it back opens one.
        XCTAssertEqual(s.owned(SixfoldCheck.id, by: .white)?.counters.values.reduce(0, +), 0)
        var open = try makeState("k7/8/8/8/8/8/8/NR4K1 w - - 0 1", white: [swap, SixfoldCheck.id])
        try doSwap(&open, "a1", "b1")
        XCTAssertEqual(open.owned(SixfoldCheck.id, by: .white)?.counters.values.reduce(0, +), 1)
    }

    func testOneIncrement() throws {
        var s = try makeState(
            "7k/8/8/8/8/8/8/1NB3K1 w - - 0 1", white: [swap], clock: ClockConfig(initialMs: 10_000, incrementMs: 500))
        try doSwap(&s, "b1", "c1")
        XCTAssertEqual(s[player: .white].clockMs, 10_500)
    }

    func testCheckLegalityDropsSwapsThatExposeTheKing() throws {
        var rules = RuleConfig()
        rules.enforceCheckLegality = true
        // The Bishop on b1 blocks the Rook's line to the King on c1.
        let s = try makeState("7k/8/8/8/8/8/1N6/rBK5 w - - 0 1", rules: rules, white: [swap])
        XCTAssertEqual(swaps(s), ["b1b2"])
    }
}

/// Random matches with the new cards. `SOAK=1` plays the full 500 per catalog.
final class TollSwapSoakTests: XCTestCase {
    func testRandomMatchesStayValidAndUseBothCards() throws {
        let games = ProcessInfo.processInfo.environment["SOAK"] == "1" ? 500 : 30
        for (name, engine) in [("standard", e), ("fuzz", ChessEngine(catalog: TestAugments.fuzzCatalog()))] {
            var owned: [AugmentID: Int] = [:]
            var triggeredIn: [AugmentID: Int] = [:]
            var returns = 0
            var swapped = 0
            for seed in 0..<games {
                let report = RandomGame.play(engine: engine, seed: 30_000 + UInt64(seed), maxPlies: 250)
                XCTAssertEqual(report.violations, [], "\(name) seed \(seed)")
                let s = report.state
                for card in Set(PlayerColor.allCases.flatMap { s[player: $0].augments.map(\.id) }) {
                    owned[card, default: 0] += 1
                }
                var used = 0
                for entry in s.log {
                    if case .action(_, .ability(let a), _) = entry, a.source == swap { used += 1 }
                }
                var back = 0
                for color in PlayerColor.allCases where s.owned(toll, by: color) != nil {
                    if s.owned(toll, by: color)?.counters["paidTurn"] != nil { back += 1 }
                }
                swapped += used
                returns += back
                if used > 0 { triggeredIn[swap, default: 0] += 1 }
                if back > 0 { triggeredIn[toll, default: 0] += 1 }
                if seed % max(1, games / 50) == 0 {
                    XCTAssertEqual(try engine.replay(config: s.config, log: s.log), s, "\(name) seed \(seed)")
                    XCTAssertEqual(
                        RandomGame.play(engine: engine, seed: 30_000 + UInt64(seed), maxPlies: 250).state, s)
                }
            }
            print(
                "soak \(name): \(games) games; necromancersToll owned in \(owned[toll, default: 0]), a piece "
                    + "returned in \(triggeredIn[toll, default: 0]) games (\(returns) players); vanguardSwap owned in "
                    + "\(owned[swap, default: 0]), \(swapped) swaps in \(triggeredIn[swap, default: 0]) games")
            for card in [toll, swap] {
                XCTAssertGreaterThan(owned[card, default: 0], 0, "\(name) \(card.rawValue)")
                XCTAssertGreaterThan(triggeredIn[card, default: 0], 0, "\(name) \(card.rawValue)")
            }
        }
    }
}
