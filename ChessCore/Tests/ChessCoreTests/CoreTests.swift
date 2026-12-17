@testable import ChessCore
import XCTest

final class RNGTests: XCTestCase {
    func testSplitMixKnownVector() {
        var sm = SplitMix64(state: 0)
        XCTAssertEqual(sm.next(), 0xE220_A839_7B1D_CDAF)
        XCTAssertEqual(sm.next(), 0x6E78_9E6A_A1B9_65F4)
    }

    func testXoshiroKnownVector() {
        // Reference xoshiro256** with state {1,2,3,4}: first outputs 11520, 0, 1509978240.
        var r = DeterministicRNG(rawState: 1, 2, 3, 4)
        XCTAssertEqual(r.next(), 11520)
        XCTAssertEqual(r.next(), 0)
        XCTAssertEqual(r.next(), 1_509_978_240)
    }

    func testStreamsAreDeterministicAndIndependent() {
        let seed = MatchSeed(123)
        var a = DeterministicRNG(seed: seed, purpose: .draftOffers, 1, 0)
        var b = DeterministicRNG(seed: seed, purpose: .draftOffers, 1, 0)
        var c = DeterministicRNG(seed: seed, purpose: .draftOffers, 1, 1)
        let xa = (0..<8).map { _ in a.next() }
        XCTAssertEqual(xa, (0..<8).map { _ in b.next() })
        XCTAssertNotEqual(xa, (0..<8).map { _ in c.next() })
    }

    func testShuffleAndBounds() {
        var r = DeterministicRNG(seed: 9)
        var arr = Array(0..<20)
        r.shuffle(&arr)
        XCTAssertEqual(arr.sorted(), Array(0..<20))
        var r2 = DeterministicRNG(seed: 9)
        var arr2 = Array(0..<20)
        r2.shuffle(&arr2)
        XCTAssertEqual(arr, arr2)
        for n in 1...17 { for _ in 0..<50 { XCTAssert((0..<n).contains(r.nextInt(below: n))) } }
        XCTAssertNil(r.pickWeighted([0, 0]))
        XCTAssertEqual(r.pickWeighted([0, 5, 0]), 1)
    }

    func testStableHashIsFNV1a() {
        XCTAssertEqual(stableHash(""), 0xcbf2_9ce4_8422_2325)
        XCTAssertEqual(stableHash("a"), 0xaf63_dc4c_8601_ec8c)
    }
}

final class PositionTests: XCTestCase {
    func testFENRoundTrip() throws {
        for fen in [
            Position.startFEN, Position.kiwipeteFEN, "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1",
            "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq e6 0 2",
        ] {
            XCTAssertEqual(try Position(fen: fen).fen, fen)
        }
    }

    func testBadFEN() {
        XCTAssertThrowsError(try Position(fen: "x"))
        XCTAssertThrowsError(try Position(fen: "8/8/8/8/8/8/8/9 w - - 0 1"))
        XCTAssertThrowsError(try Position(fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR x KQkq - 0 1"))
    }

    func testCastlingRightsSanitized() throws {
        let p = try Position(fen: "4k3/8/8/8/8/8/8/R3K3 w KQkq - 0 1")
        XCTAssertEqual(p.castling, [.whiteQueenside])
    }

    func testSquaresAndPieceIDs() throws {
        XCTAssertEqual(Square.named("a1").index, 0)
        XCTAssertEqual(Square.named("h8").index, 63)
        XCTAssertEqual(Square.named("e4").name, "e4")
        XCTAssertNil(Square("i1"))
        let p = Position.standard
        let ids = p.board.compactMap { $0?.id }
        XCTAssertEqual(Set(ids).count, 32)
        XCTAssertEqual(p.nextPieceID, 33)
    }
}
