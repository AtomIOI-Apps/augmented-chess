import ChessCoreTestSupport
import XCTest

@testable import ChessCore

private let e = ChessEngine()
private let rules3 = RuleConfig.forRules(3)!

private func state(_ fen: String, white: [AugmentID] = [], black: [AugmentID] = []) throws -> MatchState {
    try makeState(fen, rules: rules3, white: white, black: black)
}

private func ucis(_ s: MatchState) -> [String] { e.legalMoves(s, for: s.sideToMove).map(\.uci) }

private func kingName(_ s: MatchState, _ color: PlayerColor) -> String? { s.position.kingSquare(of: color)?.name }

private func shield(_ s: inout MatchState, _ square: String) {
    s.updateStatus(s.position[sq(square)]!.id) { $0.shield = 1 }
}

/// Puts White's Shattered Board one turn end before the fall of `group`.
private func arm(_ s: inout MatchState, group: Int) {
    s.updateAugment(ShatteredBoard.id, owner: .white) {
        $0.counters[ShatteredBoard.ticksKey] = 5
        $0.counters[ShatteredBoard.crackKey] = group
    }
}

private func assertCheckmate(
    _ s: MatchState, winner: PlayerColor, _ note: String = "", file: StaticString = #filePath, line: UInt = #line
) {
    XCTAssertEqual(s.outcome?.reason, .checkmate, note, file: file, line: line)
    XCTAssertEqual(s.outcome?.winner, winner, note, file: file, line: line)
    assertHealthy(e, s, file: file, line: line)
}

/// Resolves a draft in which both sides have locked these picks.
private func draft(_ s: inout MatchState, white: AugmentID? = nil, black: AugmentID? = nil) {
    let players = [white, black].map { PlayerDraft(offers: [], deck: [], seen: [], pick: $0, locked: true) }
    s.phase = .draft(DraftState(stage: 0, tier: .prismatic, players: players))
    e.resolveDraftIfReady(&s)
}

/// Rules 3 with every card (one test per ruling).
final class StandardRulesCardTests: XCTestCase {
    // MARK: Who gives check

    func testTheProjectionSaysWhoGivesCheck() throws {
        func checks(_ fen: String, white: [AugmentID] = []) throws -> [CheckView] {
            e.projection(try state(fen, white: white), viewer: .white).checks
        }
        XCTAssertEqual(try checks("4k3/8/8/8/8/8/8/4K3 w - - 0 1"), [])
        XCTAssertEqual(try checks("4k3/8/8/8/8/8/8/K3R3 b - - 0 1"), [CheckView(king: sq("e8"), color: .black, attackers: [sq("e1")])])
        XCTAssertEqual(try checks("4k3/8/8/8/8/5n2/8/4K3 w - - 0 1"), [CheckView(king: sq("e1"), color: .white, attackers: [sq("f3")])])
        XCTAssertEqual(try checks("4k3/8/3N4/8/8/8/8/K3R3 b - - 0 1").first?.attackers.count, 2)
        var s = try state("R2N3k/6pp/8/8/8/8/8/K7 w - - 0 1")
        play(e, &s, "d8e6")
        XCTAssertEqual(s.outcome?.reason, .checkmate)
        XCTAssertEqual(e.projection(s, viewer: .black).checks, [CheckView(king: sq("h8"), color: .black, attackers: [sq("a8")])])
    }

    // MARK: Phantom Cavalry

    func testAGhostThatIsAboutToGoDoesNotStopAMate() throws {
        var s = try state("R2N3k/6pp/8/8/8/8/8/K7 w - - 0 1", white: [PhantomCavalry.id])
        play(e, &s, "d8e6")
        XCTAssertEqual(s.tiles[sq("d8").index].kind, .ghost)
        XCTAssertEqual(e.attackers(of: sq("h8"), by: .white, in: s), [sq("a8")])
        assertCheckmate(s, winner: .white)
    }

    func testAPinnedKnightMayGoAndTheCheckComesLater() throws {
        var s = try state("4r1k1/8/8/8/8/8/4N3/4K3 w - - 0 1", white: [PhantomCavalry.id])
        play(e, &s, "e2c3")
        assertHealthy(e, s)
        XCTAssertFalse(e.isInCheck(s, .white))
        play(e, &s, "g8g7")
        XCTAssertFalse(s.isOver)
        XCTAssertTrue(e.isInCheck(s, .white))
    }

    // MARK: Two moves in one turn

