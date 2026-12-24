import ChessCoreTestSupport
import Foundation
import XCTest

@testable import ChessCore

private let e = ChessEngine()
private let cavalry = PhantomCavalry.id
private let heir = HeirApparent.id

private func kind(_ s: MatchState, _ square: String) -> TileKind { s.tiles[sq(square).index].kind }

private func targets(_ s: MatchState, from: String) -> Set<String> {
    Set(moves(e, s, from: from).map { $0.to.description })
}

private func heirSquares(_ s: MatchState) -> [Square] {
    Square.all.filter { s.position[$0].map { s.status(of: $0.id).isHeir } == true }
}

/// The promotion choices of the moves from `from` to `to`; nil stands for a plain move.
private func choices(_ s: MatchState, _ from: String, _ to: String) -> [PieceKind?] {
    moves(e, s, from: from).filter { $0.to == sq(to) }.map(\.promotion)
}

private let four: [PieceKind?] = PieceKind.promotionChoices.map { $0 }

private func turns(_ s: MatchState) -> [MultiMove] {
    e.legalActions(s, for: s.sideToMove).compactMap {
        if case .multiMove(let mm) = $0 { mm } else { nil }
    }
}

/// A two-move turn for any two pieces; Twin Step moves only pawns.
private struct AnyDouble: AugmentBehavior {
    static let id: AugmentID = "test.anyDouble"
    var definition = AugmentDefinition(
        id: AnyDouble.id, name: "Test Double", tier: .prismatic, archetype: .boardControl, summary: "TEST")

    func multiMoveGrants(owner: PlayerColor, state: MatchState) -> [MultiMoveGrant] {
        [MultiMoveGrant(source: Self.id, distinctPieces: true)]
    }
}

final class PhantomCavalryTests: XCTestCase {
    func testGhostBlocksPushAndKingForExactlyOneOpponentTurn() throws {
        var s = try makeState("3r4/4p3/3k4/4N3/8/8/8/4R1K1 w - - 0 1", white: [cavalry])
        play(e, &s, "e5g6")
        XCTAssertEqual(kind(s, "e5"), .ghost)
        XCTAssertEqual(
            s.lastEffects,
            [GameEffect(kind: .ghostPlaced, step: 0, source: cavalry, owner: .white, square: sq("e5"))])
        // The double push lands on the Ghost and the King may not enter it; the single push stays.
        XCTAssertEqual(targets(s, from: "e7"), ["e6"])
        XCTAssertFalse(targets(s, from: "d6").contains("e5"))
        assertHealthy(e, s)
        play(e, &s, "d8a8")
        XCTAssertEqual(kind(s, "e5"), .normal)
        XCTAssertEqual(
            s.lastEffects,
            [GameEffect(kind: .ghostExpired, step: 1, source: cavalry, owner: .white, square: sq("e5"))])
        XCTAssertTrue(targets(s, from: "e1").contains("e7"))
    }

    func testGhostStopsSliders() throws {
        var s = try makeState("4r2k/8/8/4N3/8/8/8/6K1 w - - 0 1", white: [cavalry])
        play(e, &s, "e5g6")
        XCTAssertTrue(targets(s, from: "e8").contains("e6"))
        XCTAssertFalse(targets(s, from: "e8").contains("e5"))
        XCTAssertFalse(targets(s, from: "e8").contains("e4"))
    }

    func testKnightsJumpOverButCannotLand() throws {
        var s = try makeState("7k/8/8/1n6/8/2N5/8/6K1 w - - 0 1", white: [cavalry])
        play(e, &s, "c3e4")
        XCTAssertFalse(targets(s, from: "b5").contains("c3"))
        XCTAssertTrue(targets(s, from: "b5").contains("d4"))
    }

