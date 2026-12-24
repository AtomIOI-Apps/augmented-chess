import ChessCoreTestSupport
import Foundation
import XCTest

@testable import ChessCore

final class EffectTests: XCTestCase {
    let e = ChessEngine()
    /// d2 is free, so Reinforcements deploys at once.
    let gapFEN = "rnbqkbnr/pppppppp/8/8/8/8/PPP1PPPP/RNBQKBNR w KQkq - 0 1"

    /// An open Silver draft with one offer (and one reroll card) per player.
    private func openDraft(_ s: inout MatchState, white: AugmentID, black: AugmentID) {
        let players = [white, black].map {
            PlayerDraft(
                offers: [DraftSlot(current: $0)], deck: [Sidestep.id], seen: [$0], pick: nil, locked: false)
        }
        s.phase = .draft(DraftState(stage: 0, tier: .silver, players: players))
    }

    private func sanctuaries(_ s: MatchState) -> [Square] {
        Square.all.filter { s.tile($0).kind == .sanctuary }
    }

    private func draftList(_ s: MatchState) -> [GameEffect] {
        let d2 = sq("d2")
        var out = [
            GameEffect(kind: .cardAcquired, step: 0, source: Reinforcements.id, owner: .white),
            GameEffect(
                kind: .pieceSummoned, step: 0, source: Reinforcements.id, owner: .white, square: d2,
                piece: s.position[d2]),
            GameEffect(kind: .cardAcquired, step: 0, source: SanctuaryTiles.id, owner: .black),
        ]
        out += sanctuaries(s).map {
            GameEffect(kind: .sanctuaryPlaced, step: 0, source: SanctuaryTiles.id, owner: .black, square: $0)
        }
        return out
    }

    func testDraftReportsNothingUntilBothHaveLocked() throws {
        var s = try makeState(gapFEN, engine: e)
        play(e, &s, "b1c3")
        play(e, &s, "b8c6")
        openDraft(&s, white: Reinforcements.id, black: SanctuaryTiles.id)
        try e.apply(.draftReroll(slot: 0), by: .black, to: &s)
        XCTAssertEqual(s.lastEffects, [])
        try e.apply(.draftReroll(slot: 0), by: .white, to: &s)
        XCTAssertEqual(s.lastEffects, [])
        try e.apply(.draftPick(slot: 0), by: .white, to: &s)
        XCTAssertEqual(s.lastEffects, [])
        XCTAssertTrue(e.timeout(.black, state: &s))
        XCTAssertEqual(
            s.lastEffects,
            [
                GameEffect(kind: .cardAcquired, step: 0, source: Sidestep.id, owner: .white),
                GameEffect(kind: .cardAcquired, step: 0, source: Sidestep.id, owner: .black),
            ])
    }

    func testSecondLockReportsWhiteThenBlackAtStepZero() throws {
        var s = try makeState(gapFEN, engine: e)
        play(e, &s, "b1c3")
        openDraft(&s, white: Reinforcements.id, black: SanctuaryTiles.id)
        // Black locks first: the order of the list does not depend on who was faster.
        try e.apply(.draftPick(slot: 0), by: .black, to: &s)
        XCTAssertEqual(s.lastEffects, [])
        try e.apply(.draftPick(slot: 0), by: .white, to: &s)
        XCTAssertEqual(sanctuaries(s).count, 2)
        XCTAssertEqual(s.lastEvents.count, 1, "drafts keep the last move")
        XCTAssertEqual(s.lastEffects, draftList(s))
    }

    func testWaitingReinforcementArrivesAfterTheMove() throws {
        var s = try makeState(engine: e, white: [Reinforcements.id])
        s.updateAugment(Reinforcements.id, owner: .white) { $0.counters[Reinforcements.waitingKey] = 1 }
        play(e, &s, "e2e4")
        XCTAssertEqual(
            s.lastEffects,
            [
                GameEffect(
                    kind: .pieceSummoned, step: 1, source: Reinforcements.id, owner: .white, square: sq("e2"),
                    piece: s.position[sq("e2")])
            ])
        play(e, &s, "e7e5")
        XCTAssertEqual(s.lastEffects, [], "cleared by the next action")
    }

