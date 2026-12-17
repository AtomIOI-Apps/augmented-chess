@testable import ChessCore
import ChessCoreTestSupport
import XCTest

final class ForwardMarchTests: XCTestCase {
    let e = ChessEngine()
    let fm = ForwardMarch.id

    func testForwardCaptureOnlyWithAugment() throws {
        let fen = "4k3/8/8/8/8/4p3/4P3/4K3 w - - 0 1"
        XCTAssertTrue(moves(e, try makeState(fen), from: "e2").isEmpty)
        var s = try makeState(fen, white: [fm])
        let m = moves(e, s, from: "e2")
        XCTAssertEqual(m.map(\.to), [sq("e3")])
        XCTAssertEqual(m.first?.origin, .augment(fm))
        play(e, &s, "e2e3")
        XCTAssertEqual(s.position[sq("e3")]?.color, .white)
        XCTAssertEqual(s[player: .white].captured.map(\.kind), [.pawn])
        XCTAssertEqual(s.lastEvents.first?.move.origin, .augment(fm))
    }

    func testForwardCaptureIsNotAPushAndOnlyOneSquare() throws {
        // Empty square ahead → only the classic push; enemy two squares ahead → not capturable.
        let s = try makeState("4k3/8/8/8/4p3/8/4P3/4K3 w - - 0 1", white: [fm])
        let m = moves(e, s, from: "e2")
        XCTAssertEqual(Set(m.map(\.to.name)), ["e3"])
        XCTAssertTrue(m.allSatisfy { $0.origin == .classic })
    }

    func testForwardCapturePromotes() throws {
        let s = try makeState("3r3k/3P4/8/8/8/8/8/4K3 w - - 0 1", white: [fm])
        let m = moves(e, s, from: "d7")
        XCTAssertEqual(m.count, 4)
        XCTAssertTrue(m.allSatisfy { $0.to == sq("d8") && $0.promotion != nil && $0.origin == .augment(fm) })
    }

    func testBlackForwardMarchAndKingAttack() throws {
        let s = try makeState("4k3/8/8/8/8/4p3/4K3/8 w - - 0 1", black: [fm])
        XCTAssertTrue(e.isInCheck(s, .white), "pawn attacks the King straight ahead")
        XCTAssertFalse(e.isInCheck(try makeState("4k3/8/8/8/8/4p3/4K3/8 w - - 0 1"), .white))
        var t = try makeState("4k3/8/8/8/8/4p3/4K3/8 b - - 0 1", black: [fm])
        play(e, &t, "e3e2")
        XCTAssertEqual(t.outcome, MatchOutcome(winner: .black, reason: .kingCaptured))
    }

    func testCheckLegalityRespectsAugmentedAttacks() throws {
        // Classic legality: White King may not step in front of a Forward March pawn.
        let s = try makeState("4k3/8/8/8/3p4/8/4K3/8 w - - 0 1", rules: .classic, black: [fm])
        XCTAssertFalse(moves(e, s, from: "e2").contains { $0.to == sq("d3") }, "d3 is attacked straight ahead")
        let plain = try makeState("4k3/8/8/8/3p4/8/4K3/8 w - - 0 1", rules: .classic)
        XCTAssertTrue(moves(e, plain, from: "e2").contains { $0.to == sq("d3") })
    }
}

final class KnightlyMajestyTests: XCTestCase {
    let e = ChessEngine()
    let km = KnightlyMajesty.id

    func testQueenGainsKnightJumps() throws {
        let fen = "4k3/8/8/8/3Q4/8/8/4K3 w - - 0 1"
        let base = moves(e, try makeState(fen), from: "d4")
        let s = try makeState(fen, white: [km])
        let with = moves(e, s, from: "d4")
        XCTAssertEqual(with.count, base.count + 8)
        let jumps = with.filter { $0.origin == .augment(km) }
        XCTAssertEqual(Set(jumps.map(\.to.name)), ["b3", "b5", "c2", "c6", "e2", "e6", "f3", "f5"])
        XCTAssertTrue(jumps.allSatisfy { $0.motion == .jump })
        XCTAssertEqual(Set(e.moveHints(s, from: sq("d4")).filter { $0.origin == .augment(km) }.map(\.to.name)).count, 8)
    }

