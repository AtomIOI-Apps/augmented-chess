import ChessCoreTestSupport
import Foundation
import XCTest

@testable import ChessCore

private let e = ChessEngine()
private let recomb = Recombobulator.id
private let glass = GlassCannon.id

private func kind(_ s: MatchState, _ square: String) -> PieceKind? { s.position[sq(square)]?.kind }

private func status(_ s: MatchState, _ square: String) -> PieceStatus { s.status(of: s.position[sq(square)]!.id) }

private func shield(_ s: MatchState, _ square: String) -> Int { status(s, square).shield }

private func left(_ s: MatchState, _ square: String) -> Int? { status(s, square).tags[GlassCannon.regrowTag] }

private func count(_ s: MatchState, _ color: PlayerColor, _ kinds: Set<PieceKind>) -> Int {
    s.position.pieces(of: color).filter { kinds.contains($0.piece.kind) }.count
}

private func hud(_ s: MatchState, _ color: PlayerColor = .white) -> String? {
    e.catalog.behavior(glass)!.hudCounter(owner: color, state: s)
}

private func badges(_ s: MatchState, _ color: PlayerColor = .white) -> [String?] {
    e.catalog.behavior(glass)!.pieceBadges(owner: color, state: s).map(\.text)
}

private func effects(_ s: MatchState) -> [String] {
    s.lastEffects.map { "\($0.kind.rawValue) \($0.square?.description ?? "-") \($0.source?.rawValue ?? "-")" }
}

final class RecombobulatorTests: XCTestCase {
    /// All four minors at home, with d2 free for the bonus pawn.
    private let fullSet = "rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR w KQkq - 0 1"

    private func rebuilt(_ fen: String, seed: UInt64, engine: ChessEngine = e) throws -> MatchState {
        var s = try makeState(fen)
        acquire(recomb, by: .white, state: &s, engine: engine, seed: seed)
        return s
    }

    func testAFullSetGivesSixRooksAndQueensAndNinePawns() throws {
        for seed in UInt64(0)..<40 {
            let before = try makeState(fullSet)
            let s = try rebuilt(fullSet, seed: seed)
            XCTAssertEqual(count(s, .white, [.knight, .bishop]), 0)
            // Two old Rooks and one old Queen, plus the four rebuilt pieces.
            XCTAssertEqual(count(s, .white, [.rook, .queen]), 7)
            XCTAssertEqual(count(s, .white, [.rook]) >= 5, true, "seed \(seed)")
            XCTAssertLessThanOrEqual(count(s, .white, [.queen]), 2, "seed \(seed)")
            XCTAssertEqual(count(s, .white, [.pawn]), 9)
            XCTAssertEqual(kind(s, "d2"), .pawn)
            XCTAssertEqual(count(s, .black, [.knight, .bishop]), 4)
            for square in ["b1", "c1", "f1", "g1"] {
                XCTAssertEqual(s.position[sq(square)]?.id, before.position[sq(square)]?.id)
            }
            XCTAssertEqual(s.position.castling, before.position.castling)
            assertHealthy(e, s)
        }
    }

    func testEffectsAreInSquareOrderThenThePawn() throws {
        let s = try rebuilt(fullSet, seed: 3)
        XCTAssertEqual(
            effects(s),
            ["b1", "c1", "f1", "g1"].map { "pieceTransformed \($0) recombobulator" } + ["pieceSummoned d2 recombobulator"])
        XCTAssertEqual(s.lastEffects.prefix(4).map(\.oldKind), [.knight, .bishop, .bishop, .knight])
    }

    func testQueenOddsAndCap() throws {
        var firstQueens = 0
        var laterQueens = 0
        for seed in UInt64(0)..<2000 {
            let s = try rebuilt(fullSet, seed: seed)
            let new = s.lastEffects.prefix(4).compactMap { $0.piece?.kind }
            XCTAssertEqual(new.count, 4)
            XCTAssertTrue(new.allSatisfy { $0 == .rook || $0 == .queen })
            XCTAssertLessThanOrEqual(new.filter { $0 == .queen }.count, 1, "seed \(seed)")
            if new.first == .queen { firstQueens += 1 }
            if new.dropFirst().contains(.queen) { laterQueens += 1 }
        }
        XCTAssertEqual(Double(firstQueens) / 2000, 1.0 / 6, accuracy: 0.03)
        XCTAssertGreaterThan(laterQueens, 0)
    }

