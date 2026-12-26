import ChessCoreTestSupport
import XCTest

@testable import ChessCore

private let e = ChessEngine()
private let rules3 = RuleConfig.forRules(3)!
private let kings = "4k3/8/8/8/8/8/8/4K3 w - - 0 1"

/// The position with these cards as the first one of the history.
private func state(
    _ fen: String = Position.startFEN, white: [AugmentID] = [], black: [AugmentID] = [], clock: ClockConfig? = nil
) throws -> MatchState {
    var s = try makeState(fen, rules: rules3, white: white, black: black, clock: clock)
    s.positionHistory = nil
    _ = e.countPosition(&s)
    return s
}

/// Plays all moves and expects the match to go on up to the last one.
private func playAll(_ s: inout MatchState, _ moves: String, file: StaticString = #filePath, line: UInt = #line) {
    for uci in moves.split(separator: " ") {
        XCTAssertFalse(s.isOver, "over before \(uci): \(String(describing: s.outcome))", file: file, line: line)
        guard !s.isOver else { return }
        play(e, &s, String(uci), file: file, line: line)
    }
}

private func assertDraw(
    _ s: MatchState, _ reason: OutcomeReason, file: StaticString = #filePath, line: UInt = #line
) {
    XCTAssertEqual(s.outcome, MatchOutcome(winner: nil, reason: reason), file: file, line: line)
}

private func swap(_ s: inout MatchState, _ a: String, _ b: String) throws {
    let ability = AbilityActivation(source: VanguardSwap.id, squares: [sq(a), sq(b)])
    try e.apply(.ability(ability), by: s.sideToMove, to: &s)
}

private func draft(_ s: inout MatchState, white: AugmentID? = nil) {
    let players = [white, nil].map { PlayerDraft(offers: [], deck: [], seen: [], pick: $0, locked: true) }
    s.phase = .draft(DraftState(stage: 0, tier: .silver, players: players))
    e.resolveDraftIfReady(&s)
}

/// The automatic draws of rules 3 and the flag that falls.
final class StandardDrawTests: XCTestCase {
    private let shuffle = "g1f3 g8f6 f3g1 f6g8"

    // MARK: Repetition

    func testTheThirdOccurrenceIsADraw() throws {
        var s = try e.newMatch(MatchConfig(seed: MatchSeed(1), rules: rules3, draft: .none))
        playAll(&s, shuffle)
        XCTAssertFalse(s.isOver)
        playAll(&s, shuffle)
        assertDraw(s, .threefoldRepetition)
        XCTAssertEqual(s.turnsTaken, 8)
        XCTAssertEqual(try e.replay(config: s.config, log: s.log), s)
    }

    func testOlderRulesKeepNoHistoryAndNoDraws() throws {
        for number in [1, 2] {
            var s = try e.newMatch(MatchConfig(seed: MatchSeed(1), rules: RuleConfig.forRules(number)!, draft: .none))
            for _ in 0..<3 { playAll(&s, shuffle) }
            XCTAssertFalse(s.isOver)
            XCTAssertNil(s.positionHistory)
            XCTAssertFalse(String(decoding: try JSONEncoder().encode(s), as: UTF8.self).contains("positionHistory"))
        }
        var s = try makeState("7k/8/8/8/8/8/R7/K7 w - - 99 80")
        play(e, &s, "a2b2")
        XCTAssertFalse(s.isOver)
        s = try makeState("8/8/8/3k4/8/8/1r6/KB6 w - - 0 1")
        play(e, &s, "a1b2")
        XCTAssertFalse(s.isOver)
    }

    func testALostCastlingRightMakesAnotherPosition() throws {
        var s = try state("4k3/p7/8/8/8/8/P7/4K2R w K - 0 1")
        let tour = "e1e2 e8e7 e2e1 e7e8"
        playAll(&s, tour)
        playAll(&s, tour)
        // The start counts apart; the position after the first move is the first to come three times.
        XCTAssertFalse(s.isOver)
        play(e, &s, "e1e2")
        assertDraw(s, .threefoldRepetition)
    }