    func testOwnSecondMoveOfADoubleTurnIsBlocked() throws {
        let engine = ChessEngine(catalog: AugmentCatalog.standard.adding([AnyDouble()]))
        let s = try makeState("7k/8/8/8/8/8/8/R2N2K1 w - - 0 1", engine: engine, white: [cavalry, AnyDouble.id])
        let knightFirst = engine.legalActions(s, for: .white).compactMap { action -> [Move]? in
            guard case .multiMove(let mm) = action, mm.steps.count == 2, mm.steps[0].from == sq("d1"),
                mm.steps[1].from == sq("a1")
            else { return nil }
            return mm.steps
        }
        XCTAssertTrue(knightFirst.contains { $0[1].to == sq("c1") })
        XCTAssertFalse(knightFirst.contains { [sq("d1"), sq("e1"), sq("f1")].contains($0[1].to) })
    }

    func testCaptureLeavesAGhostAndABounceLeavesNone() throws {
        var s = try makeState("7k/8/8/3p4/8/4N3/8/6K1 w - - 0 1", white: [cavalry])
        var t = s
        play(e, &s, "e3d5")
        XCTAssertEqual(kind(s, "e3"), .ghost)
        t.grantShield(sq("d5"), owner: .black, source: nil)
        play(e, &t, "e3d5")
        XCTAssertEqual(t.position[sq("e3")]?.kind, .knight)
        XCTAssertEqual(kind(t, "e3"), .normal)
        XCTAssertFalse(t.lastEffects.contains { $0.kind == .ghostPlaced })
    }

    func testSanctuaryStays() throws {
        var s = try makeState("7k/8/8/8/8/4N3/8/6K1 w - - 0 1", white: [cavalry])
        s.tiles[sq("e3").index] = TileState(.sanctuary, owner: .white)
        play(e, &s, "e3d5")
        XCTAssertEqual(kind(s, "e3"), .sanctuary)
    }

    func testGhostSurvivesADraft() throws {
        var s = try makeState("7k/8/8/8/8/4N3/8/6K1 w - - 0 1", white: [cavalry])
        play(e, &s, "e3d5")
        let players = [Sidestep.id, FlankGuard.id].map {
            PlayerDraft(offers: [DraftSlot(current: $0)], deck: [], seen: [$0], pick: nil, locked: false)
        }
        s.phase = .draft(DraftState(stage: 1, tier: .silver, players: players))
        for color in PlayerColor.allCases { try e.apply(.draftPick(slot: 0), by: color, to: &s) }
        XCTAssertNil(s.draft)
        XCTAssertEqual(kind(s, "e3"), .ghost)
        XCTAssertFalse(targets(s, from: "h8").contains("e3"))
        play(e, &s, "h8h7")
        XCTAssertEqual(kind(s, "e3"), .normal)
    }

    func testAPromotedKnightCountsAndAPromotingPawnLeavesNone() throws {
        var s = try makeState("7k/P7/8/8/8/8/8/6K1 w - - 0 1", white: [cavalry])
        play(e, &s, "a7a8n")
        XCTAssertEqual(kind(s, "a7"), .normal)
        play(e, &s, "h8h7")
        play(e, &s, "a8b6")
        XCTAssertEqual(kind(s, "a8"), .ghost)
    }

    func testBlackMirrored() throws {
        var s = try makeState("6k1/8/8/4n3/8/8/4P3/4R1K1 b - - 0 1", black: [cavalry])
        play(e, &s, "e5g6")
        XCTAssertEqual(s.tiles[sq("e5").index].owner, .black)
        XCTAssertEqual(targets(s, from: "e2"), ["e3", "e4"])
        XCTAssertFalse(targets(s, from: "e1").contains("e5"))
        play(e, &s, "g1h1")
        XCTAssertEqual(kind(s, "e5"), .normal)
    }
}

