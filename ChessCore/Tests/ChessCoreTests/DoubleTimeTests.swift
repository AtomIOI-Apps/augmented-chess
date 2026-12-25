import ChessCore
import ChessCoreTestSupport
import XCTest

private let e = ChessEngine()
private let double = DoubleTime.id

/// White (or `owner`) holds Double Time and this is the double turn.
private func armed(
    _ fen: String, white: [AugmentID] = [], black: [AugmentID] = [], owner: PlayerColor = .white,
    engine: ChessEngine = e
) throws -> MatchState {
    var s = try makeState(
        fen, engine: engine, white: (owner == .white ? [double] : []) + white,
        black: (owner == .black ? [double] : []) + black)
    s.updateAugment(double, owner: owner) { $0.counters[DoubleTime.turnsKey] = 4 }
    return s
}

private func pairs(_ s: MatchState, _ engine: ChessEngine = e, source: AugmentID = double) -> [MultiMove] {
    engine.optionalMultiMoves(s, for: s.sideToMove, source: source)
}

private func find(_ s: MatchState, _ a: String, _ b: String, _ engine: ChessEngine = e) -> MultiMove? {
    pairs(s, engine).first { $0.steps.map(\.uci) == [a, b] }
}

@discardableResult
private func playPair(
    _ s: inout MatchState, _ a: String, _ b: String, _ engine: ChessEngine = e,
    file: StaticString = #filePath, line: UInt = #line
) throws -> MultiMove {
    let pair = try XCTUnwrap(find(s, a, b, engine), "\(a) \(b) not offered", file: file, line: line)
    try engine.apply(.multiMove(pair), by: s.sideToMove, to: &s)
    assertHealthy(engine, s, file: file, line: line)
    return pair
}

private func turns(_ s: MatchState, _ color: PlayerColor = .white) -> Int {
    s.owned(double, by: color)?.counter(DoubleTime.turnsKey) ?? 0
}

final class DoubleTimeTests: XCTestCase {
    func testDefinitionAndHUD() throws {
        let card = try XCTUnwrap(e.catalog.behavior(double))
        XCTAssertEqual(card.definition.tier, .prismatic)
        XCTAssertEqual(card.definition.params, ["every": 5, "secondMoveMayCaptureKing": 0])
        var s = try makeState(white: [double])
        for (finished, text) in [(0, "0/5"), (3, "3/5"), (4, "Move twice"), (5, "0/5"), (9, "Move twice")] {
            s.updateAugment(double, owner: .white) { $0.counters[DoubleTime.turnsKey] = finished }
            XCTAssertEqual(card.hudCounter(owner: .white, state: s), text)
            XCTAssertEqual(card.hudProgress(owner: .white, state: s), HUDProgress(value: finished % 5, goal: 5))
            XCTAssertEqual(!pairs(s).isEmpty, finished % 5 == 4)
        }
    }

    func testTheFifthAndTenthOwnTurnAreDoubleWhenPickedAtAnyTime() throws {
        for color in PlayerColor.allCases {
            for pick in [0, 7, 14] {
                var s = try makeState()
                var own = 0
                var offered: [Int] = []
                var plies = 0
                while own < 11 {
                    if s.turnsTaken == 2 * pick, s.owned(double, by: color) == nil {
                        acquire(double, by: color, state: &s)
                    }
                    if s.owned(double, by: color) != nil, s.sideToMove == color {
                        own += 1
                        if !pairs(s).isEmpty { offered.append(own) }
                    }
                    // Both sides shuffle a Knight.
                    let shuffle = ["g1f3", "g8f6", "f3g1", "f6g8"]
                    play(e, &s, shuffle[plies % 4])
                    plies += 1
                    XCTAssertFalse(s.isOver)
                    if s.isOver { return }
                }
                XCTAssertEqual(offered, [5, 10], "\(color) picked at \(pick)")
            }
        }
    }