    func testSanctuaryGivesShieldThenReturnsToNormal() throws {
        var s = try makeState(engine: e, white: [SanctuaryTiles.id])
        s.tiles[sq("c3").index] = TileState(.sanctuary, owner: .white, source: SanctuaryTiles.id)
        play(e, &s, "b1c3")
        XCTAssertEqual(
            s.lastEffects,
            [
                GameEffect(
                    kind: .shieldGained, step: 1, source: SanctuaryTiles.id, owner: .white, square: sq("c3"),
                    piece: s.position[sq("c3")]),
                GameEffect(kind: .sanctuaryUsed, step: 1, source: SanctuaryTiles.id, owner: .white, square: sq("c3")),
            ])
    }

    func testShieldBreakIsReportedDuringTheMoveAndRejectedActionsKeepIt() throws {
        var s = try makeState("4k3/8/8/3p4/4P3/8/8/4K3 w - - 0 1", engine: e)
        let victim = s.position[sq("d5")]!
        s.updateStatus(victim.id) { $0.shield = 1 }
        play(e, &s, "e4d5")
        let list = [GameEffect(kind: .shieldBroken, step: 0, owner: .black, square: sq("d5"), piece: victim)]
        XCTAssertEqual(s.lastEffects, list)
        XCTAssertTrue(s.lastEvents[0].shieldAbsorbed)

        let before = s
        XCTAssertThrowsError(try e.apply(.draftPick(slot: 0), by: .black, to: &s))
        XCTAssertFalse(e.timeout(.white, state: &s))
        XCTAssertEqual(s, before)
    }

    func testEffectiveTimeoutClearsEffects() throws {
        var s = try makeState(engine: e, clock: .rapid5plus3)
        s.report(.extraMove, owner: .white)
        XCTAssertTrue(e.timeout(.white, state: &s))
        XCTAssertEqual(s.lastEffects, [])
    }

    func testTwinStepReportsExtraMoveAtStepOne() throws {
        var s = try makeState(engine: e, white: [TwinStep.id])
        s.updateAugment(TwinStep.id, owner: .white) { $0.usesRemaining = 1 }
        let turn = try XCTUnwrap(e.optionalMultiMoves(s, for: .white).first)
        let second = s.position[turn.steps[1].from]
        try e.apply(.multiMove(turn), by: .white, to: &s)
        XCTAssertEqual(
            s.lastEffects,
            [
                GameEffect(
                    kind: .extraMove, step: 1, source: TwinStep.id, owner: .white, square: turn.steps[1].from,
                    piece: second)
            ])
    }

    func testOnlyGhostExpiryIsReported() throws {
        var s = try makeState(engine: e)
        s.tiles[sq("a4").index] = TileState(.ghost, owner: .black, source: "test.ghost", expiresAtTurn: 1)
        s.tiles[sq("h4").index] = TileState(.void, source: "test.void", expiresAtTurn: 1)
        var picture = BoardPicture(s)
        play(e, &s, "b1c3")
        XCTAssertEqual(
            s.lastEffects,
            [GameEffect(kind: .ghostExpired, step: 1, source: "test.ghost", owner: .black, square: sq("a4"))])
        picture.repaint(events: s.lastEvents, effects: s.lastEffects, turnsTaken: s.turnsTaken)
        XCTAssertEqual(picture, BoardPicture(s))
    }