    func testJumpOverBlockersAndCapture() throws {
        var s = try makeState("4k3/8/8/2n5/2PPP3/2PQP3/2PPP3/4K3 w - - 0 1", white: [km])
        let m = moves(e, s, from: "d3")
        // Queen is walled in by own pawns (no classic moves); L-jumps clear the wall.
        // b2 b4 c1 c5(capture) e5 f2 f4 — e1 (own King) is masked.
        XCTAssertTrue(m.allSatisfy { $0.origin == .augment(km) })
        XCTAssertEqual(Set(m.map(\.to.name)), ["b2", "b4", "c1", "c5", "e5", "f2", "f4"])
        play(e, &s, "d3c5")
        XCTAssertEqual(s.position[sq("c5")]?.kind, .queen)
    }

    func testKnightlyCheckAndShieldBounceReturnsToOrigin() throws {
        let fen = "8/8/8/4k3/8/3Q4/8/4K3 b - - 0 1"
        XCTAssertTrue(e.isInCheck(try makeState(fen, white: [km]), .black))
        XCTAssertFalse(e.isInCheck(try makeState(fen), .black))
        // Classic legality: Black must resolve the L-check.
        let classic = try makeState(fen, rules: .classic, white: [km])
        for a in e.legalActions(classic, for: .black) {
            var c = classic
            try e.apply(a, by: .black, to: &c)
            XCTAssertFalse(e.isInCheck(c, .black), "\(a) leaves king in knight-queen check")
        }
        // Ruling 5: an L-jump into a shield bounces back to the origin.
        var s = try makeState("4k3/8/8/2n5/8/3Q4/8/4K3 w - - 0 1", white: [km])
        s.updateStatus(s.position[sq("c5")]!.id) { $0.shield = 1 }
        play(e, &s, "d3c5")
        XCTAssertEqual(s.position[sq("d3")]?.kind, .queen)
        XCTAssertEqual(s.position[sq("c5")]?.kind, .knight)
    }

    func testPromotedQueensAlsoGainIt() throws {
        var s = try makeState("4k3/P7/8/8/8/8/8/4K3 w - - 0 1", white: [km])
        play(e, &s, "a7a8q")
        play(e, &s, "e8d8")
        XCTAssertTrue(moves(e, s, from: "a8").contains { $0.to == sq("b6") && $0.origin == .augment(km) })
    }
}

final class SixfoldCheckTests: XCTestCase {
    let six = SixfoldCheck.id

    func checks(_ s: MatchState, _ c: PlayerColor = .white) -> Int { s.owned(six, by: c)?.counter("checks") ?? 0 }

    func testCountsRealChecksOnly() throws {
        let e = ChessEngine()
        var s = try makeState("7k/8/8/8/8/8/8/R3K3 w - - 0 1", white: [six])
        play(e, &s, "e1e2") // quiet
        XCTAssertEqual(checks(s), 0)
        play(e, &s, "h8g8")
        play(e, &s, "a1a8") // check along rank 8
        XCTAssertEqual(checks(s), 1)
        play(e, &s, "g8h7") // black's turn: does not touch White's counter
        XCTAssertEqual(checks(s), 1)
        XCTAssertEqual(e.projection(s, viewer: .white).players[0].pills.first?.counterText, "1/6")
    }

    func testDoubleCheckCountsOnceByDefault() throws {
        let e = ChessEngine()
        let fen = "4k3/8/8/8/4N3/8/8/K3R3 w - - 0 1" // Nd6+ discovers Re1+
        var s = try makeState(fen, white: [six])
        play(e, &s, "e4d6")
        XCTAssertEqual(e.attackers(of: sq("e8"), by: .white, in: s).count, 2)
        XCTAssertEqual(checks(s), 1)
        var r = RuleConfig()
        r.sixfoldDoubleCheckCountsOnce = false
        var t = try makeState(fen, rules: r, white: [six])
        play(e, &t, "e4d6")
        XCTAssertEqual(checks(t), 2)
    }

    func testSixthCheckWins() throws {
        let e = ChessEngine()
        var s = try makeState("7k/8/8/8/8/8/8/R3K3 w - - 0 1", white: [six])
        s.updateAugment(six, owner: .white) { $0.counters["checks"] = 5 }
        play(e, &s, "a1a8")
        XCTAssertEqual(s.outcome, MatchOutcome(winner: .white, reason: .augmentWin(six)))
        assertHealthy(e, s)
    }

