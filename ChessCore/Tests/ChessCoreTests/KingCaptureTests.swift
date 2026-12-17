@testable import ChessCore
import ChessCoreTestSupport
import XCTest

final class KingCaptureTests: XCTestCase {
    let e = ChessEngine()

    func testKingMayStepIntoAttackUnderKingCapture() throws {
        let fen = "4k3/8/8/8/8/8/3r4/4K3 w - - 0 1"
        let kc = try makeState(fen)
        XCTAssertEqual(Set(moves(e, kc, from: "e1").map(\.to.name)), ["d1", "d2", "e2", "f1", "f2"])
        let classic = try makeState(fen, rules: .classic)
        XCTAssertEqual(Set(moves(e, classic, from: "e1").map(\.to.name)), ["d2", "f1"])
    }

    func testPinnedPieceMayMoveUnderKingCapture() throws {
        let fen = "4k3/4r3/8/8/8/8/4B3/4K3 w - - 0 1"
        XCTAssertFalse(moves(e, try makeState(fen), from: "e2").isEmpty)
        XCTAssertTrue(moves(e, try makeState(fen, rules: .classic), from: "e2").isEmpty)
    }

    func testCapturingTheKingWinsImmediately() throws {
        var s = try makeState("k7/8/8/8/8/8/8/R3K3 w - - 0 1")
        play(e, &s, "a1a8")
        XCTAssertEqual(s.outcome, MatchOutcome(winner: .white, reason: .kingCaptured))
        XCTAssertTrue(e.legalActions(s, for: .black).isEmpty)
        XCTAssertThrowsError(try e.apply(.move(Move(from: sq("e1"), to: sq("e2"))), by: .white, to: &s))
        assertHealthy(e, s)
    }

    func testCastlingThroughAttackedSquares() throws {
        let fen = "4k3/8/8/8/8/8/5r2/4K2R w K - 0 1" // f2 rook attacks f1
        var kc = try makeState(fen)
        XCTAssertTrue(moves(e, kc, from: "e1").contains { $0.flag == .castleKingside })
        play(e, &kc, "e1g1")
        XCTAssertEqual(kc.position[sq("g1")]?.kind, .king)
        XCTAssertEqual(kc.position[sq("f1")]?.kind, .rook)
        XCTAssertEqual(kc.position.castling, [])

        XCTAssertFalse(moves(e, try makeState(fen, rules: .classic), from: "e1").contains { $0.flag == .castleKingside })
        var strict = RuleConfig()
        strict.castlingIgnoresAttackedSquares = false
        XCTAssertFalse(moves(e, try makeState(fen, rules: strict), from: "e1").contains { $0.flag == .castleKingside })
    }

    func testCastlingNeedsEmptyPathAndRights() throws {
        let blocked = try makeState("4k3/8/8/8/8/8/8/R3KB1R w KQ - 0 1")
        let castles = moves(e, blocked, from: "e1").filter { $0.flag != .normal }
        XCTAssertEqual(castles.map(\.flag), [.castleQueenside])
        var s = try makeState("4k3/8/8/8/8/8/8/R3K2R w KQ - 0 1")
        play(e, &s, "h1h2")
        XCTAssertEqual(s.position.castling, [.whiteQueenside])
    }

    func testEnPassantAndPromotion() throws {
        var s = try makeState("4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1")
        XCTAssertTrue(moves(e, s, from: "e5").contains { $0.flag == .enPassant && $0.to == sq("d6") })
        play(e, &s, "e5d6")
        XCTAssertNil(s.position[sq("d5")])
        XCTAssertEqual(s[player: .white].captured.map(\.kind), [.pawn])

        var p = try makeState("8/P6k/8/8/8/8/8/K7 w - - 0 1")
        let id = p.position[sq("a7")]!.id
        XCTAssertEqual(Set(moves(e, p, from: "a7").compactMap(\.promotion)), [.queen, .rook, .bishop, .knight])
        play(e, &p, "a7a8n")
        XCTAssertEqual(p.position[sq("a8")], Piece(.knight, .white, id: id))
    }

