import ChessCore
import ChessCoreTestSupport
import XCTest

final class MovementAugmentTests: XCTestCase {
    private var engine: ChessEngine {
        ChessEngine(catalog: .standard)
    }

    // MARK: - Flank Guard

    func testFlankGuardHopOverSingleFriendlyPiece() throws {
        let e = engine
        let fen = "4k3/8/8/8/8/8/8/RN2K3 w - - 0 1"

        let without = try makeState(fen, engine: e)
        let plainTargets = Set(moves(e, without, from: "a1").map(\.to))
        XCTAssertFalse(plainTargets.contains(sq("c1")))
        XCTAssertFalse(plainTargets.contains(sq("d1")))

        var s = try makeState(fen, engine: e, white: [FlankGuard.id])
        let augMoves = moves(e, s, from: "a1")
        let d1Move = augMoves.first { $0.to == sq("d1") }
        XCTAssertNotNil(d1Move)
        XCTAssertEqual(d1Move?.motion, .jump)
        XCTAssertEqual(d1Move?.origin, .augment(FlankGuard.id))
        XCTAssertTrue(augMoves.contains { $0.to == sq("c1") })
        XCTAssertFalse(augMoves.contains { $0.to == sq("e1") })

        play(e, &s, "a1d1")
        XCTAssertEqual(s.position[sq("d1")]?.kind, .rook)
        XCTAssertEqual(s.position[sq("b1")]?.kind, .knight)
        assertHealthy(e, s)
    }

    func testFlankGuardBlocksTwoFriendlyAndNoHopOverEnemy() throws {
        let e = engine

        // Two friendly pieces along rank 1: no hop over second friendly piece.
        let sTwoFriendly = try makeState("4k3/8/8/8/8/8/8/RNB1K3 w - - 0 1", engine: e, white: [FlankGuard.id])
        let twoFriendlyTargets = Set(moves(e, sTwoFriendly, from: "a1").map(\.to))
        XCTAssertFalse(twoFriendlyTargets.contains(sq("d1")))

        // Enemy piece before any friendly piece: classic capture allowed, no hop beyond it.
        let sEnemy = try makeState("4k3/8/8/8/8/8/8/Rn2K3 w - - 0 1", engine: e, white: [FlankGuard.id])
        let enemyTargets = Set(moves(e, sEnemy, from: "a1").map(\.to))
        XCTAssertTrue(enemyTargets.contains(sq("b1")))
        XCTAssertFalse(enemyTargets.contains(sq("c1")))
        XCTAssertFalse(enemyTargets.contains(sq("d1")))
    }

    func testFlankGuardCaptureAndVoidTileAfterHop() throws {
        let e = engine

        // Capture after hop stops on the enemy piece.
        var sCap = try makeState("4k3/8/8/8/8/8/8/RN2r1K1 w - - 0 1", engine: e, white: [FlankGuard.id])
        let capTargets = Set(moves(e, sCap, from: "a1").map(\.to))
        XCTAssertTrue(capTargets.contains(sq("c1")))
        XCTAssertTrue(capTargets.contains(sq("d1")))
        XCTAssertTrue(capTargets.contains(sq("e1")))
        XCTAssertFalse(capTargets.contains(sq("f1")))

        play(e, &sCap, "a1e1")
        XCTAssertEqual(sCap.position[sq("e1")]?.kind, .rook)
        XCTAssertEqual(sCap.position[sq("e1")]?.color, .white)
        assertHealthy(e, sCap)

        // Void tile after the hop blocks movement onto and past the void square.
        var sVoid = try makeState("4k3/8/8/8/8/8/8/RN4K1 w - - 0 1", engine: e, white: [FlankGuard.id])
        sVoid.tiles[sq("d1").index] = TileState(.void)
        let voidTargets = Set(moves(e, sVoid, from: "a1").map(\.to))
        XCTAssertTrue(voidTargets.contains(sq("c1")))
        XCTAssertFalse(voidTargets.contains(sq("d1")))
        XCTAssertFalse(voidTargets.contains(sq("e1")))
    }