    func testEnPassantCountsOnlyIfItCanBePlayed() throws {
        func keys(_ fen: String) throws -> [UInt64] {
            var s = try state(fen)
            let with = e.positionKey(s)
            XCTAssertNotNil(s.position.enPassant)
            s.position.enPassant = nil
            return [with, e.positionKey(s)]
        }
        for fen in [
            "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1",  // no Pawn beside it
            "8/8/8/K2pP2r/8/8/8/7k w - d6 0 1",  // the capture would open the rank
        ] {
            let pair = try keys(fen)
            XCTAssertEqual(pair[0], pair[1], fen)
        }
        let pair = try keys("rnbqkbnr/ppp1pppp/8/8/3pP3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1")
        XCTAssertNotEqual(pair[0], pair[1])
    }

    func testASwapCanBringAPawnBack() throws {
        var s = try state("6k1/8/8/8/8/2N5/4P3/K7 w - - 0 1", white: [VanguardSwap.id])
        let start = e.positionKey(s)
        let board = s.position.board
        playAll(&s, "e2e3 g8h8 c3e2 h8h7")
        try swap(&s, "e2", "e3")
        playAll(&s, "h7g8 e3d5 g8h8 d5c3 h8g8")
        // The same board, but the card is not ready again.
        XCTAssertEqual(s.position.board, board)
        XCTAssertEqual(s.owned(VanguardSwap.id, by: .white)?.cooldown, 1)
        XCTAssertNotEqual(e.positionKey(s), start)
        playAll(&s, "c3d5 g8h8 d5c3 h8g8")
        XCTAssertEqual(e.positionKey(s), start)
        XCTAssertEqual(s.positionHistory?.filter { $0 == start }.count, 2)
    }

    func testDoubleTimeCountsTheDistanceToTheDoubleTurn() throws {
        var s = try state(white: [DoubleTime.id])
        // The board returns every 4 turns, board and distance together every 20.
        for _ in 0..<10 { playAll(&s, shuffle) }
        XCTAssertEqual(s.turnsTaken, 40)
        assertDraw(s, .threefoldRepetition)
    }

    func testPerpetualCheckAndSixfold() throws {
        let fen = "6k1/6p1/8/7Q/8/8/8/6K1 w - - 0 1"
        let checks = "h5e8 g8h7 e8h5 h7g8"
        var plain = try state(fen)
        playAll(&plain, checks + " " + checks)
        assertDraw(plain, .threefoldRepetition)

        var s = try state(fen, white: [SixfoldCheck.id])
        playAll(&s, checks + " " + checks + " h5e8 g8h7 e8h5")
        XCTAssertEqual(s.outcome, MatchOutcome(winner: .white, reason: .augmentWin(SixfoldCheck.id)))
    }

    func testShatteredBoardRepeatsNothingBeforeTheLastFall() throws {
        var s = try state("8/8/3k4/4p3/4P3/3K4/8/8 w - - 0 1", white: [ShatteredBoard.id])
        let tour = ["d3e3", "d6e6", "e3d3", "e6d6"]
        while !s.isOver, s.turnsTaken < 60 {
            play(e, &s, tour[s.turnsTaken % 4])
            let history = try XCTUnwrap(s.positionHistory)
            if [6, 12, 18].contains(s.turnsTaken) {
                XCTAssertEqual(history.count, 1)
                XCTAssertEqual(s.position.halfmoveClock, 0)
            }
            if s.turnsTaken < 18 { XCTAssertEqual(Set(history).count, history.count) }
        }
        // The position after the last fall is the first one that can return.
        XCTAssertEqual(s.turnsTaken, 26)
        assertDraw(s, .threefoldRepetition)
    }