    func testASingleMoveOrAnAbilityUsesUpTheDoubleTurn() throws {
        var single = try armed(Position.startFEN)
        play(e, &single, "g1f3")
        play(e, &single, "g8f6")
        XCTAssertEqual(turns(single), 5)
        XCTAssertEqual(pairs(single), [])

        var ability = try armed("4k3/8/8/8/8/8/8/RN2K3 w - - 0 1", white: [VanguardSwap.id])
        let swap = try XCTUnwrap(
            e.legalActions(ability, for: .white).first { if case .ability = $0 { true } else { false } })
        try e.apply(swap, by: .white, to: &ability)
        XCTAssertEqual(turns(ability), 5)
        play(e, &ability, "e8d8")
        XCTAssertEqual(pairs(ability), [])
    }

    func testTheSamePieceMayMoveTwiceAndUseAFreedSquare() throws {
        var s = try armed(Position.startFEN)
        XCTAssertNotNil(find(s, "g1f3", "f3e5"))
        // The King steps onto the square the Pawn has just left.
        try playPair(&s, "e2e4", "e1e2")
        XCTAssertEqual(s.position[sq("e2")]?.kind, .king)
        XCTAssertEqual(s.lastEvents.map(\.move.uci), ["e2e4", "e1e2"])
        XCTAssertEqual(turns(s), 5)
    }

    func testNeitherMoveOfADoubleTurnTakesTheKing() throws {
        var card = DoubleTime()
        card.definition.params["secondMoveMayCaptureKing"] = 1
        let permissive = ChessEngine(catalog: AugmentCatalog([card]))
        // The Rook takes the King at once in the first position and after one move in the second.
        for (fen, a, b) in [
            ("4k3/8/8/8/8/8/8/4R1K1 w - - 0 1", "e1e8", "e8a8"),
            ("4k3/8/8/8/8/8/8/R3K3 w - - 0 1", "a1a8", "a8e8"),
        ] {
            let s = try armed(fen)
            XCTAssertFalse(pairs(s).isEmpty)
            XCTAssertFalse(pairs(s).contains { $0.steps.contains { $0.to == sq("e8") } })
            let steps = [a, b].map { Move(from: sq(String($0.prefix(2))), to: sq(String($0.suffix(2)))) }
            var t = s
            XCTAssertThrowsError(try e.apply(.multiMove(MultiMove(source: double, steps: steps)), by: .white, to: &t))
            XCTAssertEqual(t, s)
        }
        // With the param on, only the second move may.
        let fen = "4k3/8/8/8/8/8/8/R3K3 w - - 0 1"
        var allowed = try armed(fen, engine: permissive)
        try playPair(&allowed, "a1a8", "a8e8", permissive)
        XCTAssertEqual(allowed.outcome?.winner, .white)
        XCTAssertEqual(allowed.outcome?.reason, .kingCaptured)
    }

    func testASingleMoveOnADoubleTurnMayStillTakeTheKing() throws {
        var s = try armed("4k3/8/8/8/8/8/8/4R1K1 w - - 0 1")
        XCTAssertFalse(pairs(s).isEmpty)
        play(e, &s, "e1e8")
        XCTAssertEqual(s.outcome?.winner, .white)
        XCTAssertEqual(s.outcome?.reason, .kingCaptured)
    }

    func testNeitherMoveTakesTheKingDuringTheBan() throws {
        var s = try armed("4k3/8/8/8/8/8/8/R3K3 w - - 0 1")
        s.kingCaptureBanTurns = 1
        XCTAssertFalse(pairs(s).isEmpty)
        XCTAssertFalse(pairs(s).contains { $0.steps.contains { $0.to == sq("e8") } })
    }

    func testTheFirstMoveBreaksAShieldAndTheSecondCaptures() throws {
        var s = try armed("4k3/8/8/n7/8/8/8/R3K3 w - - 0 1")
        let knight = try XCTUnwrap(s.position[sq("a5")]).id
        s.updateStatus(knight) { $0.shield = 1 }
        try playPair(&s, "a1a5", "a4a5")
        XCTAssertEqual(s.position[sq("a5")]?.kind, .rook)
        XCTAssertEqual(s[player: .white].captured.map(\.kind), [.knight])
        XCTAssertEqual(
            s.lastEffects.map { "\($0.step) \($0.kind.rawValue)" }, ["0 shieldBroken", "1 extraMove"])
    }