    func testFlankGuardBlackMirrors() throws {
        let e = engine
        var s = try makeState("rn2k3/8/8/8/8/8/8/4K3 b - - 0 1", engine: e, black: [FlankGuard.id])
        let targets = Set(moves(e, s, from: "a8").map(\.to))
        XCTAssertTrue(targets.contains(sq("c8")))
        XCTAssertTrue(targets.contains(sq("d8")))

        play(e, &s, "a8d8")
        XCTAssertEqual(s.position[sq("d8")]?.kind, .rook)
        XCTAssertEqual(s.position[sq("d8")]?.color, .black)
        assertHealthy(e, s)
    }

    // MARK: - Ricochet Bishops

    func testRicochetBishopsBasicBounceAndBlocker() throws {
        let e = engine
        let fen = "4k3/8/8/8/8/8/8/2B1K3 w - - 0 1"

        let plain = try makeState(fen, engine: e)
        let plainTargets = Set(moves(e, plain, from: "c1").map(\.to))
        XCTAssertTrue(plainTargets.contains(sq("a3")))
        XCTAssertFalse(plainTargets.contains(sq("b4")))
        XCTAssertFalse(plainTargets.contains(sq("c5")))

        var s = try makeState(fen, engine: e, white: [RicochetBishops.id])
        let augMoves = moves(e, s, from: "c1")
        XCTAssertEqual(augMoves.first { $0.to == sq("a3") }?.origin, .classic)
        let b4 = augMoves.first { $0.to == sq("b4") }
        let c5 = augMoves.first { $0.to == sq("c5") }
        XCTAssertEqual(b4?.motion, .jump)
        XCTAssertEqual(b4?.origin, .augment(RicochetBishops.id))
        XCTAssertEqual(c5?.motion, .jump)
        XCTAssertEqual(c5?.origin, .augment(RicochetBishops.id))
        // Right-edge h6 bounce reaches g7 and f8.
        XCTAssertTrue(augMoves.contains { $0.to == sq("g7") && $0.origin == .augment(RicochetBishops.id) })

        play(e, &s, "c1c5")
        XCTAssertEqual(s.position[sq("c5")]?.kind, .bishop)
        assertHealthy(e, s)

        // Blocker before the edge prevents the bounce.
        let sBlocked = try makeState("4k3/8/8/8/8/8/1P6/2B1K3 w - - 0 1", engine: e, white: [RicochetBishops.id])
        let blockedTargets = Set(moves(e, sBlocked, from: "c1").map(\.to))
        XCTAssertFalse(blockedTargets.contains(sq("b4")))
        XCTAssertFalse(blockedTargets.contains(sq("c5")))

        // Piece sitting on the edge square a3 also stops before any bounce.
        let sEdgeBlocked = try makeState("4k3/8/8/8/8/p7/8/2B1K3 w - - 0 1", engine: e, white: [RicochetBishops.id])
        let edgeTargets = Set(moves(e, sEdgeBlocked, from: "c1").map(\.to))
        XCTAssertTrue(edgeTargets.contains(sq("a3")))
        XCTAssertFalse(edgeTargets.contains(sq("b4")))
    }

    func testRicochetBishopsCornerAndRankEdgeNeverBounce() throws {
        let e = engine

        // Corner a1/h8 diagonal: hitting h8 must not bounce.
        let sCorner = try makeState("4k3/8/8/8/8/8/8/B3K3 w - - 0 1", engine: e, white: [RicochetBishops.id])
        let cornerMoves = moves(e, sCorner, from: "a1")
        XCTAssertTrue(cornerMoves.allSatisfy { $0.origin == .classic })
        XCTAssertEqual(Set(cornerMoves.map(\.to)), Set(["b2", "c3", "d4", "e5", "f6", "g7", "h8"].map(sq)))

        // Walking SW into a1 corner or NE into h8 corner from b2 must not bounce; SE into c1 rank edge must not bounce to d2.
        let sSWCorner = try makeState("4k3/8/8/8/8/8/1B6/4K3 w - - 0 1", engine: e, white: [RicochetBishops.id])
        let b2Moves = moves(e, sSWCorner, from: "b2")
        let swTargets = Set(b2Moves.map(\.to))
        XCTAssertTrue(swTargets.contains(sq("a1")))
        XCTAssertFalse(swTargets.contains(sq("d2")))
        // Only the NW bounce off a3 produces augmented targets (b4..f8).
        let b2AugTargets = Set(b2Moves.filter { $0.origin == .augment(RicochetBishops.id) }.map(\.to))
        XCTAssertEqual(b2AugTargets, Set(["b4", "c5", "d6", "e7", "f8"].map(sq)))

        // Rank edge (e8) never bounces to f7.
        let sRankEdge = try makeState("7k/3B4/8/8/8/8/8/4K3 w - - 0 1", engine: e, white: [RicochetBishops.id])
        let rankTargets = Set(moves(e, sRankEdge, from: "d7").map(\.to))
        XCTAssertTrue(rankTargets.contains(sq("e8")))
        XCTAssertFalse(rankTargets.contains(sq("f7")))
    }