    func testTheKeySeesWhatCanStillHappen() throws {
        let base = try state("4k3/8/8/8/8/8/4P3/R3K3 w Q - 0 1", white: [Reinforcements.id])
        let key = e.positionKey(base)
        func differs(_ note: String, _ change: (inout MatchState) -> Void) {
            var s = base
            change(&s)
            XCTAssertNotEqual(e.positionKey(s), key, note)
        }
        let pawn = base.position[sq("e2")]!.id
        differs("side") { $0.position.sideToMove = .black }
        differs("castling") { $0.position.castling = [] }
        differs("shield") { $0.updateStatus(pawn) { $0.shield = 1 } }
        differs("heir") { $0.updateStatus(pawn) { $0.isHeir = true } }
        differs("tag") { $0.updateStatus(pawn) { $0.tags["regrow"] = 2 } }
        differs("void") { $0.tiles[0] = TileState(.void) }
        differs("card") { $0[player: .black].augments = [OwnedAugment(id: Sidestep.id, stage: 0)] }
        differs("waiting") { $0.updateAugment(Reinforcements.id, owner: .white) { $0.counters[Reinforcements.waitingKey] = 1 } }
        differs("uses") { $0.updateAugment(Reinforcements.id, owner: .white) { $0.usesRemaining = 1 } }

        var same = base
        same.turnsTaken = 40
        same.position.halfmoveClock = 7
        same.position.fullmoveNumber = 21
        same.position[sq("e2")] = Piece(.pawn, .white, id: 77)
        same[player: .white].clockMs = 5
        same[player: .white].bonusRerolls = 2
        same[player: .black].captured = [Piece(.queen, .white, id: 78)]
        same.updateAugment(Reinforcements.id, owner: .white) { $0.counters["never"] = 0 }
        XCTAssertEqual(e.positionKey(same), key)

        // A Ghost counts by the turns it has left.
        var early = base
        var late = base
        early.tiles[20] = TileState(.ghost, owner: .white, expiresAtTurn: 2)
        late.tiles[20] = TileState(.ghost, owner: .white, expiresAtTurn: 12)
        XCTAssertNotEqual(e.positionKey(early), e.positionKey(late))
        late.turnsTaken = 10
        XCTAssertEqual(e.positionKey(early), e.positionKey(late))

        // The turn of the last payment does not matter, the captures do.
        var toll = try state(white: [NecromancersToll.id])
        let unpaid = e.positionKey(toll)
        toll.updateAugment(NecromancersToll.id, owner: .white) { $0.counters[NecromancersToll.paidKey] = 9 }
        XCTAssertEqual(e.positionKey(toll), unpaid)
        toll.updateAugment(NecromancersToll.id, owner: .white) { $0.counters[NecromancersToll.soulsKey] = 1 }
        XCTAssertNotEqual(e.positionKey(toll), unpaid)
    }

    // MARK: Fifty moves

    func testFiftyMoves() throws {
        var s = try state("7k/8/8/8/8/8/R7/K7 w - - 99 80")
        play(e, &s, "a2b2")
        assertDraw(s, .fiftyMoveRule)

        s = try state("7k/8/8/8/8/8/R7/K7 w - - 98 80")
        play(e, &s, "a2b2")
        XCTAssertFalse(s.isOver)
        XCTAssertEqual(s.position.halfmoveClock, 99)

        s = try state("7k/8/6K1/8/8/8/R7/8 w - - 99 80")
        play(e, &s, "a2a8")
        XCTAssertEqual(s.outcome, MatchOutcome(winner: .white, reason: .checkmate))
    }

    /// Plays one turn from counter 10 and returns the counter and the length of the history.
    private func count(
        _ fen: String, _ card: AugmentID? = nil, file: StaticString = #filePath, line: UInt = #line,
        prepare: (inout MatchState) -> Void = { _ in }, turn: (inout MatchState) throws -> Void
    ) throws -> [Int] {
        var s = try state(fen + " w - - 10 20", white: card.map { [$0] } ?? [])
        prepare(&s)
        try turn(&s)
        XCTAssertFalse(s.isOver, file: file, line: line)
        XCTAssertEqual(s.turnsTaken, 1, file: file, line: line)
        return [s.position.halfmoveClock, s.positionHistory?.count ?? 0]
    }