final class HeirApparentTests: XCTestCase {
    func testAcquireMarksTwoOneOrNoPawnsAndReportsThem() throws {
        var two = try makeState()
        acquire(heir, by: .white, state: &two)
        XCTAssertEqual(heirSquares(two).count, 2)
        XCTAssertTrue(heirSquares(two).allSatisfy { $0.rank == 1 })
        XCTAssertEqual(two.lastEffects.count, 2)
        XCTAssertEqual(
            Set(two.lastEffects),
            Set(heirSquares(two).map {
                GameEffect(
                    kind: .heirMarked, step: 0, source: heir, owner: .white, square: $0, piece: two.position[$0])
            }))

        var one = try makeState("4k3/8/8/8/8/8/3P4/4K3 w - - 0 1")
        acquire(heir, by: .white, state: &one)
        XCTAssertEqual(heirSquares(one), [sq("d2")])

        var none = try makeState("4k3/3p4/8/8/8/8/8/4K3 w - - 0 1")
        acquire(heir, by: .white, state: &none)
        XCTAssertEqual(heirSquares(none), [])
        XCTAssertEqual(none.lastEffects, [])
    }

    func testPawnsBelowThePromotionRankAreChosenFirst() throws {
        for seed in UInt64(1)...20 {
            var s = try makeState("7k/P7/1P6/8/8/8/2PP4/6K1 w - - 0 1")
            acquire(heir, by: .white, state: &s, seed: seed)
            XCTAssertEqual(Set(heirSquares(s)), [sq("c2"), sq("d2")])
            var t = try makeState("7k/P7/1P6/8/8/8/2P5/6K1 w - - 0 1")
            acquire(heir, by: .white, state: &t, seed: seed)
            XCTAssertEqual(heirSquares(t).count, 2)
            XCTAssertTrue(heirSquares(t).contains(sq("c2")))
        }
    }

    func testSameSeedSameHeirs() throws {
        var picks: Set<[Square]> = []
        for seed in UInt64(1)...20 {
            var a = try makeState()
            var b = try makeState()
            acquire(heir, by: .black, state: &a, seed: seed)
            acquire(heir, by: .black, state: &b, seed: seed)
            XCTAssertEqual(a, b)
            picks.insert(heirSquares(a))
        }
        XCTAssertGreaterThan(picks.count, 5)
    }

    func testPushPromotesOnTheSixthAndClearsTheMark() throws {
        var s = try makeState("7k/8/8/P7/8/8/8/6K1 w - - 0 1", white: [heir])
        s.markHeir(sq("a5"), owner: .white, source: heir)
        XCTAssertEqual(choices(s, "a5", "a6"), four)
        XCTAssertTrue(moves(e, s, from: "a5").allSatisfy { $0.origin == .augment(heir) })
        let id = s.position[sq("a5")]!.id
        play(e, &s, "a5a6q")
        XCTAssertEqual(s.position[sq("a6")]?.kind, .queen)
        XCTAssertNil(s.statuses[id])
        XCTAssertEqual(s.lastEffects, [])
        assertHealthy(e, s)
    }

    func testOtherPawnsAreUnaffected() throws {
        var s = try makeState("7k/8/8/1P5P/8/8/8/6K1 w - - 0 1", white: [heir])
        s.markHeir(sq("b5"), owner: .white, source: heir)
        XCTAssertEqual(choices(s, "h5", "h6"), [nil])
        XCTAssertNil(e.resolveMove(s, from: sq("h5"), to: sq("h6"), promotion: .queen))
    }

    func testCaptureAndEnPassantPromote() throws {
        var s = try makeState("7k/8/1n6/P7/8/8/8/6K1 w - - 0 1", white: [heir])
        s.markHeir(sq("a5"), owner: .white, source: heir)
        XCTAssertEqual(choices(s, "a5", "b6"), four)
        play(e, &s, "a5b6r")
        XCTAssertEqual(s.position[sq("b6")]?.kind, .rook)

        var t = try makeState("7k/2p5/8/1P6/8/8/8/6K1 b - - 0 1", white: [heir])
        t.markHeir(sq("b5"), owner: .white, source: heir)
        play(e, &t, "c7c5")
        let passing = moves(e, t, from: "b5").filter { $0.flag == .enPassant }
        XCTAssertEqual(passing.map(\.promotion), four)
        play(e, &t, "b5c6n")
        XCTAssertEqual(t.position[sq("c6")]?.kind, .knight)
        XCTAssertNil(t.position[sq("c5")])
    }