    func testOddsAndCapAreParams() throws {
        var card = Recombobulator()
        card.definition.params = ["queenOneIn": 1, "maxQueens": 2]
        let engine = ChessEngine(catalog: AugmentCatalog([card]))
        let s = try rebuilt(fullSet, seed: 1, engine: engine)
        XCTAssertEqual(["b1", "c1", "f1", "g1"].map { kind(s, $0) }, [.queen, .queen, .rook, .rook])
    }

    func testSameSeedSamePieces() throws {
        for seed in UInt64(0)..<50 {
            XCTAssertEqual(try rebuilt(fullSet, seed: seed), try rebuilt(fullSet, seed: seed, engine: ChessEngine()))
        }
        XCTAssertGreaterThan(Set(try (UInt64(0)..<50).map { try rebuilt(fullSet, seed: $0).position.fen }).count, 1)
    }

    func testAFullSecondRankGivesNoPawn() throws {
        let s = try rebuilt(Position.startFEN, seed: 2)
        XCTAssertEqual(count(s, .white, [.pawn]), 8)
        XCTAssertEqual(s.lastEffects.map(\.kind), Array(repeating: .pieceTransformed, count: 4))
    }

    func testWithoutMinorsOnlyThePawnArrives() throws {
        let s = try rebuilt("4k3/8/8/8/8/8/8/R3K3 w Q - 0 1", seed: 2)
        XCTAssertEqual(effects(s), ["pieceSummoned d2 recombobulator"])
    }

    func testShieldsStayAndNoCastlingRightAppears() throws {
        var s = try makeState("4k3/8/8/8/8/8/PPPPPPPP/N3K2B w - - 0 1")
        s.updateStatus(s.position[sq("a1")]!.id) { $0.shield = 1 }
        acquire(recomb, by: .white, state: &s)
        XCTAssertEqual(shield(s, "a1"), 1)
        XCTAssertEqual(s.position.castling, [])
    }

    func testLaterKnightsStay() throws {
        var s = try makeState("4k3/P7/8/8/8/8/8/4K3 w - - 0 1")
        acquire(recomb, by: .white, state: &s)
        play(e, &s, "a7a8n")
        XCTAssertEqual(kind(s, "a8"), .knight)
        assertHealthy(e, s)
    }
}

final class GlassCannonTests: XCTestCase {
    /// A white Rook on a1 under attack by the black Rook on a8.
    private let duel = "r3k3/7p/8/8/8/8/7P/R3K3 w - - 0 1"

    /// White has the card and passes; Black hits the a1 Rook.
    private func broken(_ fen: String? = nil, rules: RuleConfig = RuleConfig()) throws -> MatchState {
        var s = try makeState(fen ?? duel, rules: rules)
        acquire(glass, by: .white, state: &s)
        play(e, &s, "h2h3")
        play(e, &s, "a8a1")
        return s
    }

    /// Moves both Kings back and forth for `turns` white turns.
    private func wait(_ s: inout MatchState, _ turns: Int) {
        for _ in 0..<turns {
            play(e, &s, s.position[sq("e1")] != nil ? "e1f1" : "f1e1")
            play(e, &s, s.position[sq("e8")] != nil ? "e8d7" : "d7e8")
        }
    }

    func testKnightsGoAndRooksAndBishopsGetShields() throws {
        for (fen, knights) in [
            (Position.startFEN, ["b1", "g1"]), ("4k3/8/8/8/8/8/8/RNBQKB1R w - - 0 1", ["b1"]),
            ("4k3/8/8/8/8/8/8/R1BQKB1R w - - 0 1", []),
        ] {
            var s = try makeState(fen)
            acquire(glass, by: .white, state: &s)
            XCTAssertEqual(count(s, .white, [.knight]), 0)
            XCTAssertEqual(
                effects(s),
                knights.map { "pieceDestroyed \($0) glassCannon" }
                    + ["a1", "c1", "f1", "h1"].map { "shieldGained \($0) glassCannon" })
            XCTAssertEqual(["a1", "c1", "f1", "h1"].map { shield(s, $0) }, [1, 1, 1, 1])
            XCTAssertEqual(shield(s, "d1"), 0)
            XCTAssertEqual(hud(s), "4/4")
            XCTAssertEqual(PlayerColor.allCases.flatMap { s[player: $0].captured }, [])
            XCTAssertEqual(s.statuses.count, 4)
            assertHealthy(e, s)
        }
    }

