import ChessCore
import XCTest

@testable import AppCore

/// The search behind the bots: it sees mates, exchanges and what the cards do.
final class BotSearchTests: XCTestCase {
    private let engine = ChessEngine()
    /// Small enough for debug builds.
    private let short = BotSearch.Limit(depth: 5, nodes: 20_000, seconds: 60)

    private func start(_ fen: String, white: [AugmentID] = [], black: [AugmentID] = []) throws -> MatchState {
        var state = try engine.newMatch(makeConfig(makeSetup(), fen: fen, rules: 3))
        state[player: .white].augments = white.map { OwnedAugment(id: $0, stage: 0) }
        state[player: .black].augments = black.map { OwnedAugment(id: $0, stage: 0) }
        return state
    }

    private func best(_ state: MatchState, _ limit: BotSearch.Limit? = nil) throws -> (move: String, score: Int) {
        let choice = try XCTUnwrap(BotSearch(engine: engine).best(in: state, limit: limit ?? short))
        XCTAssertTrue(engine.legalActions(state, for: state.sideToMove).contains(choice.action))
        guard case .move(let move) = choice.action else { return ("\(choice.action)", choice.score) }
        return (move.uci, choice.score)
    }

    /// The well-known counts of move sequences, castling, en passant and promotion included.
    func testTheBoardCountsMovesLikeEveryChessProgram() throws {
        func count(_ board: BotBoard, _ depth: Int) -> Int {
            let list = UnsafeMutablePointer<BotMove>.allocate(capacity: 256)
            defer { list.deallocate() }
            return (0..<board.moves(into: list)).reduce(0) { sum, i in
                guard let next = board.after(list[i]) else { return sum }
                return sum + (depth == 1 ? 1 : count(next, depth - 1))
            }
        }
        for (fen, depth, expected) in [
            (Position.startFEN, 3, 8902), (Position.kiwipeteFEN, 2, 2039),
            ("8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1", 3, 2812),
            ("r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1", 3, 9467),
        ] {
            XCTAssertEqual(count(BotBoard(try start(fen), engine: engine), depth), expected, fen)
        }
    }

    func testFindsAMateInThreeTurns() throws {
        // Qg6, and mate on g7 or h7 whatever Black takes.
        let (move, score) = try best(try start("2rr3k/pp3pp1/1nnqbN1p/3pN3/2pP4/2P3Q1/PPB4P/R4RK1 w - - 0 1"),
                                     .init(depth: 8, nodes: 60_000, seconds: 60))
        XCTAssertEqual(move, "g3g6")
        XCTAssertGreaterThan(score, BotSearch.surelyWon)
    }

    /// The old Warden took a guarded piece for free and left its own to be taken two turns later.
    func testDoesNotTakeAGuardedPawnWithTheQueen() throws {
        let state = try start("4k3/2p5/3p4/8/8/8/3Q4/3RK3 w - - 0 1")
        XCTAssertNotEqual(try best(state).move, "d2d6")
        let taking = Action.move(Move(from: .named("d2"), to: .named("d6"), motion: .slide))
        let search = BotSearch(engine: engine)
        let bestScore = try XCTUnwrap(search.best(in: state, limit: short)).score
        XCTAssertLessThan(try XCTUnwrap(search.score(of: taking, in: state, limit: short)), bestScore - 200)
    }

    /// With Knightly Majesty the Queen on d5 also guards c3, a Knight's jump away.
    func testSeesWhatACardGuards() throws {
        let fen = "6k1/5ppp/8/3q4/8/2n4P/5PP1/2R3K1 w - - 0 1"
        XCTAssertEqual(try best(try start(fen)).move, "c1c3")
        XCTAssertGreaterThan(try best(try start(fen)).score, try best(try start(fen, black: [KnightlyMajesty.id])).score + 150)
    }

    /// The sixth check wins, although it gives the Queen away.
    func testGivesTheSixthCheck() throws {
        var state = try start("3rk3/8/8/8/8/8/3PPP2/3QKB2 w - - 0 1", white: [SixfoldCheck.id])
        state.updateAugment(SixfoldCheck.id, owner: .white) { $0.counters[SixfoldCheck.counterKey] = 5 }
        let choice = try XCTUnwrap(BotSearch(engine: engine).best(in: state, limit: short))
        XCTAssertEqual(choice.score, BotSearch.mate - 1)
        XCTAssertEqual(try engine.applying(choice.action, by: .white, to: state).outcome?.winner, .white)
    }

    func testUsesADoubleTurn() throws {
        // Two moves in one turn win the Queen: the Rook opens the way or goes round the Pawn.
        var state = try start("3q2k1/5ppp/8/8/3p4/8/5PPP/R5K1 w - - 0 1", white: [DoubleTime.id])
        let once = try best(state).score
        state.updateAugment(DoubleTime.id, owner: .white) { $0.counters[DoubleTime.turnsKey] = 4 }
        let choice = try XCTUnwrap(BotSearch(engine: engine).best(in: state, limit: short))
        guard case .multiMove = choice.action else { return XCTFail("\(choice)") }
        XCTAssertGreaterThan(choice.score, once + 500)
    }

    func testTheSameLimitGivesTheSameAnswer() throws {
        let state = try start("r1bqkb1r/pppp1ppp/2n2n2/4p3/2B1P3/3P1N2/PPP2PPP/RNBQK2R w KQkq - 0 1")
        let search = BotSearch(engine: engine)
        let limit = BotSearch.Limit(nodes: 8_000, seconds: 60)
        let first = try XCTUnwrap(search.answer(in: state, limit: limit, margin: 40))
        let second = try XCTUnwrap(search.answer(in: state, limit: limit, margin: 40))
        XCTAssertEqual(first.choices, second.choices)
        XCTAssertEqual(first.choices.map(\.score), first.choices.map(\.score).sorted(by: >))
        XCTAssertEqual(first.choices.count, engine.legalActions(state, for: .white).count)
    }

    func testAnswersOnlyForStandardEndings() throws {
        let old = try engine.newMatch(makeConfig(makeSetup(), rules: 2))
        XCTAssertNil(BotSearch(engine: engine).best(in: old))
        var over = try start(Position.startFEN)
        over.finish(winner: .white, reason: .checkmate)
        XCTAssertNil(BotSearch(engine: engine).best(in: over))
    }
}