    func testTheFirstOfTwoMovesMustAnswerTheCheck() throws {
        for (fen, card) in [
            ("4r1k1/pppp1ppp/8/8/8/2N5/PPPP1PPP/R1BQKB1R w KQ - 0 1", DoubleTime.id),
            ("4r1k1/8/8/8/Q7/8/3P1P2/3QKB2 w - - 0 1", DoubleTime.id),
            ("6k1/8/8/8/1b6/8/PPP2PPP/4K3 w - - 0 1", TwinStep.id),
        ] {
            var s = try state(fen, white: [card])
            s.updateAugment(card, owner: .white) {
                $0.usesRemaining = 1
                $0.counters[DoubleTime.turnsKey] = 4
            }
            XCTAssertTrue(e.isInCheck(s, .white), fen)
            let single = Set(e.legalMoves(s, for: .white))
            let pairs = e.optionalMultiMoves(s, for: .white, source: card)
            XCTAssertFalse(pairs.isEmpty, fen)
            for pair in pairs {
                XCTAssertTrue(single.contains(pair.steps[0]), pair.steps.map(\.uci).joined(separator: " "))
                XCTAssertFalse(pair.steps.contains { $0.to == s.position.kingSquare(of: .black) })
                XCTAssertTrue(e.isLegalPlayAction(.multiMove(pair), by: .white, in: s))
                XCTAssertFalse(e.isInCheck(try e.applying(.multiMove(pair), by: .white, to: s), .white))
            }
        }
    }

    func testOnlyTheEndOfADoubleTurnCountsAsACheck() throws {
        var start = try state("6k1/8/8/8/8/8/8/K2Q4 w - - 0 1", white: [DoubleTime.id, SixfoldCheck.id])
        start.updateAugment(DoubleTime.id, owner: .white) { $0.counters[DoubleTime.turnsKey] = 4 }
        for (steps, checks) in [(["d1d8", "d8d7"], 0), (["d1d7", "d7d8"], 1)] {
            var s = start
            let pair = try XCTUnwrap(
                e.optionalMultiMoves(s, for: .white).first { $0.steps.map(\.uci) == steps }, "\(steps)")
            try e.apply(.multiMove(pair), by: .white, to: &s)
            XCTAssertEqual(s.owned(SixfoldCheck.id, by: .white)?.counter(SixfoldCheck.counterKey), checks, "\(steps)")
        }
    }

    // MARK: Castling and the King

    func testQuickCastlingAnswersACheckOnce() throws {
        let fen = "r5k1/8/8/8/8/6n1/1n1P1P2/R3K3 b - - 0 1"
        var s = try state(fen, white: [QuickCastling.id])
        play(e, &s, "a8e8")
        XCTAssertFalse(s.isOver)
        XCTAssertEqual(e.legalMoves(s, for: .white).map(\.flag), [.quickCastle])
        play(e, &s, "e1a1")
        XCTAssertEqual(kingName(s, .white), "c1")
        assertHealthy(e, s)

        var used = try state(fen, white: [QuickCastling.id])
        used.updateAugment(QuickCastling.id, owner: .white) { $0.usesRemaining = 0 }
        play(e, &used, "a8e8")
        assertCheckmate(used, winner: .black)
    }

    func testAnAscendedMonarchCastlesPastAPawn() throws {
        let fen = "6k1/8/8/8/8/8/6p1/R3K2R w KQ - 0 1"
        for (cards, expected) in [([AscendedMonarch.id], true), ([], false)] {
            let s = try state(fen, white: cards)
            XCTAssertEqual(moves(e, s, from: "e1").contains { $0.flag == .castleKingside }, expected)
        }
    }

    func testAnAscendedMonarchAttacksTwoSquaresAway() throws {
        let fen = "8/4k3/8/8/4K3/8/8/R7 b - - 0 1"
        XCTAssertTrue(ucis(try state(fen)).contains("e7e6"))
        let s = try state(fen, white: [AscendedMonarch.id])
        XCTAssertFalse(ucis(s).contains("e7e6"))
        XCTAssertTrue(ucis(s).contains("e7d6"))
    }

    // MARK: Mates through a card's movement

