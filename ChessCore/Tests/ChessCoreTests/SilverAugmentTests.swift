@testable import ChessCore
import ChessCoreTestSupport
import XCTest

private let engine = ChessEngine()

private func acquire(_ id: AugmentID, _ owner: PlayerColor, _ s: inout MatchState) {
    var rng = DeterministicRNG(seed: s.config.seed, purpose: .augmentAcquire, owner.rawValue)
    engine.catalog.behavior(id)!.onAcquire(owner: owner, state: &s, rng: &rng)
}

private func targets(_ s: MatchState, _ from: String) -> Set<String> {
    Set(moves(engine, s, from: from).map(\.to.name))
}

private func augmentTargets(_ s: MatchState, _ from: String, _ id: AugmentID) -> Set<String> {
    Set(moves(engine, s, from: from).filter { $0.origin == .augment(id) }.map(\.to.name))
}

private func quickCastles(_ s: MatchState, _ from: String) -> Set<String> {
    Set(moves(engine, s, from: from).filter { $0.flag == .quickCastle }.map(\.to.name))
}

private func kind(_ s: MatchState, _ square: String) -> PieceKind? { s.position[sq(square)]?.kind }

private func sanctuaries(_ s: MatchState, _ owner: PlayerColor) -> [Square] {
    Square.all.filter { s.tile(sq($0.name)).kind == .sanctuary && s.tile($0).owner == owner }
}

final class SidestepCrossoverTests: XCTestCase {
    func testSidestepWhite() throws {
        var s = try makeState("4k3/8/8/8/P1pP3P/8/8/4K3 w - - 0 1", white: [Sidestep.id])
        s.tiles[sq("b4").index] = TileState(.ghost)
        s.tiles[sq("g4").index] = TileState(.void)
        XCTAssertEqual(targets(s, "a4"), ["a5"])
        XCTAssertEqual(targets(s, "d4"), ["d5", "e4"])
        XCTAssertEqual(targets(s, "h4"), ["h5"])
        XCTAssertEqual(engine.catalog.behavior(Sidestep.id)!.pieceBadges(owner: .white, state: s).count, 3)
    }

    func testSidestepBlack() throws {
        var s = try makeState("4k3/8/8/p1Pp3p/8/8/8/4K3 b - - 0 1", black: [Sidestep.id])
        s.tiles[sq("b5").index] = TileState(.ghost)
        s.tiles[sq("g5").index] = TileState(.void)
        XCTAssertEqual(targets(s, "a5"), ["a4"])
        XCTAssertEqual(targets(s, "d5"), ["d4", "e5"])
        XCTAssertEqual(targets(s, "h5"), ["h4"])
    }

    func testCrossoverBlockedAndNeverCaptures() throws {
        var s = try makeState("4k3/8/8/3p4/2PB4/8/8/4K3 w - - 0 1", white: [Crossover.id])
        s.tiles[sq("e4").index] = TileState(.ghost)
        XCTAssertEqual(augmentTargets(s, "d4", Crossover.id), ["d3"])
        var b = try makeState("4k3/8/8/2pb4/3P4/8/8/4K3 b - - 0 1", black: [Crossover.id])
        b.tiles[sq("e5").index] = TileState(.void)
        XCTAssertEqual(augmentTargets(b, "d5", Crossover.id), ["d6"])
    }

    func testCrossoverCorners() throws {
        let w = try makeState("4k3/8/8/8/8/8/8/K6B w - - 0 1", white: [Crossover.id])
        XCTAssertEqual(augmentTargets(w, "h1", Crossover.id), ["g1", "h2"])
        let b = try makeState("k6b/8/8/8/8/8/8/4K3 b - - 0 1", black: [Crossover.id])
        XCTAssertEqual(augmentTargets(b, "h8", Crossover.id), ["g8", "h7"])
    }