    func testDestroyedKnightsGiveNoCredit() throws {
        var s = try makeState(white: [BountyHunter.id, NecromancersToll.id])
        acquire(glass, by: .black, state: &s)
        XCTAssertEqual(s[player: .white].captured, [])
        XCTAssertEqual(s[player: .white].bonusRerolls, 0)
        XCTAssertEqual(s.owned(NecromancersToll.id, by: .white)?.counter(NecromancersToll.soulsKey), 0)
    }

    func testNoDoubleShield() throws {
        var s = try makeState("4k3/8/8/8/8/8/8/R3K3 w - - 0 1")
        s.updateStatus(s.position[sq("a1")]!.id) { $0.shield = 1 }
        acquire(glass, by: .white, state: &s)
        XCTAssertEqual(shield(s, "a1"), 1)
        XCTAssertEqual(s.lastEffects, [])
        XCTAssertEqual(status(s, "a1").tags, [GlassCannon.glassTag: 1])
    }

    func testTheShieldReturnsAtTheEndOfTheSixthTurn() throws {
        var s = try broken()
        XCTAssertEqual(effects(s), ["shieldBroken a1 -"])
        XCTAssertEqual(shield(s, "a1"), 0)
        XCTAssertEqual(left(s, "a1"), 6)
        XCTAssertEqual(badges(s), ["6"])
        XCTAssertEqual(hud(s), "0/1")
        // Black's Rook stayed in front of a1 or went home; either way it stays put from here.
        wait(&s, 5)
        XCTAssertEqual(shield(s, "a1"), 0)
        XCTAssertEqual(left(s, "a1"), 1)
        play(e, &s, s.position[sq("e1")] != nil ? "e1f1" : "f1e1")
        XCTAssertEqual(effects(s), ["shieldRegrown a1 glassCannon"])
        XCTAssertEqual(shield(s, "a1"), 1)
        XCTAssertNil(left(s, "a1"))
        XCTAssertEqual(badges(s), [])
        XCTAssertEqual(hud(s), "1/1")
        assertHealthy(e, s)
    }

    func testBlackOwnerAndTheAlwaysOriginBounce() throws {
        var rules = RuleConfig()
        rules.shieldBounce = .alwaysOrigin
        var s = try makeState("r3k3/7p/8/8/8/8/7P/R3K3 w - - 0 1", rules: rules)
        acquire(glass, by: .black, state: &s)
        play(e, &s, "a1a8")
        XCTAssertEqual(kind(s, "a1"), .rook)
        XCTAssertEqual(left(s, "a8"), 6)
        XCTAssertEqual(shield(s, "a8"), 0)
        // The count starts with Black's own turns, not with the turn that broke the shield.
        play(e, &s, "h7h6")
        XCTAssertEqual(left(s, "a8"), 5)
    }

    func testSanctuaryStopsTheCountAndTheNextBreakStartsItAgain() throws {
        for sanctuaryFirst in [true, false] {
            var s = try makeState(duel)
            if sanctuaryFirst { s[player: .white].augments = [OwnedAugment(id: SanctuaryTiles.id, stage: 0)] }
            acquire(glass, by: .white, state: &s)
            if !sanctuaryFirst { s[player: .white].augments.append(OwnedAugment(id: SanctuaryTiles.id, stage: 0)) }
            play(e, &s, "h2h3")
            play(e, &s, "a8a1")
            s.placeTile(TileState(.sanctuary, owner: .white, source: SanctuaryTiles.id), at: sq("a1"), owner: .white)
            play(e, &s, "e1f1")
            XCTAssertEqual(shield(s, "a1"), 1)
            XCTAssertEqual(badges(s), [])
            play(e, &s, "e8d7")
            play(e, &s, "f1e1")
            XCTAssertNil(left(s, "a1"), "sanctuaryFirst \(sanctuaryFirst)")
            XCTAssertEqual(shield(s, "a1"), 1)
            assertHealthy(e, s)
        }
    }

    func testAPromotedRookGetsNoShield() throws {
        var s = try makeState("4k3/P7/8/8/8/8/8/4K3 w - - 0 1")
        acquire(glass, by: .white, state: &s)
        play(e, &s, "a7a8r")
        XCTAssertEqual(shield(s, "a8"), 0)
        XCTAssertEqual(status(s, "a8").tags, [:])
        XCTAssertNil(hud(s))
    }