    func testMatesThatNeedTheCard() throws {
        for (card, fen, move) in [
            (KnightlyMajesty.id, "6rk/6pp/8/8/8/5Q2/8/6K1 w - - 0 1", "f3f7"),
            (ForwardMarch.id, "7k/p7/6KP/8/8/8/8/8 w - - 0 1", "h6h7"),
            (FlankGuard.id, "3N2k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1", "a1a8"),
            (RicochetBishops.id, "5bkr/6pp/8/8/8/3B4/8/6K1 w - - 0 1", "d3b1"),
        ] {
            var s = try state(fen, white: [card])
            play(e, &s, move)
            assertCheckmate(s, winner: .white, card.rawValue)
            var plain = try state(fen)
            play(e, &plain, move)
            XCTAssertFalse(plain.isOver, card.rawValue)
        }
    }

    func testAnHeirMatesWithItsPromotion() throws {
        let fen = "8/7R/k7/4P2R/8/8/8/6K1 w - - 0 1"
        var s = try state(fen, white: [HeirApparent.id])
        s.updateStatus(s.position[sq("e5")]!.id) { $0.isHeir = true }
        play(e, &s, "e5e6q")
        assertCheckmate(s, winner: .white)
        var plain = try state(fen)
        play(e, &plain, "e5e6")
        XCTAssertFalse(plain.isOver)
    }

    func testQuietStepsGiveNoCheckButMayOpenALine() throws {
        for (card, fen, move, checkers) in [
            (Sidestep.id, "8/8/8/8/2P1k3/8/8/K7 w - - 0 1", "c4d4", []),
            (Sidestep.id, "8/8/4k3/8/8/4P3/8/K3R3 w - - 0 1", "e3d3", ["e1"]),
            (Crossover.id, "8/8/4k3/8/4B3/8/8/K7 w - - 0 1", "e4e5", []),
            (Crossover.id, "8/8/4k3/8/8/4B3/8/K3R3 w - - 0 1", "e3d3", ["e1"]),
        ] as [(AugmentID, String, String, [String])] {
            var s = try state(fen, white: [card])
            play(e, &s, move)
            XCTAssertEqual(e.isInCheck(s, .black), !checkers.isEmpty, "\(card.rawValue) \(move)")
            XCTAssertEqual(
                e.attackers(of: s.position.kingSquare(of: .black)!, by: .white, in: s).map(\.name), checkers)
        }
    }

    // MARK: Arrivals

    func testAnArrivingPawnBlocksTheCheck() throws {
        let fen = "6k1/8/8/8/8/8/r6K/7N w - - 0 1"
        XCTAssertFalse(ucis(try state(fen)).contains("h1g3"))
        var s = try state(fen, white: [Reinforcements.id])
        s.updateAugment(Reinforcements.id, owner: .white) { $0.counters[Reinforcements.waitingKey] = 1 }
        play(e, &s, "h1g3")
        XCTAssertFalse(e.isInCheck(s, .white))
        assertHealthy(e, s)
    }

    func testAReturningPieceBlocksTheCheck() throws {
        let fen = "6k1/8/8/3p4/4P3/8/8/r3K3 w - - 0 1"
        XCTAssertFalse(ucis(try state(fen)).contains("e4d5"))
        var s = try state(fen, white: [NecromancersToll.id])
        s.updateAugment(NecromancersToll.id, owner: .white) { $0.counters[NecromancersToll.soulsKey] = 3 }
        s[player: .black].captured.append(Piece(.bishop, .white, id: 90))
        play(e, &s, "e4d5")
        XCTAssertEqual(s.position[sq("c1")]?.kind, .bishop)
        XCTAssertFalse(e.isInCheck(s, .white))
        assertHealthy(e, s)
    }

    // MARK: Vanguard Swap

    func testASwapPreventsMateAndStalemate() throws {
        for (fen, move, squares, reason) in [
            ("r6k/8/8/8/8/8/5PRP/6K1 b - - 0 1", "a8a1", ["g1", "g2"], OutcomeReason.checkmate),
            ("3r2k1/8/8/8/8/1p6/1P6/BK6 b - - 0 1", "d8c8", ["a1", "b1"], .stalemate),
        ] {
            var s = try state(fen, white: [VanguardSwap.id])
            play(e, &s, move)
            XCTAssertFalse(s.isOver)
            let swap = Action.ability(AbilityActivation(source: VanguardSwap.id, squares: squares.map(sq)))
            XCTAssertEqual(e.legalActions(s, for: .white), [swap])
            try e.apply(swap, by: .white, to: &s)
            assertHealthy(e, s)
            var plain = try state(fen)
            play(e, &plain, move)
            XCTAssertEqual(plain.outcome?.reason, reason)
        }
    }