    func testStuckPlayerLoses() throws {
        var s = try makeState("k7/8/8/8/8/8/8/K7 w - - 0 1")
        for name in ["a2", "b1", "b2"] { s.tiles[sq(name).index] = TileState(.void) }
        XCTAssertFalse(e.hasLegalAction(s, for: .white))
        var lose = s
        e.checkStuck(&lose)
        XCTAssertEqual(lose.outcome, MatchOutcome(winner: .black, reason: .noLegalAction))
        s.config.rules.stuckPlayerLoses = false
        e.checkStuck(&s)
        XCTAssertEqual(s.outcome, MatchOutcome(winner: nil, reason: .noLegalAction))
    }

    func testClassicCheckmateAndStalemate() throws {
        var s = try e.newMatch(.classic())
        for m in ["f2f3", "e7e5", "g2g4", "d8h4"] { play(e, &s, m) }
        XCTAssertEqual(s.outcome, MatchOutcome(winner: .black, reason: .checkmate))

        let stale = try e.newMatch(.classic(fen: "k7/8/1Q6/8/8/8/8/7K b - - 0 1"))
        XCTAssertEqual(stale.outcome, MatchOutcome(winner: nil, reason: .stalemate))
        var cfg = MatchConfig.classic(fen: "k7/8/1Q6/8/8/8/8/7K b - - 0 1")
        cfg.rules.stuckPlayerLoses = true
        XCTAssertEqual(try e.newMatch(cfg).outcome, MatchOutcome(winner: .white, reason: .stalemate))
    }

    func testAntiFrustrationBanAfterDraft() throws {
        var draft = DraftConfig()
        draft.stagesAfterFullTurns = [0]
        var s = try draftEngine.newMatch(
            MatchConfig(seed: MatchSeed(5), clock: nil, draft: draft, startFEN: "k7/8/8/8/8/8/8/R3K3 w - - 0 1"))
        XCTAssertNotNil(s.draft)
        try draftEngine.apply(.draftPick(slot: 0), by: .white, to: &s)
        try draftEngine.apply(.draftPick(slot: 0), by: .black, to: &s)
        XCTAssertEqual(s.kingCaptureBanTurns, 2)
        XCTAssertTrue(draftEngine.projection(s, viewer: .white).kingCaptureBlocked)
        XCTAssertFalse(moves(draftEngine, s, from: "a1").contains { $0.to == sq("a8") }, "King capture banned on first turn after draft")
        play(draftEngine, &s, "e1d1")
        play(draftEngine, &s, "a8a7")
        XCTAssertEqual(s.kingCaptureBanTurns, 0)
        play(draftEngine, &s, "a1a7")
        XCTAssertEqual(s.outcome, MatchOutcome(winner: .white, reason: .kingCaptured))
    }

    func testOnlyKingCaptureMovesBannedSoPlayerIsNotStuck() throws {
        var s = try makeState("k7/8/8/8/8/8/8/R3K3 w - - 0 1")
        s.kingCaptureBanTurns = 1
        XCTAssertFalse(e.legalActions(s, for: .white).contains { $0.steps.first?.to == sq("a8") })
        XCTAssertTrue(e.hasLegalAction(s, for: .white))
    }

    func testCaptureShieldBounce() throws {
        let fen = "4k3/8/n7/8/8/8/8/R3K3 w - - 0 1"
        var s = try makeState(fen)
        let knightID = s.position[sq("a6")]!.id
        s.updateStatus(knightID) { $0.shield = 1 }
        play(e, &s, "a1a6")
        XCTAssertEqual(s.position[sq("a6")]?.id, knightID, "shielded knight survives")
        XCTAssertEqual(s.position[sq("a5")]?.kind, .rook, "slider stops on the square before the target (ruling 5)")
        XCTAssertNil(s.statuses[knightID], "shield consumed")
        XCTAssertEqual(s.sideToMove, .black, "attacker's turn ends normally")
        XCTAssertTrue(s.lastEvents[0].shieldAbsorbed)
        assertHealthy(e, s)

        var origin = RuleConfig()
        origin.shieldBounce = .alwaysOrigin
        var o = try makeState(fen, rules: origin)
        o.updateStatus(o.position[sq("a6")]!.id) { $0.shield = 1 }
        play(e, &o, "a1a6")
        XCTAssertEqual(o.position[sq("a1")]?.kind, .rook)

        var j = try makeState("4k3/8/8/3p4/8/4N3/8/4K3 w - - 0 1")
        j.updateStatus(j.position[sq("d5")]!.id) { $0.shield = 1 }
        play(e, &j, "e3d5")
        XCTAssertEqual(j.position[sq("e3")]?.kind, .knight, "jumpers return to origin")
        XCTAssertEqual(j.position[sq("d5")]?.kind, .pawn)
    }