    func testOneTurnAddsOne() throws {
        let pair = try count("4k3/8/8/8/8/8/8/R3K1N1", DoubleTime.id) {
            $0.updateAugment(DoubleTime.id, owner: .white) { $0.counters[DoubleTime.turnsKey] = 4 }
        } turn: { s in
            let wanted = ["a1a2", "g1f3"]
            let double = try XCTUnwrap(e.optionalMultiMoves(s, for: .white).first { $0.steps.map(\.uci) == wanted })
            try e.apply(.multiMove(double), by: .white, to: &s)
        }
        XCTAssertEqual(pair, [11, 2], "double turn")
        XCTAssertEqual(try count("4k3/8/8/8/3P4/8/8/4K3", Sidestep.id) { play(e, &$0, "d4e4") }, [11, 2], "sidestep")
        let hit = try count("r3k3/8/8/8/8/8/8/R3K3") { s in
            s.updateStatus(s.position[sq("a8")]!.id) { $0.shield = 1 }
        } turn: { play(e, &$0, "a1a8") }
        XCTAssertEqual(hit, [11, 2], "shield")
        XCTAssertEqual(try count("4k3/8/8/8/8/8/8/RN2K3", VanguardSwap.id) { try swap(&$0, "a1", "b1") }, [11, 2], "swap")
    }

    func testWhatStartsTheCountAgain() throws {
        XCTAssertEqual(try count("4k3/8/8/8/3P4/8/8/4K3") { play(e, &$0, "d4d5") }, [0, 2], "pawn move")
        XCTAssertEqual(
            try count("4k3/8/8/8/8/4N3/4P3/K7", VanguardSwap.id) { try swap(&$0, "e2", "e3") }, [0, 2], "pawn swapped")
        XCTAssertEqual(try count("r3k3/8/8/8/8/8/8/R3K3") { play(e, &$0, "a1a8") }, [0, 1], "capture")
        XCTAssertEqual(try count("8/3P3k/8/8/8/8/8/4K3") { play(e, &$0, "d7d8r") }, [0, 1], "promotion")
        let arrival = try count("4k3/8/8/8/8/8/8/R3K3", Reinforcements.id) {
            $0.updateAugment(Reinforcements.id, owner: .white) { $0.counters[Reinforcements.waitingKey] = 1 }
        } turn: { play(e, &$0, "a1b1") }
        XCTAssertEqual(arrival, [0, 1], "arrival")
        let fall = try count("8/8/3k4/4p3/4P3/3K4/8/8", ShatteredBoard.id) {
            $0.updateAugment(ShatteredBoard.id, owner: .white) {
                $0.counters[ShatteredBoard.ticksKey] = 5
                $0.counters[ShatteredBoard.crackKey] = 2
            }
        } turn: { play(e, &$0, "d3e3") }
        XCTAssertEqual(fall, [0, 1], "collapse")
    }

    // MARK: After a draft

    func testADraftStartsHistoryAndCounterAgain() throws {
        var s = try state("4k3/8/8/8/8/8/8/R3K3 w - - 40 60")
        playAll(&s, "a1a2 e8e7")
        XCTAssertEqual(s.positionHistory?.count, 3)
        draft(&s, white: Sidestep.id)
        XCTAssertEqual(s.phase, .play)
        XCTAssertEqual(s.position.halfmoveClock, 0)
        XCTAssertEqual(s.positionHistory, [e.positionKey(s)])
    }

    func testMaterialIsLookedAtAfterTheLastDraft() throws {
        let fen = "4k3/8/8/8/8/8/8/4KB2 w - - 0 1"
        var s = try state(fen)
        draft(&s, white: Sidestep.id)
        assertDraw(s, .insufficientMaterial)
        s = try state(fen)
        draft(&s, white: Reinforcements.id)
        XCTAssertFalse(s.isOver)
    }

    func testAFirstDraftWithoutOffersCountsThePositionOnce() throws {
        var config = MatchConfig(seed: MatchSeed(1), rules: rules3, augmentPool: [])
        config.draft.stagesAfterFullTurns = [0]
        let s = try e.newMatch(config)
        XCTAssertEqual(s.phase, .play)
        XCTAssertEqual(s.positionHistory?.count, 1)
    }

