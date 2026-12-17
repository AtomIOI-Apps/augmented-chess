import ChessCore
import XCTest

/// Perft with enforceCheckLegality = true through the full engine pipeline.
final class PerftTests: XCTestCase {
    let engine = ChessEngine()

    func perft(_ fen: String, _ depth: Int) throws -> Int {
        try engine.perft(engine.newMatch(.classic(fen: fen)), depth: depth)
    }

    func testStartPosition() throws {
        XCTAssertEqual(try perft(Position.startFEN, 1), 20)
        XCTAssertEqual(try perft(Position.startFEN, 2), 400)
        XCTAssertEqual(try perft(Position.startFEN, 3), 8902)
        XCTAssertEqual(try perft(Position.startFEN, 4), 197_281)
    }

    func testKiwipete() throws {
        XCTAssertEqual(try perft(Position.kiwipeteFEN, 1), 48)
        XCTAssertEqual(try perft(Position.kiwipeteFEN, 2), 2039)
        XCTAssertEqual(try perft(Position.kiwipeteFEN, 3), 97_862)
    }

    // Extra published positions (chessprogramming.org "Perft Results" 3, 4, 5): en passant
    // discovered checks, promotions, castling-rights edge cases.
    func testPosition3() throws {
        let fen = "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1"
        XCTAssertEqual(try perft(fen, 1), 14)
        XCTAssertEqual(try perft(fen, 2), 191)
        XCTAssertEqual(try perft(fen, 3), 2812)
        XCTAssertEqual(try perft(fen, 4), 43_238)
    }

    func testPosition4() throws {
        let fen = "r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1"
        XCTAssertEqual(try perft(fen, 1), 6)
        XCTAssertEqual(try perft(fen, 2), 264)
        XCTAssertEqual(try perft(fen, 3), 9467)
    }

    func testPosition5() throws {
        let fen = "rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8"
        XCTAssertEqual(try perft(fen, 1), 44)
        XCTAssertEqual(try perft(fen, 2), 1486)
        XCTAssertEqual(try perft(fen, 3), 62_379)
    }
}