    func testTheExtraMoveIsReportedBeforeTheSecondStepsEffects() throws {
        var s = try armed("4k3/8/8/n7/8/8/8/R3K3 w - - 0 1")
        s.updateStatus(try XCTUnwrap(s.position[sq("a5")]).id) { $0.shield = 1 }
        try playPair(&s, "e1e2", "a1a5")
        XCTAssertEqual(
            s.lastEffects.map { "\($0.step) \($0.kind.rawValue)" }, ["1 extraMove", "1 shieldBroken"])
        XCTAssertEqual(s.lastEffects.first?.source, double)
    }

    func testTheGhostOfTheFirstMoveBlocksTheSecond() throws {
        let fen = "4k3/8/8/8/8/8/8/RN2K3 w - - 0 1"
        let plain = try armed(fen)
        XCTAssertNotNil(find(plain, "b1c3", "a1c1"))
        let ghost = try armed(fen, white: [PhantomCavalry.id])
        XCTAssertNil(find(ghost, "b1c3", "a1b1"))
        XCTAssertNil(find(ghost, "b1c3", "a1c1"))
        XCTAssertNotNil(find(ghost, "b1c3", "a1a2"))
    }

    func testBothCapturesCountForNecromancerAndBountyHunter() throws {
        var s = try armed(
            "4k3/8/8/n6n/8/8/8/R3K2R w - - 0 1", white: [NecromancersToll.id, BountyHunter.id])
        try playPair(&s, "a1a5", "h1h5")
        XCTAssertEqual(s.owned(NecromancersToll.id, by: .white)?.counter(NecromancersToll.soulsKey), 2)
        XCTAssertEqual(s.owned(BountyHunter.id, by: .white)?.counter(BountyHunter.counterKey), 2)
        XCTAssertEqual(s[player: .white].bonusRerolls, 2)
    }

    func testATurnWithTwoChecksCountsOnceForSixfold() throws {
        var s = try armed("4k3/8/8/8/8/8/8/R3K2R w - - 0 1", white: [SixfoldCheck.id])
        try playPair(&s, "a1a8", "h1h8")
        XCTAssertEqual(s.owned(SixfoldCheck.id, by: .white)?.counter(SixfoldCheck.counterKey), 1)
    }

    func testEnPassantOnlyAsTheFirstMove() throws {
        let s = try armed("4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1")
        XCTAssertNotNil(find(s, "e5d6", "e1e2"))
        XCTAssertFalse(pairs(s).contains { $0.steps[1].flag == .enPassant })
    }

    func testQuickCastlingAsEitherStepOnce() throws {
        var s = try armed("4k3/8/8/8/8/8/8/R3K2R w - - 0 1")
        acquire(QuickCastling.id, by: .white, state: &s)
        let all = pairs(s)
        for step in 0...1 {
            XCTAssertTrue(all.contains { $0.steps[step].flag == .quickCastle }, "step \(step)")
        }
        XCTAssertFalse(all.contains { $0.steps.allSatisfy { $0.flag == .quickCastle } })
        let castleSecond = try XCTUnwrap(all.first { $0.steps[1].flag == .quickCastle })
        try e.apply(.multiMove(castleSecond), by: .white, to: &s)
        XCTAssertEqual(s.owned(QuickCastling.id, by: .white)?.usesRemaining, 0)
        assertHealthy(e, s)
    }

    func testPromotionOnEitherStep() throws {
        let fen = "7k/P7/8/8/8/8/8/4K3 w - - 0 1"
        var first = try armed(fen)
        try playPair(&first, "a7a8q", "a8a2")
        XCTAssertEqual(first.position[sq("a2")]?.kind, .queen)
        var second = try armed(fen)
        try playPair(&second, "e1e2", "a7a8n")
        XCTAssertEqual(second.position[sq("a8")]?.kind, .knight)
    }