    func testQuietStepsGiveNoCheck() throws {
        // Forward March forces the full augmented attack pipeline.
        for (fen, id) in [("8/8/8/2Pk4/8/8/8/4K3 w - - 0 1", Sidestep.id), ("8/8/8/2Bk4/8/8/8/4K3 w - - 0 1", Crossover.id)] {
            let s = try makeState(fen, white: [id, ForwardMarch.id])
            XCTAssertFalse(engine.isInCheck(s, .black), id.rawValue)
        }
        let b = try makeState("4k3/8/8/8/2pK4/8/8/8 b - - 0 1", black: [Sidestep.id, ForwardMarch.id])
        XCTAssertFalse(engine.isInCheck(b, .white))
    }
}

final class BountyHunterTests: XCTestCase {
    func testTwoCapturesPayThirdDoesNot() throws {
        let cases: [(String, PlayerColor, [String])] = [
            ("7k/p7/8/p7/8/p7/8/R3K3 w - - 0 1", .white, ["a1a3", "h8g8", "a3a5", "g8h8", "a5a7"]),
            ("r3k3/8/P7/8/P7/8/P7/7K b - - 0 1", .black, ["a8a6", "h1g1", "a6a4", "g1h1", "a4a2"]),
        ]
        for (fen, color, line) in cases {
            var s = try makeState(fen, white: [BountyHunter.id], black: [])
            if color == .black { s = try makeState(fen, black: [BountyHunter.id]) }
            for uci in line { play(engine, &s, uci) }
            XCTAssertEqual(s[player: color].captured.count, 3)
            XCTAssertEqual(s[player: color].bonusRerolls, 2)
            XCTAssertEqual(engine.catalog.behavior(BountyHunter.id)!.hudCounter(owner: color, state: s), "2/2")
            assertHealthy(engine, s)
        }
    }

    func testShieldAbsorbedCaptureDoesNotCount() throws {
        var s = try makeState("7k/8/8/8/8/p7/8/R3K3 w - - 0 1", white: [BountyHunter.id])
        s.updateStatus(s.position[sq("a3")]!.id) { $0.shield = 1 }
        play(engine, &s, "a1a3")
        XCTAssertEqual(s[player: .white].bonusRerolls, 0)
        XCTAssertEqual(engine.catalog.behavior(BountyHunter.id)!.hudCounter(owner: .white, state: s), "0/2")
    }

    private func openDraft(_ s: inout MatchState, stage: Int) -> Bool {
        s.config.draft.stagesAfterFullTurns = [0, 7, 14]
        s.tierPattern = [.silver]
        s.phase = .play
        s.nextStageIndex = stage
        s.turnsTaken = s.config.draft.stagesAfterFullTurns[stage] * 2
        return engine.openDraftIfDue(&s)
    }

    func testOfferedOnlyWhileALaterDraftRemains() throws {
        for stage in 0..<3 {
            var s = try makeState()
            s.config.augmentPool = [BountyHunter.id]
            XCTAssertEqual(openDraft(&s, stage: stage), stage < 2, "stage \(stage)")
            if stage < 2 {
                for c in PlayerColor.allCases {
                    XCTAssertEqual(s.draft![c].offers.map(\.current), [BountyHunter.id])
                }
                XCTAssertEqual(engine.draftCandidates(s, tier: .silver, for: .white), [BountyHunter.id])
            }
        }
    }

    func testBonusRerollWorksInNextDraft() throws {
        var s = try makeState(white: [BountyHunter.id])
        s[player: .white].bonusRerolls = 1
        XCTAssertTrue(openDraft(&s, stage: 1))
        try engine.apply(.draftReroll(slot: 0), by: .white, to: &s)
        try engine.apply(.draftReroll(slot: 0), by: .white, to: &s)
        XCTAssertEqual(s[player: .white].bonusRerolls, 0)
    }
}

final class SanctuaryTilesTests: XCTestCase {
    private func mark(_ s: inout MatchState, _ square: String, _ owner: PlayerColor) {
        s.tiles[sq(square).index] = TileState(.sanctuary, owner: owner, source: SanctuaryTiles.id)
    }