    func testRicochetBishopsBounceCaptureAndCheck() throws {
        let e = engine

        // Bounce capture on c5 stops past c5.
        var sCap = try makeState("4k3/8/8/2n5/8/8/8/2B1K3 w - - 0 1", engine: e, white: [RicochetBishops.id])
        let capTargets = Set(moves(e, sCap, from: "c1").map(\.to))
        XCTAssertTrue(capTargets.contains(sq("c5")))
        XCTAssertFalse(capTargets.contains(sq("d6")))

        play(e, &sCap, "c1c5")
        XCTAssertEqual(sCap.position[sq("c5")]?.kind, .bishop)
        XCTAssertEqual(sCap.position[sq("c5")]?.color, .white)
        assertHealthy(e, sCap)

        // Bounced line c1 -> a3 -> b4 -> c5 -> d6 -> e7 attacks enemy King on e7 -> isInCheck.
        let checkFEN = "8/4k3/8/8/8/8/8/2B1K3 w - - 0 1"
        let sPlain = try makeState(checkFEN, engine: e)
        XCTAssertFalse(e.isInCheck(sPlain, .black))

        let sCheck = try makeState(checkFEN, engine: e, white: [RicochetBishops.id])
        XCTAssertTrue(e.isInCheck(sCheck, .black))
        XCTAssertTrue(moves(e, sCheck, from: "c1").contains { $0.to == sq("e7") })
    }

    // MARK: - Shield Interaction & Fuzz

    func testShieldBounceReturnsAttackerToOrigin() throws {
        let e = engine

        // Flank Guard hopped capture into shielded enemy rook returns attacker to a1.
        var sRook = try makeState("4k3/8/8/8/8/8/8/RN2r1K1 w - - 0 1", engine: e, white: [FlankGuard.id])
        let rookTargetID = try XCTUnwrap(sRook.position[sq("e1")]?.id)
        sRook.updateStatus(rookTargetID) { $0.shield = 1 }

        play(e, &sRook, "a1e1")
        XCTAssertEqual(sRook.position[sq("a1")]?.kind, .rook)
        XCTAssertEqual(sRook.position[sq("a1")]?.color, .white)
        XCTAssertEqual(sRook.position[sq("e1")]?.id, rookTargetID)
        XCTAssertEqual(sRook.status(of: rookTargetID).shield, 0)
        XCTAssertEqual(sRook.lastEvents.first?.shieldAbsorbed, true)
        assertHealthy(e, sRook)

        // Ricochet Bishops bounced capture into shielded enemy knight returns attacker to c1.
        var sBishop = try makeState("4k3/8/8/2n5/8/8/8/2B1K3 w - - 0 1", engine: e, white: [RicochetBishops.id])
        let knightTargetID = try XCTUnwrap(sBishop.position[sq("c5")]?.id)
        sBishop.updateStatus(knightTargetID) { $0.shield = 1 }

        play(e, &sBishop, "c1c5")
        XCTAssertEqual(sBishop.position[sq("c1")]?.kind, .bishop)
        XCTAssertEqual(sBishop.position[sq("c1")]?.color, .white)
        XCTAssertEqual(sBishop.position[sq("c5")]?.id, knightTargetID)
        XCTAssertEqual(sBishop.status(of: knightTargetID).shield, 0)
        XCTAssertEqual(sBishop.lastEvents.first?.shieldAbsorbed, true)
        assertHealthy(e, sBishop)
    }

    // MARK: - Ascended Monarch