    // MARK: Shields

    func testCapturingAShieldedAttackerIsNoAnswer() throws {
        var s = try state("6k1/8/8/4r2R/8/8/8/4K3 w - - 0 1")
        XCTAssertTrue(ucis(s).contains("h5e5"))
        shield(&s, "e5")
        XCTAssertFalse(ucis(s).contains("h5e5"))
    }

    func testABouncedSliderMayBlockTheCheck() throws {
        var s = try state("4r1k1/8/8/5p2/8/8/8/1B2K3 w - - 0 1")
        XCTAssertFalse(ucis(s).contains("b1f5"))
        shield(&s, "f5")
        play(e, &s, "b1f5")
        XCTAssertEqual(s.position[sq("e4")]?.kind, .bishop)
        XCTAssertFalse(e.isInCheck(s, .white))
    }

    func testAKingMayBreakAShieldOnAProtectedPiece() throws {
        var s = try state("4r1k1/8/8/8/8/8/4n3/4K3 w - - 0 1")
        XCTAssertFalse(ucis(s).contains("e1e2"))
        shield(&s, "e2")
        play(e, &s, "e1e2")
        XCTAssertEqual(kingName(s, .white), "e1")
        XCTAssertEqual(s.status(of: s.position[sq("e2")]!.id).shield, 0)
    }

    func testAKingNeverGetsAShield() throws {
        var s = try state("6k1/8/8/8/8/8/8/4K3 w - - 0 1", white: [SanctuaryTiles.id])
        s.placeTile(TileState(.sanctuary, owner: .white, source: SanctuaryTiles.id), at: sq("e2"), owner: .white)
        play(e, &s, "e1e2")
        let king = s.position[sq("e2")]!
        XCTAssertEqual(s.status(of: king.id).shield, 0)
        XCTAssertEqual(s.tiles[sq("e2").index].kind, .sanctuary)
        s.grantShield(sq("e2"), owner: .white, source: nil)
        XCTAssertEqual(s.status(of: king.id).shield, 0)
    }

    // MARK: Sixfold Check

    func testMateGoesBeforeTheSixthCheck() throws {
        for (fen, mate) in [("6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1", true), ("6k1/8/8/8/8/8/8/R5K1 w - - 0 1", false)] {
            var s = try state(fen, white: [SixfoldCheck.id])
            s.updateAugment(SixfoldCheck.id, owner: .white) { $0.counters[SixfoldCheck.counterKey] = 5 }
            play(e, &s, "a1a8")
            XCTAssertEqual(s.outcome?.winner, .white)
            XCTAssertEqual(s.outcome?.reason == .checkmate, mate)
        }
    }

    // MARK: Shattered Board

    func testAPushedKingLooksForASafeSquare() throws {
        let fen = "6r1/4k3/8/8/8/2N5/8/7K w - - 0 1"
        for (rules, refuge) in [(rules3, "h2"), (RuleConfig(), "g2")] {
            var s = try makeState(fen, rules: rules, white: [ShatteredBoard.id])
            arm(&s, group: 1)
            play(e, &s, "c3b5")
            XCTAssertEqual(kingName(s, .white), refuge)
            XCTAssertEqual(s.kingCaptureBanTurns, rules.isStandard ? 0 : 1)
            assertHealthy(e, s)
        }
    }

    func testAnAttackerThatFallsThisTurnNeedsNoAnswer() throws {
        let fen = "r5k1/8/8/8/K7/8/7P/8 w - - 0 1"
        XCTAssertFalse(ucis(try state(fen)).contains("h2h3"))
        var s = try state(fen, white: [ShatteredBoard.id])
        arm(&s, group: 1)
        play(e, &s, "h2h3")
        assertHealthy(e, s)
    }

    /// Every free square is attacked, so the push would leave the own King in check.
    func testATurnIsIllegalIfTheOwnKingIsPushedIntoCheck() throws {
        let fen = "4r1k1/4r3/1r6/P1r5/3r4/2r5/1r6/3r2BK w - - 0 1"
        var s = try state(fen, white: [ShatteredBoard.id])
        XCTAssertTrue(ucis(s).contains("a5a6"))
        arm(&s, group: 1)
        XCTAssertFalse(ucis(s).contains("a5a6"))
    }

    // MARK: Drafts