    func testBothOwnersGetSeparateMirroredSquares() throws {
        var s = try makeState(white: [SanctuaryTiles.id], black: [SanctuaryTiles.id])
        acquire(SanctuaryTiles.id, .white, &s)
        let white = sanctuaries(s, .white)
        acquire(SanctuaryTiles.id, .black, &s)
        XCTAssertEqual(sanctuaries(s, .white), white)
        for owner in PlayerColor.allCases {
            let tiles = sanctuaries(s, owner)
            XCTAssertEqual(tiles.map(\.rank).sorted(), [3, 4])
            XCTAssertEqual(Set(tiles.map(\.file)).count, 1)
            XCTAssertTrue((2...5).contains(tiles[0].file))
        }
        var again = try makeState(white: [SanctuaryTiles.id])
        acquire(SanctuaryTiles.id, .white, &again)
        XCTAssertEqual(sanctuaries(again, .white), white, "same seed, same squares")
    }

    func testOccupiedCentreFallsBackToAnEmptyFile() throws {
        var s = try makeState("4k3/8/8/8/2PPPP2/8/8/4K3 w - - 0 1", white: [SanctuaryTiles.id])
        acquire(SanctuaryTiles.id, .white, &s)
        let tiles = sanctuaries(s, .white)
        XCTAssertEqual(tiles.count, 2)
        XCTAssertTrue([0, 1, 6, 7].contains(tiles[0].file))
    }

    func testShieldAtOwnTurnEndSpendsTheTile() throws {
        var s = try makeState(white: [SanctuaryTiles.id], black: [SanctuaryTiles.id])
        mark(&s, "d4", .white)
        mark(&s, "e5", .black)
        play(engine, &s, "d2d4")
        XCTAssertEqual(s.status(of: s.position[sq("d4")]!.id).shield, 1)
        XCTAssertEqual(s.tile(sq("d4")), .normal)
        play(engine, &s, "e7e5")
        XCTAssertEqual(s.status(of: s.position[sq("e5")]!.id).shield, 1)
        XCTAssertEqual(s.tile(sq("e5")), .normal)
        assertHealthy(engine, s)
    }

    func testEnemyNeverTriggers() throws {
        var s = try makeState(white: [SanctuaryTiles.id])
        mark(&s, "d5", .white)
        play(engine, &s, "a2a3")
        play(engine, &s, "d7d5")
        play(engine, &s, "a3a4")
        XCTAssertEqual(s.status(of: s.position[sq("d5")]!.id).shield, 0)
        XCTAssertEqual(s.tile(sq("d5")).kind, .sanctuary)
    }

    func testShieldedPieceLeavesTheTile() throws {
        var s = try makeState(white: [SanctuaryTiles.id])
        mark(&s, "d4", .white)
        let pawn = s.position[sq("d2")]!.id
        s.updateStatus(pawn) { $0.shield = 1 }
        play(engine, &s, "d2d4")
        XCTAssertEqual(s.status(of: pawn).shield, 1)
        XCTAssertEqual(s.tile(sq("d4")).kind, .sanctuary)
    }
}

final class QuickCastlingTests: XCTestCase {
    /// Plays the quick castle and checks where both pieces end up.
    private func check(
        _ fen: String, _ color: PlayerColor, from: String, rook: String, king: String, rookTo: String,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        var s = try color == .white
            ? makeState(fen, white: [QuickCastling.id]) : makeState(fen, black: [QuickCastling.id])
        XCTAssertEqual(quickCastles(s, from), [rook], file: file, line: line)
        let hint = engine.moveHints(s, from: sq(from)).first { $0.to == sq(rook) }
        XCTAssertEqual(hint?.isCapture, false, file: file, line: line)
        XCTAssertEqual(hint?.capturesKing, false, file: file, line: line)
        play(engine, &s, from + rook, file: file, line: line)
        XCTAssertEqual(kind(s, king), .king, file: file, line: line)
        XCTAssertEqual(kind(s, rookTo), .rook, file: file, line: line)
        XCTAssertEqual(s.lastEvents.first?.landedOn, sq(king), file: file, line: line)
        XCTAssertNil(s.lastEvents.first?.captured, file: file, line: line)
        XCTAssertEqual(s.position.pieces(of: color).count, 2, file: file, line: line)
        XCTAssertEqual(s.owned(QuickCastling.id, by: color)?.usesRemaining, 0, file: file, line: line)
        assertHealthy(engine, s, file: file, line: line)
    }