    // MARK: Material

    func testTheKingTakesTheLastPiece() throws {
        let fen = "8/8/8/3k4/8/8/1r6/KB6 w - - 0 1"
        var s = try state(fen)
        play(e, &s, "a1b2")
        assertDraw(s, .insufficientMaterial)

        // The last draft of the default schedule opens after full turn 14.
        let drafts = DraftConfig()
        XCTAssertEqual(drafts.stagesAfterFullTurns.last, 14)
        s = try e.newMatch(MatchConfig(seed: MatchSeed(1), rules: rules3, draft: drafts, startFEN: fen))
        s.phase = .play
        s.nextStageIndex = drafts.stagesAfterFullTurns.count - 1
        s.turnsTaken = 26
        play(e, &s, "a1b2")
        XCTAssertEqual(s.phase, .play)
        play(e, &s, "d5d4")
        XCTAssertNotNil(s.draft)
    }

    func testTwoKnightsNeedDoubleTime() throws {
        for (cards, over) in [([], true), ([DoubleTime.id], false)] as [([AugmentID], Bool)] {
            var s = try state("4k3/8/8/8/8/8/8/1N2K1N1 w - - 0 1", white: cards)
            play(e, &s, "b1c3")
            XCTAssertEqual(s.outcome?.reason, over ? .insufficientMaterial : nil)
        }
    }

    func testWhoCanMate() throws {
        func check(
            _ expected: Bool, _ white: String, _ cards: [AugmentID] = [], black: String = "4k3", line: UInt = #line,
            _ prepare: (inout MatchState) -> Void = { _ in }
        ) throws {
            var s = try state("\(black)/8/8/8/8/8/8/\(white) w - - 0 1", white: cards)
            prepare(&s)
            XCTAssertEqual(e.canMate(.white, in: s), expected, line: line)
        }
        func void(_ s: inout MatchState) { s.tiles[0] = TileState(.void) }

        // Pieces alone.
        for few in ["4K3", "4KB2", "4K1N1", "1N2K1N1"] { try check(false, few) }
        for enough in ["R3K3", "Q3K3", "2B1KB2", "4KBN1", "1N1NK1N1"] { try check(true, enough) }
        let pawn = try state("4k3/8/8/8/8/8/4P3/4K3 w - - 0 1")
        XCTAssertTrue(e.canMate(.white, in: pawn))
        XCTAssertFalse(e.canMate(.black, in: pawn))
        try check(true, "1N2K1N1", black: "4kb2")
        try check(false, "4KB2", black: "q3k3")

        // Reinforcements is waiting.
        try check(false, "4K3", [Reinforcements.id])
        try check(true, "4K3", [Reinforcements.id]) {
            $0.updateAugment(Reinforcements.id, owner: .white) { $0.counters[Reinforcements.waitingKey] = 1 }
        }
        // Ascended Monarch with a piece or a Void; a Bishop or Knight with a Void.
        try check(false, "4K3", [AscendedMonarch.id])
        try check(true, "4KB2", [AscendedMonarch.id])
        try check(true, "4K1N1", [AscendedMonarch.id])
        try check(true, "4K3", [AscendedMonarch.id], void)
        try check(false, "4K3", [], void)
        try check(true, "4KB2", [], void)
        try check(true, "4K1N1", [], void)
        // Sixfold Check with a piece or Ascended Monarch.
        try check(false, "4K3", [SixfoldCheck.id])
        try check(true, "4KB2", [SixfoldCheck.id])
        try check(true, "4K3", [SixfoldCheck.id, AscendedMonarch.id])
        // Necromancer's Toll: something fallen, and enough captures left to make.
        func toll(_ souls: Int, _ fallen: PieceKind?) -> (inout MatchState) -> Void {
            {
                $0.updateAugment(NecromancersToll.id, owner: .white) { $0.counters[NecromancersToll.soulsKey] = souls }
                $0[player: .black].captured = fallen.map { [Piece($0, .white, id: 90)] } ?? []
            }
        }
        try check(true, "4K3", [NecromancersToll.id], black: "4kb2", toll(3, .rook))
        try check(false, "4K3", [NecromancersToll.id], black: "4kb2", toll(2, .rook))
        try check(false, "4K3", [NecromancersToll.id], black: "4kb2", toll(3, .queen))
        try check(false, "4K3", [NecromancersToll.id], black: "4kb2", toll(3, nil))
        // Two Knights with a card that helps them.
        try check(true, "1N2K1N1", [DoubleTime.id])
        try check(true, "1N2K1N1", [PhantomCavalry.id])
        try check(false, "4K1N1", [DoubleTime.id, PhantomCavalry.id])
    }