    func testAMateGoesBeforeADueDraft() throws {
        for (move, mate) in [("d8h4", true), ("d8g5", false)] {
            var s = try state("rnbqkbnr/pppp1ppp/8/4p3/6P1/5P2/PPPPP2P/RNBQKBNR b KQkq - 0 2")
            s.config.draft = MatchConfig().draft
            s.nextStageIndex = try XCTUnwrap(s.config.draft.stagesAfterFullTurns.firstIndex(of: 7))
            s.turnsTaken = 13
            play(e, &s, move)
            XCTAssertEqual(s.outcome?.reason == .checkmate, mate)
            XCTAssertEqual(s.draft != nil, !mate)
        }
    }

    func testADraftMayAttackTheSideToMove() throws {
        var s = try state("6k1/8/8/4b3/8/8/8/4K3 w - - 0 1")
        draft(&s, black: Recombobulator.id)
        XCTAssertFalse(s.isOver)
        XCTAssertTrue(e.isInCheck(s, .white))
        assertAllAnswersAreSafe(s)

        var mated = try state("6k1/8/8/8/8/8/5PPP/b5K1 w - - 0 1")
        draft(&mated, black: Recombobulator.id)
        assertCheckmate(mated, winner: .black)
    }

    func testADraftMayAttackTheOtherSide() throws {
        var s = try state("4k3/8/8/8/4B3/8/8/K7 w - - 0 1")
        draft(&s, white: Recombobulator.id)
        assertHealthy(e, s)
        XCTAssertTrue(e.isInCheck(s, .black))
        assertAllAnswersAreSafe(s)
        play(e, &s, "a1b1")
        XCTAssertFalse(s.isOver)
        XCTAssertTrue(e.isInCheck(s, .black))
        assertAllAnswersAreSafe(s)
    }

    func testADraftMayAttackBothKings() throws {
        var s = try state("B6k/8/8/8/b5K1/8/8/8 w - - 0 1")
        draft(&s, white: Recombobulator.id, black: Recombobulator.id)
        XCTAssertFalse(s.isOver)
        XCTAssertTrue(e.isInCheck(s, .white))
        XCTAssertTrue(e.isInCheck(s, .black))
        assertAllAnswersAreSafe(s)
    }

    private func assertAllAnswersAreSafe(_ s: MatchState, file: StaticString = #filePath, line: UInt = #line) {
        let mover = s.sideToMove
        let actions = e.legalActions(s, for: mover)
        XCTAssertFalse(actions.isEmpty, file: file, line: line)
        for action in actions {
            if case .move(let m) = action { XCTAssertNotEqual(s.position[m.to]?.kind, .king, file: file, line: line) }
            var after = s
            XCTAssertNoThrow(try e.apply(action, by: mover, to: &after), file: file, line: line)
            XCTAssertFalse(e.isInCheck(after, mover), "\(action)", file: file, line: line)
        }
    }

    func testBountyHunterChangesNothing() throws {
        let fen = "4r1k1/8/8/8/8/8/3P4/3QK3 w - - 0 1"
        XCTAssertEqual(ucis(try state(fen, white: [BountyHunter.id])), ucis(try state(fen)))
    }

    // MARK: Random matches

    /// 40 matches, or all 300 with ALL_RANDOM_MATCHES=1.
    func testRandomMatches() throws {
        let games = ProcessInfo.processInfo.environment["ALL_RANDOM_MATCHES"] == "1" ? 300 : 40
        var owned = Set<AugmentID>()
        var reasons: [String: Int] = [:]
        var endedByDraft = 0
        for seed in 0..<games {
            let report = RandomGame.play(engine: e, seed: 90_000 + UInt64(seed), maxPlies: 200, rules: rules3)
            XCTAssertEqual(report.violations, [], "seed \(seed)")
            let s = report.state
            for c in PlayerColor.allCases {
                XCTAssertNotNil(s.position.kingSquare(of: c), "seed \(seed)")
                owned.formUnion(s[player: c].augments.map(\.id))
            }
            let reason = try XCTUnwrap(s.outcome?.reason)
            reasons["\(reason)", default: 0] += 1
            if reason == .checkmate || reason == .stalemate {
                switch s.log.last {
                case .action(_, let action, _)? where action.isDraftAction: endedByDraft += 1
                case .timeout?: endedByDraft += 1
                default: break
                }
            }
            if seed.isMultiple(of: 2) { try assertListAndTestAgree(s, seed: seed) }
            try assertReplaysAndSurvivesJSON(s, seed: seed)
        }
        print("rules 3 random: \(games) games, \(endedByDraft) ended by a draft, \(reasons.sorted { $0.key < $1.key })")
        XCTAssertEqual(owned, Set(e.catalog.ids))
    }