    func testForwardMarchAndSidestepPromote() throws {
        var s = try makeState("7k/8/n7/P7/8/8/8/6K1 w - - 0 1", white: [ForwardMarch.id, heir])
        s.markHeir(sq("a5"), owner: .white, source: heir)
        XCTAssertEqual(choices(s, "a5", "a6"), four)
        play(e, &s, "a5a6b")
        XCTAssertEqual(s.position[sq("a6")]?.kind, .bishop)

        // An Heir already on the 6th (as after a swap) promotes on its next move, sideways too.
        var t = try makeState("7k/8/1P6/8/8/8/8/6K1 w - - 0 1", white: [Sidestep.id, heir])
        t.markHeir(sq("b6"), owner: .white, source: heir)
        XCTAssertEqual(choices(t, "b6", "a6"), four)
        XCTAssertEqual(choices(t, "b6", "c6"), four)
        play(e, &t, "b6c6q")
        XCTAssertEqual(t.position[sq("c6")]?.kind, .queen)
    }

    func testBothHeirsPromoteInOneTwinStep() throws {
        var s = try makeState("4k3/8/8/P6P/8/8/8/4K3 w - - 0 1", white: [TwinStep.id, heir])
        s.updateAugment(TwinStep.id, owner: .white) { $0.usesRemaining = 1 }
        s.markHeir(sq("a5"), owner: .white, source: heir)
        s.markHeir(sq("h5"), owner: .white, source: heir)
        let double = try XCTUnwrap(turns(s).first { $0.steps.map(\.uci) == ["a5a6q", "h5h6q"] })
        try e.apply(.multiMove(double), by: .white, to: &s)
        XCTAssertEqual(s.position[sq("a6")]?.kind, .queen)
        XCTAssertEqual(s.position[sq("h6")]?.kind, .queen)
        XCTAssertEqual(heirSquares(s), [])
        assertHealthy(e, s)
    }

    func testABounceKeepsTheMarkAndACapturedHeirLeavesNoStatus() throws {
        var s = try makeState("7k/8/1n6/P7/8/8/8/6K1 w - - 0 1", white: [heir])
        s.markHeir(sq("a5"), owner: .white, source: heir)
        s.grantShield(sq("b6"), owner: .black, source: nil)
        play(e, &s, "a5b6q")
        XCTAssertEqual(s.position[sq("a5")]?.kind, .pawn)
        XCTAssertEqual(heirSquares(s), [sq("a5")])

        var t = try makeState("7k/8/1p6/P7/8/8/8/6K1 b - - 0 1", white: [heir])
        t.markHeir(sq("a5"), owner: .white, source: heir)
        let id = t.position[sq("a5")]!.id
        play(e, &t, "b6a5")
        XCTAssertNil(t.statuses[id])
        assertHealthy(e, t)
    }

    func testBlackPromotesOnTheThird() throws {
        var s = try makeState("6k1/8/8/8/p7/8/8/6K1 b - - 0 1", black: [heir])
        s.markHeir(sq("a4"), owner: .black, source: heir)
        XCTAssertEqual(choices(s, "a4", "a3"), four)
        play(e, &s, "a4a3q")
        XCTAssertEqual(s.position[sq("a3")]?.kind, .queen)
    }