    func testShieldOnKing() throws {
        var s = try makeState("k7/8/8/8/8/8/8/R3K3 w - - 0 1")
        s.updateStatus(s.position[sq("a8")]!.id) { $0.shield = 1 }
        var protected = s
        play(e, &protected, "a1a8")
        XCTAssertFalse(protected.isOver)
        XCTAssertEqual(protected.position[sq("a7")]?.kind, .rook)
        s.config.rules.shieldsProtectKing = false
        play(e, &s, "a1a8")
        XCTAssertEqual(s.outcome?.reason, .kingCaptured)
    }

    func testTilesBlockMovementAndExpire() throws {
        var s = try makeState("4k3/8/8/8/8/8/8/R3K1N1 w - - 0 1")
        s.tiles[sq("a4").index] = TileState(.void)
        s.tiles[sq("f3").index] = TileState(.ghost, expiresAtTurn: 1)
        let rook = Set(moves(e, s, from: "a1").map(\.to.name))
        XCTAssertTrue(rook.isSuperset(of: ["a2", "a3"]))
        XCTAssertFalse(rook.contains("a4") || rook.contains("a5"))
        XCTAssertEqual(Set(moves(e, s, from: "g1").map(\.to.name)), ["e2", "h3"], "no landing on ghost f3")
        XCTAssertFalse(e.isSquareAttacked(sq("a6"), by: .white, in: s), "rays stop at void for attacks too")
        play(e, &s, "e1d1")
        XCTAssertEqual(s.tiles[sq("f3").index], .normal, "ghost expired")
        XCTAssertEqual(s.tiles[sq("a4").index].kind, .void)
        assertHealthy(e, s)
    }

    func testClocks() throws {
        var s = try makeState(clock: .rapid5plus3)
        try e.apply(e.resolveMove(s, from: sq("e2"), to: sq("e4"))!, by: .white, elapsedMs: 10_000, to: &s)
        XCTAssertEqual(s[player: .white].clockMs, 293_000)
        XCTAssertEqual(s[player: .black].clockMs, 300_000)
        var flag = s
        try e.apply(e.resolveMove(flag, from: sq("e7"), to: sq("e5"))!, by: .black, elapsedMs: 300_000, to: &flag)
        XCTAssertEqual(flag.outcome, MatchOutcome(winner: .white, reason: .timeout))
        XCTAssertEqual(flag[player: .black].clockMs, 0)
        XCTAssertTrue(e.timeout(.black, state: &s))
        XCTAssertEqual(s.outcome, MatchOutcome(winner: .white, reason: .timeout))
        var untimed = try makeState()
        XCTAssertFalse(e.timeout(.white, state: &untimed))
    }

    func testMaxPliesDraw() throws {
        var r = RuleConfig()
        r.maxPlies = 2
        var s = try makeState(rules: r)
        play(e, &s, "g1f3")
        XCTAssertFalse(s.isOver)
        play(e, &s, "g8f6")
        XCTAssertEqual(s.outcome, MatchOutcome(winner: nil, reason: .maxPlies))
    }

    func testWrongTurnAndIllegalAreRejected() throws {
        var s = try makeState()
        XCTAssertThrowsError(try e.apply(.move(Move(from: sq("e7"), to: sq("e5"), flag: .doublePush, motion: .slide)), by: .black, to: &s))
        XCTAssertThrowsError(try e.apply(.move(Move(from: sq("e2"), to: sq("e5"))), by: .white, to: &s))
        XCTAssertThrowsError(try e.apply(.draftPick(slot: 0), by: .white, to: &s))
        XCTAssertEqual(s.log, [])
    }
}