    func testClockCooldownAndLogAdvanceOnce() throws {
        var s = try makeState(white: [double, VanguardSwap.id], clock: ClockConfig(initialMs: 60_000, incrementMs: 1_000))
        s.updateAugment(double, owner: .white) { $0.counters[DoubleTime.turnsKey] = 4 }
        s.updateAugment(VanguardSwap.id, owner: .white) { $0.cooldown = 3 }
        let before = s
        let pair = try XCTUnwrap(find(s, "e2e4", "d2d4"))
        try e.apply(.multiMove(pair), by: .white, elapsedMs: 2_000, to: &s)
        XCTAssertEqual(s[player: .white].clockMs, 59_000)
        XCTAssertEqual(s.turnsTaken, before.turnsTaken + 1)
        XCTAssertEqual(s.log.count, before.log.count + 1)
        XCTAssertEqual(s.owned(VanguardSwap.id, by: .white)?.cooldown, 2)
        XCTAssertEqual(turns(s), 5)
    }

    func testADraftBeforeTheDoubleTurnLeavesItWaiting() throws {
        var s = try draftEngine.newMatch(MatchConfig(seed: MatchSeed(3)))
        func lock() throws {
            while s.draft != nil {
                let color = draftEngine.actors(s)[0]
                let pick = try XCTUnwrap(
                    draftEngine.legalActions(s, for: color).first { if case .draftPick = $0 { true } else { false } })
                try draftEngine.apply(pick, by: color, to: &s)
            }
        }
        try lock()
        for color in PlayerColor.allCases { s[player: color].augments = [] }
        acquire(double, by: .white, state: &s)
        let shuffle = ["g1f3", "g8f6", "f3g1", "f6g8"]
        var plies = 0
        while s.draft == nil {
            play(draftEngine, &s, shuffle[plies % 4])
            plies += 1
        }
        let counted = turns(s)
        try lock()
        XCTAssertEqual(turns(s), counted)
        XCTAssertEqual(counted, plies / 2)
    }

    func testTwinStepAndDoubleTimeAreSeparateTurns() throws {
        var s = try armed(Position.startFEN, white: [TwinStep.id])
        s.updateAugment(TwinStep.id, owner: .white) { $0.usesRemaining = 1 }
        XCTAssertNotNil(find(s, "d2d3", "e2e3"))
        XCTAssertFalse(pairs(s, source: TwinStep.id).isEmpty)
        var viaDouble = s
        try playPair(&viaDouble, "d2d3", "e2e3")
        XCTAssertEqual(viaDouble.owned(TwinStep.id, by: .white)?.usesRemaining, 1)
        let twin = try XCTUnwrap(pairs(s, source: TwinStep.id).first)
        try e.apply(.multiMove(twin), by: .white, to: &s)
        XCTAssertEqual(s.owned(TwinStep.id, by: .white)?.usesRemaining, 0)
        XCTAssertEqual(turns(s), 5)
    }