    func testACapturedOrDestroyedGlassPieceLeavesNoTag() throws {
        var s = try broken()
        let id = s.position[sq("a1")]!.id
        // The bounce left Black's Rook short of a1; White passes and Black takes the bare Rook.
        play(e, &s, "h3h4")
        let rook = s.position.pieces(of: .black).first { $0.piece.kind == .rook }!.square
        play(e, &s, rook.description + "a1")
        XCTAssertNil(s.statuses[id])
        XCTAssertNil(hud(s))

        var t = try makeState(duel)
        acquire(glass, by: .white, state: &t)
        let other = t.position[sq("a1")]!.id
        t.destroy(at: sq("a1"), owner: .white, source: nil)
        XCTAssertNil(t.statuses[other])
    }

    func testBothOrdersOfTheTwoCards() throws {
        for seed in UInt64(0)..<60 {
            var first = try makeState()
            acquire(glass, by: .white, state: &first, seed: seed)
            acquire(recomb, by: .white, state: &first, seed: seed)
            // Knights are gone, so only the shielded Bishops are rebuilt, shields and all.
            XCTAssertEqual(count(first, .white, [.knight, .bishop]), 0)
            XCTAssertEqual(["a1", "c1", "f1", "h1"].map { shield(first, $0) }, [1, 1, 1, 1])
            XCTAssertNil(first.position[sq("b1")])
            XCTAssertEqual(hud(first), "4/4")
            assertHealthy(e, first)

            var second = try makeState()
            acquire(recomb, by: .white, state: &second, seed: seed)
            acquire(glass, by: .white, state: &second, seed: seed)
            let rooks = count(second, .white, [.rook])
            XCTAssertTrue(rooks == 5 || rooks == 6, "seed \(seed): \(rooks)")
            // Every Rook is shielded; a Queen from the Recombobulator is not.
            XCTAssertEqual(hud(second), "\(rooks)/\(rooks)")
            assertHealthy(e, second)
        }
    }

    func testPhantomCavalryWithoutKnightsDoesNothing() throws {
        var s = try makeState("4k3/8/8/8/8/8/8/RN2K3 w - - 0 1", white: [PhantomCavalry.id])
        acquire(glass, by: .white, state: &s)
        play(e, &s, "a1a4")
        XCTAssertEqual(s.lastEffects, [])
        XCTAssertTrue(s.tiles.allSatisfy { $0.kind == .normal })
    }
}

/// Random matches until the cards are picked in drafts. `SOAK=1` runs 500 per card list.
final class RecombobulatorGlassSoakTests: XCTestCase {
    func testRandomMatchesStayValidAndUseBothCards() throws {
        let games = ProcessInfo.processInfo.environment["SOAK"] == "1" ? 500 : 30
        for (name, engine) in [("standard", e), ("fuzz", ChessEngine(catalog: TestAugments.fuzzCatalog()))] {
            var owned: [AugmentID: Int] = [:]
            var rebuiltIn = 0
            var destroyedIn = 0
            var regrownIn = 0
            for seed in 0..<games {
                let report = RandomGame.play(engine: engine, seed: 50_000 + UInt64(seed), maxPlies: 250)
                XCTAssertEqual(report.violations, [], "\(name) seed \(seed)")
                let s = report.state
                for card in Set(PlayerColor.allCases.flatMap { s[player: $0].augments.map(\.id) }) {
                    owned[card, default: 0] += 1
                }
                // Shattered Board destroys pieces too; only these cards report the other two.
                if report.effectCounts[.pieceTransformed, default: 0] > 0 { rebuiltIn += 1 }
                if report.effectCounts[.pieceDestroyed, default: 0] > 0 { destroyedIn += 1 }
                if report.effectCounts[.shieldRegrown, default: 0] > 0 { regrownIn += 1 }
                if seed % max(1, games / 50) == 0 {
                    XCTAssertEqual(try engine.replay(config: s.config, log: s.log), s, "\(name) seed \(seed)")
                    XCTAssertEqual(
                        RandomGame.play(engine: engine, seed: 50_000 + UInt64(seed), maxPlies: 250).state, s)
                }
            }
            print(
                "soak \(name): \(games) games; recombobulator owned in \(owned[recomb, default: 0]), rebuilt pieces in "
                    + "\(rebuiltIn); glassCannon owned in \(owned[glass, default: 0]), destroyed pieces in \(destroyedIn), "
                    + "regrew a shield in \(regrownIn)")
            for card in [recomb, glass] { XCTAssertGreaterThan(owned[card, default: 0], 0, "\(name) \(card.rawValue)") }
            for triggered in [rebuiltIn, destroyedIn, regrownIn] { XCTAssertGreaterThan(triggered, 0, name) }
        }
    }
}