    func testThresholdIsDataDriven() throws {
        let e = ChessEngine(catalog: .standard.updating(six) { $0.params["checksToWin"] = 2 })
        var s = try makeState("7k/8/8/8/8/8/8/R3K3 w - - 0 1", engine: e, white: [six])
        play(e, &s, "a1a8")
        XCTAssertFalse(s.isOver)
        play(e, &s, "h8h7")
        play(e, &s, "a8a7")
        XCTAssertEqual(s.outcome?.reason, .augmentWin(six))
    }

    func testAugmentedGeometryChecksCount() throws {
        let e = ChessEngine()
        var s = try makeState("8/8/8/4k3/8/8/3Q4/4K3 w - - 0 1", white: [six, KnightlyMajesty.id])
        play(e, &s, "d2d3") // queen d3 → e5 via L-jump
        XCTAssertEqual(checks(s), 1)
    }

    func testKingCaptureOutranksSixfold() throws {
        let e = ChessEngine()
        var s = try makeState("k7/8/8/8/8/8/8/R3K3 w - - 0 1", white: [six])
        s.updateAugment(six, owner: .white) { $0.counters["checks"] = 5 }
        play(e, &s, "a1a8")
        XCTAssertEqual(s.outcome?.reason, .kingCaptured)
    }
}

final class AugmentPlumbingTests: XCTestCase {
    let e = ChessEngine(catalog: TestAugments.fuzzCatalog())

    func testMultiMoveGrantEnumeratesAndConsumes() throws {
        var s = try makeState(engine: e, white: [StubPawnPair.id])
        s.updateAugment(StubPawnPair.id, owner: .white) { $0.usesRemaining = 1 }
        let actions = e.legalActions(s, for: .white)
        let multi = actions.compactMap { if case .multiMove(let mm) = $0 { return mm } else { return nil } }
        XCTAssertEqual(actions.count - multi.count, 20)
        XCTAssertEqual(multi.count, 16 * 14)
        XCTAssertTrue(multi.allSatisfy { $0.steps.count == 2 && $0.steps[0].from != $0.steps[1].from })
        let pick = multi.first { $0.steps.map(\.uci) == ["a2a4", "h2h3"] }!
        try e.apply(.multiMove(pick), by: .white, to: &s)
        XCTAssertEqual(s.position[sq("a4")]?.kind, .pawn)
        XCTAssertEqual(s.position[sq("h3")]?.kind, .pawn)
        XCTAssertEqual(s.sideToMove, .black)
        XCTAssertEqual(s.turnsTaken, 1, "a multi-step turn is one player-turn")
        XCTAssertEqual(s.owned(StubPawnPair.id, by: .white)?.usesRemaining, 0)
        play(e, &s, "g8f6")
        XCTAssertFalse(e.legalActions(s, for: .white).contains { if case .multiMove = $0 { true } else { false } })
    }

    func testMultiMoveStepsCannotCaptureKing() throws {
        var s = try makeState("8/8/8/8/8/3k4/4P2P/4K3 w - - 0 1", engine: e, white: [StubPawnPair.id])
        s.updateAugment(StubPawnPair.id, owner: .white) { $0.usesRemaining = 1 }
        let actions = e.legalActions(s, for: .white)
        XCTAssertTrue(actions.contains { $0 == .move(Move(from: sq("e2"), to: sq("d3"))) }, "single move may still capture")
        for a in actions {
            if case .multiMove(let mm) = a { XCTAssertFalse(mm.steps.contains { $0.to == sq("d3") }) }
        }
    }