    /// `apply` walks one pair; `legalActions` lists them all. Both must give the same verdict.
    func testTheValidatorAgreesWithTheListOnRandomAndCorruptedPairs() throws {
        var rng = DeterministicRNG(seed: MatchSeed(11), purpose: .simulation)
        let cards = [PhantomCavalry.id, QuickCastling.id, TwinStep.id]
        var legal = 0
        var illegal = 0
        for game in 0..<12 {
            var s = try makeState(white: [double, cards[game % cards.count]], black: [GlassCannon.id])
            acquire(cards[game % cards.count], by: .white, state: &s)
            s[player: .white].augments.removeLast()
            for _ in 0..<40 where !s.isOver {
                let listed = e.legalActions(s, for: s.sideToMove)
                let multi = listed.compactMap { if case .multiMove(let mm) = $0 { mm } else { nil } }
                if !multi.isEmpty {
                    let single = e.legalMoves(s, for: s.sideToMove)
                    for _ in 0..<12 {
                        var pair = try XCTUnwrap(rng.pick(multi))
                        switch rng.nextInt(below: 5) {
                        case 0: pair.steps.reverse()
                        case 1: pair.steps[1] = try XCTUnwrap(rng.pick(multi)).steps[1]
                        case 2: pair.steps[rng.nextInt(below: 2)] = try XCTUnwrap(rng.pick(single))
                        case 3: pair.source = pair.source == double ? TwinStep.id : double
                        default: if rng.nextInt(below: 2) == 0 { pair.steps.removeLast() }
                        }
                        let expected = listed.contains(.multiMove(pair))
                        var t = s
                        let accepted = (try? e.apply(.multiMove(pair), by: s.sideToMove, to: &t)) != nil
                        XCTAssertEqual(accepted, expected, "\(pair) in \(s.position.ascii)")
                        if expected { legal += 1 } else { illegal += 1 }
                    }
                }
                try e.apply(try XCTUnwrap(rng.pick(listed)), by: s.sideToMove, to: &s)
            }
        }
        XCTAssertGreaterThan(legal, 100)
        XCTAssertGreaterThan(illegal, 100)
    }

    func testRandomMatchesStayValidAndUseTheDoubleTurn() throws {
        let games = ProcessInfo.processInfo.environment["SOAK"] == "1" ? 500 : 20
        for (name, engine) in [("standard", e), ("fuzz", ChessEngine(catalog: TestAugments.fuzzCatalog()))] {
            var owned = 0
            var reached = 0
            var used = 0
            var tookKing = 0
            for seed in 0..<games {
                let report = RandomGame.play(engine: engine, seed: 70_000 + UInt64(seed), maxPlies: 250)
                XCTAssertEqual(report.violations, [], "\(name) seed \(seed)")
                let s = report.state
                let holders = PlayerColor.allCases.filter { s.owned(double, by: $0) != nil }
                if !holders.isEmpty {
                    owned += 1
                    if holders.contains(where: { turns(s, $0) >= 4 }) { reached += 1 }
                    let doubles = s.log.compactMap { entry -> MultiMove? in
                        if case .action(_, .multiMove(let mm), _) = entry, mm.source == double { return mm }
                        return nil
                    }
                    if !doubles.isEmpty { used += 1 }
                    if s.outcome?.reason == .kingCaptured, case .action(_, .multiMove(let mm), _)? = s.log.last,
                        mm.source == double
                    {
                        tookKing += 1
                    }
                }
                if seed % max(1, games / 50) == 0 {
                    XCTAssertEqual(try engine.replay(config: s.config, log: s.log), s, "\(name) seed \(seed)")
                    XCTAssertEqual(
                        RandomGame.play(engine: engine, seed: 70_000 + UInt64(seed), maxPlies: 250).state, s)
                }
                if (seed + 1) % 50 == 0 { print("soak \(name): \(seed + 1) games") }
            }
            print(
                "soak \(name): \(games) games; doubleTime owned in \(owned), double turn reached in \(reached), "
                    + "used in \(used), ended by a King capture in a double turn \(tookKing)")
            for triggered in [owned, reached, used] { XCTAssertGreaterThan(triggered, 0, name) }
            XCTAssertEqual(tookKing, 0, name)
        }
    }

    /// Release only (`PAIR_BENCH=1`): listing every pair in a middlegame position.
    func testTimeToListAllPairs() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PAIR_BENCH"] == "1", "set PAIR_BENCH=1 to measure")
        let s = try armed("r1bq1rk1/pp2bppp/2n2n2/2pp4/3P4/2N1PN2/PPQ1BPPP/R1B2RK1 w - - 0 9")
        var count = 0
        let time = ContinuousClock().measure {
            for _ in 0..<100 { count = pairs(s).count }
        }
        print("pairs: \(count) listed in \(time / 100) each")
    }
}