    /// The helpers no card uses yet, and the picture that follows from their reports.
    func testHelpersChangeAndReport() throws {
        var s = try makeState("4k3/8/8/8/8/8/8/RN2K2R w KQ - 0 1", engine: e)
        let start = s
        var picture = BoardPicture(s)
        let card: AugmentID = "test.card"
        let rook = s.position[sq("a1")]!

        for (square, kind) in [(sq("b1"), PieceKind.queen), (sq("a1"), PieceKind.bishop)] {
            s.transform(at: square, to: kind, owner: .white, source: card)
        }
        XCTAssertEqual(s.position[sq("a1")], Piece(.bishop, .white, id: rook.id))
        XCTAssertFalse(s.position.castling.contains(.queenside(.white)))
        XCTAssertTrue(s.position.castling.contains(.kingside(.white)))

        s.markHeir(sq("b1"), owner: .white, source: card)
        s.grantShield(sq("b1"), owner: .white, source: card)
        s.grantShield(sq("h1"), regrown: true, owner: .white, source: card)
        s.swapPieces(sq("a1"), sq("b1"), owner: .white, source: card)
        s.destroy(at: sq("h1"), owner: .white, source: card)
        XCTAssertFalse(s.position.castling.contains(.kingside(.white)))
        XCTAssertNil(s.statuses[start.position[sq("h1")]!.id])
        XCTAssertEqual(s[player: .white].captured, [])

        s.position.castling.insert(.both(.white))
        s.displaceKing(from: sq("e1"), to: sq("e2"), owner: .white, source: card)
        XCTAssertFalse(s.position.castling.contains(.kingside(.white)))
        let id = s.summon(.knight, owner: .black, at: sq("h8"), source: card)
        XCTAssertEqual(id, start.position.nextPieceID)
        XCTAssertEqual(s.position.nextPieceID, id + 1)

        XCTAssertEqual(
            s.lastEffects.map(\.kind),
            [
                .pieceTransformed, .pieceTransformed, .heirMarked, .shieldGained, .shieldRegrown, .piecesSwapped,
                .pieceDestroyed, .kingDisplaced, .pieceSummoned,
            ])
        XCTAssertEqual(s.lastEffects[1].oldKind, .rook)
        let swap = s.lastEffects[5]
        XCTAssertEqual(swap.piece, s.position[sq("b1")])
        XCTAssertEqual(swap.otherPiece, s.position[sq("a1")])

        picture.repaint(events: [], effects: s.lastEffects, turnsTaken: s.turnsTaken)
        XCTAssertEqual(picture, BoardPicture(s))
    }

    func testSavedStateWithoutTheFieldDecodes() throws {
        var s = try makeState(engine: e)
        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as! [String: Any]
        XCTAssertNil(plain["effects"], "a state without effects is saved as before")

        s.report(.extraMove, owner: .white)
        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(MatchState.self, from: data), s)
        var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertNotNil(json.removeValue(forKey: "effects"))
        let old = try JSONDecoder().decode(MatchState.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.lastEffects, [])
    }

    func testReplayAndSameSeedGiveTheSameLists() throws {
        let engine = ChessEngine(catalog: TestAugments.fuzzCatalog())
        func lists(_ seed: UInt64) throws -> [[GameEffect]] {
            let played = RandomGame.play(engine: engine, seed: seed, maxPlies: 120).state
            XCTAssertEqual(try engine.replay(config: played.config, log: played.log), played)
            var s = try engine.newMatch(played.config)
            var out: [[GameEffect]] = []
            for entry in played.log {
                switch entry {
                case .action(let c, let a, let ms): try engine.apply(a, by: c, elapsedMs: ms, to: &s)
                case .timeout(let c): XCTAssertTrue(engine.timeout(c, state: &s))
                }
                out.append(s.lastEffects)
            }
            return out
        }
        for seed: UInt64 in 1...8 {
            let first = try lists(seed)
            XCTAssertEqual(try lists(seed), first)
            XCTAssertFalse(first.allSatisfy(\.isEmpty))
        }
    }

    func testOnlySixfoldHasProgressAndEffectsReachBothViewers() throws {
        var s = try makeState(engine: e, white: [SixfoldCheck.id, TwinStep.id])
        s.updateAugment(SixfoldCheck.id, owner: .white) { $0.counters[SixfoldCheck.counterKey] = 3 }
        s.report(.extraMove, owner: .white)
        for viewer in PlayerColor.allCases {
            let view = e.projection(s, viewer: viewer)
            XCTAssertEqual(view.players[0].pills.map(\.progress), [HUDProgress(value: 3, goal: 6), nil])
            XCTAssertEqual(view.effects, s.lastEffects)
        }
    }
}