    func testMovedKing() throws {
        try check("4k3/8/8/8/8/8/8/5K1R w - - 0 1", .white, from: "f1", rook: "h1", king: "g1", rookTo: "f1")
        try check("5k1r/8/8/8/8/8/8/4K3 b - - 0 1", .black, from: "f8", rook: "h8", king: "g8", rookTo: "f8")
    }

    func testMovedRook() throws {
        try check("4k3/8/8/8/8/8/8/4K1R1 w - - 0 1", .white, from: "e1", rook: "g1", king: "g1", rookTo: "f1")
        try check("4k1r1/8/8/8/8/8/8/4K3 b - - 0 1", .black, from: "e8", rook: "g8", king: "g8", rookTo: "f8")
    }

    func testKingAlreadyOnGFile() throws {
        try check("4k3/8/8/8/8/8/8/6KR w - - 0 1", .white, from: "g1", rook: "h1", king: "g1", rookTo: "f1")
    }

    func testQueenside() throws {
        try check("4k3/8/8/8/8/8/8/R2K4 w - - 0 1", .white, from: "d1", rook: "a1", king: "c1", rookTo: "d1")
        try check("r2k4/8/8/8/8/8/8/4K3 b - - 0 1", .black, from: "d8", rook: "a8", king: "c8", rookTo: "d8")
    }

    func testBlockedPath() throws {
        let piece = try makeState("4k3/8/8/8/8/8/8/5KNR w - - 0 1", white: [QuickCastling.id])
        XCTAssertEqual(quickCastles(piece, "f1"), [])
        var tile = try makeState("4k3/8/8/8/8/8/8/6KR w - - 0 1", white: [QuickCastling.id])
        tile.tiles[sq("f1").index] = TileState(.ghost)
        XCTAssertEqual(quickCastles(tile, "g1"), [])
    }

    func testOneUseOnlyAndKingStepStaysAvailable() throws {
        var s = try makeState("4k3/8/8/8/8/8/8/5K1R w - - 0 1", white: [QuickCastling.id])
        acquire(QuickCastling.id, .white, &s)
        XCTAssertTrue(moves(engine, s, from: "f1").contains { $0.to == sq("g1") && $0.flag == .normal })
        play(engine, &s, "f1h1")
        play(engine, &s, "e8d8")
        // Rook f1 is now left of the King with a clear queenside path, but the use is spent.
        XCTAssertEqual(quickCastles(s, "g1"), [])
    }

    func testClassicCastlingWins() throws {
        let both = try makeState("4k3/8/8/8/8/8/8/R3K2R w KQ - 0 1", white: [QuickCastling.id])
        XCTAssertEqual(quickCastles(both, "e1"), [])
        XCTAssertTrue(targets(both, "e1").isSuperset(of: ["g1", "c1"]))
        let one = try makeState("4k3/8/8/8/8/8/8/R3K2R w K - 0 1", white: [QuickCastling.id])
        XCTAssertEqual(quickCastles(one, "e1"), ["a1"])
        // Classic rules forbid passing f1 while it is attacked, so the augment may be used.
        let attacked = try makeState(
            "4kr2/8/8/8/8/8/8/4K2R w K - 0 1", rules: .classic, white: [QuickCastling.id])
        XCTAssertEqual(quickCastles(attacked, "e1"), ["h1"])
    }

    func testRuleFlagDisables() throws {
        var rules = RuleConfig()
        rules.quickCastlingAllowsMovedPieces = false
        let s = try makeState("4k3/8/8/8/8/8/8/5K1R w - - 0 1", rules: rules, white: [QuickCastling.id])
        XCTAssertEqual(quickCastles(s, "f1"), [])
    }
}