    func testTheResultDoesNotDependOnCardOrder() throws {
        var results: [Set<Move>] = []
        for order in [
            [Sidestep.id, ForwardMarch.id, heir], [heir, ForwardMarch.id, Sidestep.id],
            [Sidestep.id, heir, ForwardMarch.id],
        ] {
            var s = try makeState("7k/8/n7/P3P3/8/8/8/6K1 w - - 0 1", white: order, black: [FlankGuard.id])
            s.markHeir(sq("a5"), owner: .white, source: heir)
            s.markHeir(sq("e5"), owner: .white, source: heir)
            results.append(Set(e.legalActions(s, for: .white).compactMap { if case .move(let m) = $0 { m } else { nil } }))
        }
        XCTAssertEqual(results[0], results[1])
        XCTAssertEqual(results[0], results[2])
    }

    func testBothPlayersSeeTheCrowns() throws {
        var s = try makeState()
        acquire(heir, by: .white, state: &s)
        for viewer in PlayerColor.allCases {
            let crowned = e.projection(s, viewer: viewer).squares.filter {
                $0.badges.contains { $0.source == heir && $0.icon == "crown" }
            }
            XCTAssertEqual(crowned.map(\.square), heirSquares(s))
        }
    }
}

/// Random matches with the new cards. `SOAK=1` plays the full 500 per catalog.
final class CavalryHeirSoakTests: XCTestCase {
    func testRandomMatchesStayValidAndUseBothCards() throws {
        let games = ProcessInfo.processInfo.environment["SOAK"] == "1" ? 500 : 30
        for (name, engine) in [("standard", e), ("fuzz", ChessEngine(catalog: TestAugments.fuzzCatalog()))] {
            var owned: [AugmentID: Int] = [:]
            var triggeredIn: [AugmentID: Int] = [:]
            var ghosts = 0
            var marks = 0
            var promotions = 0
            for seed in 0..<games {
                let report = RandomGame.play(engine: engine, seed: 20_000 + UInt64(seed), maxPlies: 250)
                XCTAssertEqual(report.violations, [], "\(name) seed \(seed)")
                let s = report.state
                for card in Set(PlayerColor.allCases.flatMap { s[player: $0].augments.map(\.id) }) {
                    owned[card, default: 0] += 1
                }
                var early = 0
                for entry in s.log {
                    guard case .action(_, let action, _) = entry else { continue }
                    var steps: [Move] = []
                    if case .move(let m) = action { steps = [m] }
                    if case .multiMove(let mm) = action { steps = mm.steps }
                    early += steps.filter { $0.origin == .augment(heir) }.count
                }
                // The fuzz catalog's probe places Ghosts too, so only count matches that own the card.
                let placed =
                    PlayerColor.allCases.contains { s.owned(cavalry, by: $0) != nil }
                    ? report.effectCounts[.ghostPlaced, default: 0] : 0
                ghosts += placed
                marks += report.effectCounts[.heirMarked, default: 0]
                promotions += early
                if placed > 0 { triggeredIn[cavalry, default: 0] += 1 }
                if early > 0 { triggeredIn[heir, default: 0] += 1 }
                if seed % max(1, games / 50) == 0 {
                    XCTAssertEqual(try engine.replay(config: s.config, log: s.log), s, "\(name) seed \(seed)")
                    XCTAssertEqual(
                        RandomGame.play(engine: engine, seed: 20_000 + UInt64(seed), maxPlies: 250).state, s)
                }
            }
            print(
                "soak \(name): \(games) games; phantomCavalry owned in \(owned[cavalry, default: 0]), ghosts \(ghosts) "
                    + "in \(triggeredIn[cavalry, default: 0]) games; heirApparent owned in "
                    + "\(owned[heir, default: 0]), marks \(marks), early promotions \(promotions) "
                    + "in \(triggeredIn[heir, default: 0]) games")
            for card in [cavalry, heir] {
                XCTAssertGreaterThan(owned[card, default: 0], 0, "\(name) \(card.rawValue)")
                XCTAssertGreaterThan(triggeredIn[card, default: 0], 0, "\(name) \(card.rawValue)")
            }
        }
    }
}