    func testAscendedMonarchTwoStepBlockedAndCastling() throws {
        let e = engine
        // Open board: King on e4 reaches 2-step orthogonal and diagonal squares.
        let open = try makeState("4k3/8/8/8/4K3/8/8/8 w - - 0 1", engine: e, white: [AscendedMonarch.id])
        let openMoves = moves(e, open, from: "e4")
        XCTAssertTrue(openMoves.contains { $0.to == sq("e6") && $0.motion == .slide && $0.origin == .augment(AscendedMonarch.id) })
        XCTAssertTrue(openMoves.contains { $0.to == sq("g6") && $0.motion == .slide })
        XCTAssertTrue(openMoves.contains { $0.to == sq("c4") && $0.motion == .slide })
        XCTAssertEqual(AscendedMonarch().pieceBadges(owner: .white, state: open).count, 1)

        // Blocked 1-step square (e5 friendly pawn, f5 enemy knight) blocks 2-step beyond it.
        let blocked = try makeState("4k3/8/8/4Pn2/4K3/8/8/8 w - - 0 1", engine: e, white: [AscendedMonarch.id])
        let blockedTargets = Set(moves(e, blocked, from: "e4").map(\.to))
        XCTAssertFalse(blockedTargets.contains(sq("e6")))
        XCTAssertFalse(blockedTargets.contains(sq("g6")))
        XCTAssertTrue(blockedTargets.contains(sq("c4")))

        // Castling e1g1 keeps .castleKingside flag and is not duplicated.
        let castle = try makeState("4k3/8/8/8/8/8/8/4K2R w K - 0 1", engine: e, white: [AscendedMonarch.id])
        let e1g1 = moves(e, castle, from: "e1").filter { $0.to == sq("g1") }
        XCTAssertEqual(e1g1.count, 1)
        XCTAssertEqual(e1g1.first?.flag, .castleKingside)
    }

    func testAscendedMonarchPawnImmunityAndKnightStillChecks() throws {
        let e = engine
        // Enemy pawn on d5 vs White Monarch King on e4: no pawn capture, not in check, not an attacker.
        let s = try makeState("4k3/8/8/3p4/4K3/8/8/8 b - - 0 1", engine: e, white: [AscendedMonarch.id])
        XCTAssertFalse(moves(e, s, from: "d5").contains { $0.to == sq("e4") })
        XCTAssertFalse(e.isInCheck(s, .white))
        XCTAssertFalse(e.attackers(of: sq("e4"), by: .black, in: s).contains(sq("d5")))

        // Enemy knight on f6 still checks the Monarch King on e4.
        let withKnight = try makeState("4k3/8/5n2/3p4/4K3/8/8/8 b - - 0 1", engine: e, white: [AscendedMonarch.id])
        XCTAssertTrue(e.isInCheck(withKnight, .white))
        let attackers = e.attackers(of: sq("e4"), by: .black, in: withKnight)
        XCTAssertTrue(attackers.contains(sq("f6")))
        XCTAssertFalse(attackers.contains(sq("d5")))
    }

    func testAscendedMonarchBlocksForwardMarchStraightCapture() throws {
        let e = engine
        let s = try makeState("4k3/8/8/4p3/4K3/8/8/8 b - - 0 1", engine: e, white: [AscendedMonarch.id], black: [ForwardMarch.id])
        XCTAssertFalse(moves(e, s, from: "e5").contains { $0.to == sq("e4") })
        XCTAssertFalse(e.isInCheck(s, .white))
        XCTAssertFalse(e.attackers(of: sq("e4"), by: .black, in: s).contains(sq("e5")))
    }

    func testSixfoldCheckDoesNotCountPawnAttackOnMonarch() throws {
        let e = engine
        var s = try makeState("4k3/8/3p4/8/4K3/8/8/8 b - - 0 1", engine: e, white: [AscendedMonarch.id], black: [SixfoldCheck.id])
        play(e, &s, "d6d5")
        XCTAssertEqual(s.owned(SixfoldCheck.id, by: .black)?.counter(SixfoldCheck.counterKey) ?? 0, 0)
        XCTAssertFalse(e.isInCheck(s, .white))
        assertHealthy(e, s)
    }

    func testRandomGamesWithStandardCatalogHaveNoViolations() {
        let e = engine
        for i in 0..<10 {
            let report = RandomGame.play(engine: e, seed: 5000 + UInt64(i), maxPlies: 200)
            XCTAssertEqual(report.violations, [], "seed \(5000 + i) had violations")
        }
    }
}