final class ReinforcementsTests: XCTestCase {
    private func counter(_ s: MatchState, _ c: PlayerColor) -> String? {
        engine.catalog.behavior(Reinforcements.id)!.hudCounter(owner: c, state: s)
    }

    func testFullRankWaitsThenLands() throws {
        var s = try makeState(white: [Reinforcements.id], black: [Reinforcements.id])
        acquire(Reinforcements.id, .white, &s)
        acquire(Reinforcements.id, .black, &s)
        XCTAssertEqual(counter(s, .white), "Waiting")
        XCTAssertEqual(s.position.pieces(of: .white).count, 16)
        let next = s.position.nextPieceID
        play(engine, &s, "e2e4")
        XCTAssertEqual(kind(s, "e2"), .pawn)
        XCTAssertEqual(s.position[sq("e2")]?.id, next)
        XCTAssertNil(counter(s, .white))
        XCTAssertEqual(counter(s, .black), "Waiting")
        play(engine, &s, "e7e5")
        XCTAssertEqual(s.position[sq("e7")]?.id, next + 1)
        XCTAssertNil(counter(s, .black))
        play(engine, &s, "d2d4")
        XCTAssertNil(s.position[sq("d2")], "only one extra pawn")
        XCTAssertEqual(s.position.pieces(of: .white).count, 17)
        assertHealthy(engine, s)
    }

    func testImmediateWhenASquareIsFree() throws {
        for (fen, color, square) in [
            ("4k3/8/8/8/8/8/P1P5/4K3 w - - 0 1", PlayerColor.white, "d2"),
            ("4k3/p1p5/8/8/8/8/8/4K3 b - - 0 1", .black, "d7"),
            // d and e already hold a Pawn: c beats f on the lower file.
            ("4k3/8/8/8/3PP3/8/8/4K3 w - - 0 1", .white, "c2"),
        ] {
            var s = try makeState(fen)
            s[player: color].augments = [OwnedAugment(id: Reinforcements.id, stage: 0)]
            let next = s.position.nextPieceID
            acquire(Reinforcements.id, color, &s)
            XCTAssertEqual(kind(s, square), .pawn, fen)
            XCTAssertEqual(s.position[sq(square)]?.id, next, fen)
            XCTAssertEqual(s.position.nextPieceID, next + 1, fen)
            XCTAssertNil(counter(s, color), fen)
            assertHealthy(engine, s)
        }
    }
}

final class SilverReplayTests: XCTestCase {
    func testReplayWithEachCardIsIdentical() throws {
        let ids = [Sidestep.id, Crossover.id, BountyHunter.id, SanctuaryTiles.id, QuickCastling.id, Reinforcements.id]
        for id in ids {
            var draft = DraftConfig()
            draft.stagesAfterFullTurns = [0, 40]
            draft.tierPatterns = [TierPattern([.silver, .silver], weight: 1)]
            let config = MatchConfig(seed: MatchSeed(9), draft: draft, augmentPool: [id])
            var s = try engine.newMatch(config)
            try engine.apply(.draftPick(slot: 0), by: .white, to: &s)
            try engine.apply(.draftPick(slot: 0), by: .black, to: &s)
            XCTAssertTrue(s[player: .white].owns(id), id.rawValue)
            var rng = DeterministicRNG(seed: MatchSeed(3), purpose: .augmentEvent)
            for _ in 0..<80 where !s.isOver {
                let actions = engine.legalActions(s, for: s.sideToMove)
                // Lean on the augment's own moves so the card actually gets used.
                let special = actions.filter {
                    if case .move(let m) = $0 { return m.origin == .augment(id) }
                    return false
                }
                let pool = !special.isEmpty && rng.nextInt(below: 2) == 0 ? special : actions
                try engine.apply(pool[rng.nextInt(below: pool.count)], by: s.sideToMove, to: &s)
                assertHealthy(engine, s)
            }
            XCTAssertEqual(try engine.replay(config: config, log: s.log), s, id.rawValue)
        }
    }
}