    func testAbilityWithCooldown() throws {
        var s = try makeState(engine: e, white: [StubAdjacentSwap.id])
        let abilities = e.legalActions(s, for: .white).compactMap { if case .ability(let a) = $0 { a } else { nil } }
        XCTAssertEqual(Set(abilities.map { $0.squares.map(\.name) }), [["b1", "c1"], ["c1", "d1"], ["f1", "g1"]])
        try e.apply(.ability(abilities.first { $0.squares == [sq("c1"), sq("d1")] }!), by: .white, to: &s)
        XCTAssertEqual(s.position[sq("c1")]?.kind, .queen)
        XCTAssertEqual(s.position[sq("d1")]?.kind, .bishop)
        XCTAssertEqual(s.sideToMove, .black)
        let shuffle = ["g8f6", "g1f3", "f6g8", "f3g1"]
        var available: [Bool] = []
        for i in 0..<12 {
            play(e, &s, shuffle[i % 4])
            if s.sideToMove == .white {
                available.append(e.legalActions(s, for: .white).contains { if case .ability = $0 { true } else { false } })
            }
        }
        XCTAssertEqual(available, [false, false, false, true, true, true], "every 4 turns")
        assertHealthy(e, s)
    }

    func testAcquireUsesSeededRNG() throws {
        func shieldedPawn(seed: UInt64) throws -> PieceID? {
            var d = DraftConfig()
            d.stagesAfterFullTurns = [0]
            d.tierPatterns = [TierPattern([.silver], weight: 1)]
            let eng = ChessEngine(catalog: AugmentCatalog([StubShieldBearer()]))
            var s = try eng.newMatch(MatchConfig(seed: MatchSeed(seed), draft: d))
            try eng.apply(.draftPick(slot: 0), by: .white, to: &s)
            try eng.apply(.draftPick(slot: 0), by: .black, to: &s)
            return s.statuses.first { $0.value.shield == 1 && s.position.square(ofPiece: $0.key)?.rank == 1 }?.key
        }
        XCTAssertEqual(try shieldedPawn(seed: 3), try shieldedPawn(seed: 3))
        let distinct = Set(try (0..<12).map { try shieldedPawn(seed: UInt64($0)) })
        XCTAssertGreaterThan(distinct.count, 1)
    }

    func testFilterHookCanMaskMoves() throws {
        struct NoKnights: AugmentBehavior {
            var definition = AugmentDefinition(id: "test.noKnights", name: "x", tier: .silver, archetype: .boardControl, summary: "")
            func filterMoves(mover: PlayerColor, owner: PlayerColor, state: MatchState, moves: inout [Move]) {
                guard mover != owner else { return }
                moves.removeAll { state.position[$0.from]?.kind == .knight }
            }
        }
        let eng = ChessEngine(catalog: AugmentCatalog([NoKnights()]))
        let s = try makeState(engine: eng, black: ["test.noKnights"])
        XCTAssertEqual(eng.legalActions(s, for: .white).count, 16, "opponent's augment filters White's knight moves")
    }
}

final class ProjectionTests: XCTestCase {
    func testBadgesPillsAndHints() throws {
        let e = ChessEngine()
        let s = try makeState(white: [ForwardMarch.id, KnightlyMajesty.id], black: [SixfoldCheck.id])
        let p = e.projection(s, viewer: .white)
        let byName = Dictionary(uniqueKeysWithValues: p.squares.map { ($0.square.name, $0) })
        XCTAssertEqual(byName["e2"]?.badges.map(\.source), [ForwardMarch.id])
        XCTAssertEqual(byName["d1"]?.badges.map(\.source), [KnightlyMajesty.id])
        XCTAssertEqual(byName["e1"]?.badges.first?.text, "0/6", "Sixfold pips on the opponent's King")
        XCTAssertEqual(p.players[1].pills.map(\.counterText), ["0/6"])
        XCTAssertEqual(p.players[0].pills.map(\.tier), [.silver, .gold])
        XCTAssertTrue(e.moveHints(s, from: sq("g1")).allSatisfy { $0.origin == .classic })
        XCTAssertTrue(p.players[0].clockRunning == false)
    }

    func testKingCapturableWarningAndLastMove() throws {
        let e = ChessEngine()
        var s = try makeState("4k3/8/8/8/8/8/3r4/4K3 b - - 0 1")
        play(e, &s, "d2e2")
        let p = e.projection(s, viewer: .white)
        XCTAssertTrue(p.players[0].kingCapturable)
        let e1 = p.squares[sq("e1").index]
        XCTAssertTrue(e1.overlays.contains(.kingCapturable))
        XCTAssertTrue(p.squares[sq("e2").index].overlays.contains(.lastMoveTo))
        XCTAssertTrue(p.squares[sq("d2").index].overlays.contains(.lastMoveFrom))
    }
}