    /// The log gives the same match again, and every tenth state is the same after a trip through JSON.
    private func assertReplaysAndSurvivesJSON(_ played: MatchState, seed: Int) throws {
        XCTAssertEqual(try e.replay(config: played.config, log: played.log), played, "seed \(seed)")
        var s = try e.newMatch(played.config)
        for (i, entry) in played.log.enumerated() {
            switch entry {
            case .action(let c, let action, let ms): try e.apply(action, by: c, elapsedMs: ms, to: &s)
            case .timeout(let c): e.timeout(c, state: &s)
            }
            if s.phase == .play {
                XCTAssertEqual(s.positionHistory?.last, e.positionKey(s), "seed \(seed) entry \(i)")
                XCTAssertLessThan(s.position.halfmoveClock, 100, "seed \(seed) entry \(i)")
            }
            guard i.isMultiple(of: 10) else { continue }
            let back = try JSONDecoder().decode(MatchState.self, from: JSONEncoder().encode(s))
            XCTAssertEqual(back, s, "seed \(seed) entry \(i)")
        }
    }

    /// Replays a match. On every eighth turn `isLegalPlayAction` must agree with the full list: for
    /// all single moves and abilities, and for a spread of two-move turns, legal and not.
    private func assertListAndTestAgree(_ played: MatchState, seed: Int) throws {
        var s = try e.newMatch(played.config)
        for entry in played.log {
            if case .play = s.phase, (s.turnsTaken + seed / 2) % 8 == 0 {
                let color = s.sideToMove
                let list = e.legalActions(s, for: color)
                let legal = Set(list)
                var candidates = Set(e.pseudoMoves(s, for: color).map { Action.move($0) })
                for card in s[player: color].augments {
                    let all = e.catalog.behavior(card.id)?.abilities(owner: color, state: s, engine: e) ?? []
                    candidates.formUnion(all.map { .ability($0) })
                }
                var pairs: [MultiMove] = []
                for action in list {
                    if case .multiMove(let pair) = action { pairs.append(pair) } else { candidates.insert(action) }
                }
                for i in stride(from: 0, to: pairs.count, by: max(1, pairs.count / 24)) {
                    let pair = pairs[i]
                    let other = pairs[(i + pairs.count / 2) % pairs.count]
                    candidates.insert(.multiMove(pair))
                    // Mostly illegal: the second move of a turn that began differently.
                    candidates.insert(.multiMove(MultiMove(source: pair.source, steps: [pair.steps[0], other.steps.last!])))
                }
                for action in candidates {
                    XCTAssertEqual(
                        e.isLegalPlayAction(action, by: color, in: s), legal.contains(action),
                        "seed \(seed) turn \(s.turnsTaken) \(action)")
                }
                for c in PlayerColor.allCases {
                    let king = try XCTUnwrap(s.position.kingSquare(of: c))
                    let landing = e.pseudoMoves(s, for: c.opponent, includeCastling: false).filter { $0.to == king }
                    XCTAssertEqual(Set(e.augmentedAttackers(of: king, by: c.opponent, in: s)), Set(landing.map(\.from)))
                }
            }
            switch entry {
            case .action(let c, let action, let ms): try e.apply(action, by: c, elapsedMs: ms, to: &s)
            case .timeout(let c): e.timeout(c, state: &s)
            }
        }
        XCTAssertEqual(s, played, "seed \(seed)")
    }

    func testTimeToListAllPairs() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PAIR_BENCH"] == "1", "set PAIR_BENCH=1 to measure")
        for (name, rules) in [("rules 2", RuleConfig()), ("rules 3", rules3)] {
            var s = try makeState(
                "r1bq1rk1/pp2bppp/2n2n2/2pp4/3P4/2N1PN2/PPQ1BPPP/R1B2RK1 w - - 0 9", rules: rules,
                white: [DoubleTime.id])
            s.updateAugment(DoubleTime.id, owner: .white) { $0.counters[DoubleTime.turnsKey] = 4 }
            var count = 0
            let time = ContinuousClock().measure {
                for _ in 0..<100 { count = e.optionalMultiMoves(s, for: .white).count }
            }
            print("\(name): \(count) pairs listed in \(time / 100) each")
        }
    }
}