    /// Mates on the board with material that counts as insufficient, by search over all placements.
    /// There are none with one Bishop or Knight against a lone King, or with Bishops of one colour.
    func testAMateInOneKeepsTheGameGoing() throws {
        for (fen, move, mate, other) in [
            ("8/8/8/8/8/Bb6/8/k1K5 b - - 0 1", "b3a2", "a3b2", "a3b4"),
            ("8/8/8/8/8/B1n5/2K5/k7 b - - 0 1", "c3a2", "a3b2", "a3c5"),
            ("8/8/8/8/8/1b6/8/k1K1N3 b - - 0 1", "b3a2", "e1c2", "e1f3"),
            ("8/8/8/8/8/2n5/2KN4/k7 b - - 0 1", "c3a2", "d2b3", "d2f3"),
            ("8/8/8/8/8/2N5/k7/2K1N3 b - - 0 1", "a2a1", "e1c2", "c3e4"),
        ] {
            var s = try state(fen)
            play(e, &s, move)
            XCTAssertFalse(e.canMate(.white, in: s) || e.canMate(.black, in: s), fen)
            XCTAssertFalse(s.isOver, fen)
            var missed = s
            play(e, &s, mate)
            XCTAssertEqual(s.outcome, MatchOutcome(winner: .white, reason: .checkmate), fen)
            play(e, &missed, other)
            assertDraw(missed, .insufficientMaterial)
        }
        // The exception is for moves only, not for a clock.
        var s = try state("8/8/8/8/8/Bb6/8/k1K5 b - - 0 1", clock: ClockConfig(initialMs: 1_000, incrementMs: 0))
        play(e, &s, "b3a2")
        var flagged = s
        XCTAssertTrue(e.timeout(.white, state: &flagged))
        assertDraw(flagged, .timeoutInsufficientMaterial)
    }

    // MARK: Time

    func testAFlagFalls() throws {
        let clock = ClockConfig(initialMs: 1_000, incrementMs: 0)
        let draw = MatchOutcome(winner: nil, reason: .timeoutInsufficientMaterial)
        let loss = MatchOutcome(winner: .black, reason: .timeout)
        for (fen, draftToCome, expected) in [
            ("4k3/8/8/8/8/8/8/Q3K3 w - - 0 1", false, draw),
            ("4k3/4p3/8/8/8/8/8/Q3K3 w - - 0 1", false, loss),
            ("4k3/8/8/8/8/8/8/Q3K3 w - - 0 1", true, loss),
        ] {
            var s = try state(fen, clock: clock)
            if draftToCome { s.config.draft.stagesAfterFullTurns = [14] }
            var reported = s
            XCTAssertTrue(e.timeout(.white, state: &reported))
            XCTAssertEqual(reported.outcome, expected, fen)
            var played = s
            let move = try XCTUnwrap(e.resolveMove(s, from: sq("a1"), to: sq("a2")))
            try e.apply(move, by: .white, elapsedMs: 1_000, to: &played)
            XCTAssertEqual(played.outcome, expected, fen)
            XCTAssertEqual(played.position, s.position, "the move is not played")
            XCTAssertEqual(played[player: .white].clockMs, 0)
        }
        // The old rules know no draw on time.
        var old = try makeState(kings, clock: clock)
        XCTAssertTrue(e.timeout(.white, state: &old))
        XCTAssertEqual(old.outcome, loss)
    }
}
