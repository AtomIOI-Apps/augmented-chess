import XCTest

@testable import ChessCore

private let e = ChessEngine()
private let rules3 = RuleConfig.forRules(3)!

/// Classic chess under rules 3: perft, mate, stalemate, pins and castling.
final class StandardRulesTests: XCTestCase {
    private func assertPerft(_ fen: String, _ counts: [Int], file: StaticString = #filePath, line: UInt = #line) throws {
        let s = try makeState(fen, rules: rules3)
        for (i, count) in counts.enumerated() {
            XCTAssertEqual(e.perft(s, depth: i + 1), count, "depth \(i + 1)", file: file, line: line)
        }
    }

    // Published numbers: chessprogramming.org "Perft Results".
    func testPerftStartPosition() throws { try assertPerft(Position.startFEN, [20, 400, 8902, 197_281]) }
    func testPerftKiwipete() throws { try assertPerft(Position.kiwipeteFEN, [48, 2039, 97_862]) }
    func testPerftPosition3() throws {
        try assertPerft("8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1", [14, 191, 2812, 43_238])
    }
    func testPerftPosition4() throws {
        try assertPerft("r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1", [6, 264, 9467])
    }
    func testPerftPosition5() throws {
        try assertPerft("rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8", [44, 1486, 62_379])
    }

    func testCheckmates() throws {
        for (fen, move, winner) in [
            ("rnbqkbnr/pppp1ppp/8/4p3/6P1/5P2/PPPPP2P/RNBQKBNR b KQkq - 0 2", "d8h4", PlayerColor.black),
            ("6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1", "a1a8", .white),
            ("6rk/6pp/8/6N1/8/8/8/6K1 w - - 0 1", "g5f7", .white),
        ] {
            var s = try makeState(fen, rules: rules3)
            play(e, &s, move)
            XCTAssertEqual(s.outcome?.winner, winner, fen)
            XCTAssertEqual(s.outcome?.reason, .checkmate, fen)
            assertHealthy(e, s)
        }
    }

    func testStalemateIsADraw() throws {
        for (fen, move) in [
            ("7k/8/6K1/8/8/8/8/5Q2 w - - 0 1", "f1f7"), ("k7/P7/2K5/8/8/8/8/8 w - - 0 1", "c6b6"),
        ] {
            var s = try makeState(fen, rules: rules3)
            play(e, &s, move)
            XCTAssertTrue(s.isOver, fen)
            XCTAssertNil(s.outcome?.winner, fen)
            XCTAssertEqual(s.outcome?.reason, .stalemate, fen)
        }
    }

    func testAPinnedKnightMayNotMove() throws {
        let s = try makeState("4r1k1/8/8/8/8/8/4N3/4K3 w - - 0 1", rules: rules3)
        XCTAssertEqual(moves(e, s, from: "e2"), [])
        XCTAssertFalse(moves(e, s, from: "e1").isEmpty)
    }

    func testEnPassantMayNotOpenTheRank() throws {
        let s = try makeState("8/8/8/K2pP2r/8/8/8/7k w - d6 0 1", rules: rules3)
        XCTAssertEqual(moves(e, s, from: "e5").map(\.uci), ["e5e6"])
    }

    func testCastlingAndAttackedSquares() throws {
        for (fen, expected) in [
            ("4r1k1/8/8/8/8/8/8/R3K2R w KQ - 0 1", []),
            ("5rk1/8/8/8/8/8/8/R3K2R w KQ - 0 1", ["e1c1"]),
            ("1r4k1/8/8/8/8/8/8/R3K2R w KQ - 0 1", ["e1c1", "e1g1"]),
        ] as [(String, [String])] {
            let s = try makeState(fen, rules: rules3)
            let castles = moves(e, s, from: "e1").filter { $0.flag == .castleKingside || $0.flag == .castleQueenside }
            XCTAssertEqual(castles.map(\.uci).sorted(), expected, fen)
        }
    }

    // MARK: The rules themselves

    func testRulesByNumber() throws {
        XCTAssertNil(RuleConfig.forRules(0))
        XCTAssertNil(RuleConfig.forRules(4))
        XCTAssertEqual(RuleConfig.forRules(1), RuleConfig())
        XCTAssertEqual(RuleConfig.forRules(2), RuleConfig())
        XCTAssertEqual(RuleConfig.current, RuleConfig.forRules(rulesVersion))
        XCTAssertFalse(RuleConfig().isStandard)
        XCTAssertFalse(RuleConfig.classic.isStandard)
        XCTAssertTrue(rules3.isStandard)
    }

    func testOldRulesAreWrittenAsBefore() throws {
        let old = MatchConfig(seed: MatchSeed(5))
        let data = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("standardEndings"))
        let back = try JSONDecoder().decode(MatchConfig.self, from: data)
        XCTAssertNil(back.rules.standardEndings)
        XCTAssertEqual(back, old)

        let new = MatchConfig(seed: MatchSeed(5), rules: rules3)
        XCTAssertEqual(try JSONDecoder().decode(MatchConfig.self, from: JSONEncoder().encode(new)), new)
    }
}
