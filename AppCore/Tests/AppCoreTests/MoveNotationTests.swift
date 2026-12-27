import XCTest
import ChessCore
@testable import AppCore

final class MoveNotationTests: XCTestCase {
    private let engine = ChessEngine(catalog: AugmentCatalog.forRules(rulesVersion)!)

    private func state(_ fen: String?, cards: [AugmentID] = []) throws -> MatchState {
        var state = try engine.newMatch(MatchConfig(seed: MatchSeed(1), rules: .current, draft: .none, startFEN: fen))
        state[player: state.sideToMove].augments = cards.map { OwnedAugment(id: $0, stage: 0) }
        return state
    }

    private func write(_ before: MatchState, isMate: Bool = false, _ pick: (Action) -> Bool) throws -> MoveText {
        let mover = before.sideToMove
        let action = try XCTUnwrap(engine.legalActions(before, for: mover).first(where: pick))
        var after = before
        try engine.apply(action, by: mover, to: &after)
        return MoveNotation.turn(action, by: mover, before: before, after: after, isMate: isMate, engine: engine)
    }

    /// `path`: "e2e4", "e7e8q".
    private func write(_ before: MatchState, _ path: String, isMate: Bool = false) throws -> MoveText {
        try write(before, isMate: isMate) { if case .move(let move) = $0 { move.uci == path } else { false } }
    }

    private func check(_ fen: String?, _ path: String, _ text: String, _ spoken: String, line: UInt = #line) throws {
        let found = try write(state(fen), path)
        XCTAssertEqual(found.text, text, line: line)
        XCTAssertEqual(found.spoken, spoken, line: line)
        XCTAssertEqual(found.cards, [], line: line)
    }

    func testPlainMoves() throws {
        try check(nil, "e2e4", "e4", "Pawn to e4")
        try check(nil, "g1f3", "Nf3", "Knight to f3")
        try check(captureFEN, "e4d5", "exd5", "Pawn takes d5")
        try check("4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1", "e5d6", "exd6", "Pawn takes d6 en passant")
        try check("4k3/4p3/8/8/8/8/4Q3/4K3 w - - 0 1", "e2e7", "Qxe7+", "Queen takes e7, check")
        try check("7k/P7/8/8/8/8/8/K7 w - - 0 1", "a7a8r", "a8=R+", "Pawn to a8, promotes to Rook, check")
        try check("1n5k/P7/8/8/8/8/8/K7 w - - 0 1", "a7b8n", "axb8=N", "Pawn takes b8, promotes to Knight")
        try check("4k3/8/8/8/8/8/8/4K2R w K - 0 1", "e1g1", "O-O", "Castles kingside")
        try check("4k3/8/8/8/8/8/8/R3K3 w Q - 0 1", "e1c1", "O-O-O", "Castles queenside")
    }

    func testCheckmateComesFromTheEnd() throws {
        let mate = try write(state(mateFEN), "a1a8", isMate: true)
        XCTAssertEqual(mate.text, "Ra8#")
        XCTAssertEqual(mate.spoken, "Rook to a8, checkmate")
        XCTAssertEqual(try write(state(mateFEN), "a1a8").text, "Ra8+")
    }

    func testTwoLikePieces() throws {
        try check("4k3/8/8/8/8/5N2/8/1N2K3 w - - 0 1", "b1d2", "Nbd2", "Knight on b1 to d2")
        try check("4k3/8/8/8/4R3/8/8/K3R3 w - - 0 1", "e1e2", "R1e2+", "Rook on e1 to e2, check")
        // Three Queens: neither file nor rank is enough.
        try check("7k/8/8/8/Q6Q/8/8/K6Q w - - 0 1", "h4e4", "Qh4e4+", "Queen on h4 to e4, check")
        // The other Knight is pinned.
        try check("4r2k/8/8/8/8/8/4N3/1N2K3 w - - 0 1", "b1c3", "Nc3", "Knight to c3")
        // Two Pawns that take the same piece.
        try check("4k3/8/8/3p4/2P1P3/8/8/4K3 w - - 0 1", "c4d5", "cxd5", "Pawn on c4 takes d5")
    }

    func testAMoveByACard() throws {
        let fen = "4k3/8/8/4n3/4P3/8/8/4K3 w - - 0 1"
        let before = try state(fen, cards: [ForwardMarch.id])
        let plain = Set(engine.legalMoves(try state(fen), for: .white).map(\.uci))
        let found = try write(before) { action in
            guard case .move(let move) = action else { return false }
            return move.origin == .augment(ForwardMarch.id) && !plain.contains(move.uci)
        }
        XCTAssertEqual(found.text, "exe5")
        XCTAssertEqual(found.cards, [ForwardMarch.id])
        XCTAssertTrue(found.spoken.hasSuffix(", with Forward March"), found.spoken)
    }

    func testQuickCastling() throws {
        for (fen, text, spoken) in [("4k3/8/8/8/8/8/8/3K3R w - - 0 1", "O-O", "Castles kingside"),
                                    ("4k3/8/8/8/8/8/8/R4K2 w - - 0 1", "O-O-O", "Castles queenside")] {
            let found = try write(state(fen, cards: [QuickCastling.id])) {
                if case .move(let move) = $0 { move.flag == .quickCastle } else { false }
            }
            XCTAssertEqual(found.text.trimmingCharacters(in: ["+"]), text)
            XCTAssertTrue(found.spoken.hasPrefix(spoken), found.spoken)
            XCTAssertEqual(found.cards, [QuickCastling.id])
        }
    }

    func testAShieldBlocks() throws {
        var before = try state("4k3/8/8/4n3/8/8/8/K3R3 w - - 0 1")
        before.updateStatus(try XCTUnwrap(before.position[.named("e5")]).id) { $0.shield = 1 }
        let found = try write(before, "e1e5")
        XCTAssertEqual(found.text, "Rxe5 blocked")
        XCTAssertEqual(found.spoken, "Rook takes e5, blocked by a shield")
        // A Pawn thrown back from the last row is not promoted.
        before = try state("1n5k/P7/8/8/8/8/8/K7 w - - 0 1")
        before.updateStatus(try XCTUnwrap(before.position[.named("b8")]).id) { $0.shield = 1 }
        XCTAssertEqual(try write(before, "a7b8q").text, "axb8 blocked")
    }

    func testAPair() throws {
        var before = try state(nil, cards: [TwinStep.id])
        before.updateAugment(TwinStep.id, owner: .white) { $0.usesRemaining = 1 }
        let found = try write(before) {
            if case .multiMove(let multi) = $0 { multi.steps.map(\.uci) == ["e2e4", "d2d4"] } else { false }
        }
        XCTAssertEqual(found.text, "e4 · d4")
        XCTAssertEqual(found.spoken, "Pawn to e4, then Pawn to d4, with Twin Step")
        XCTAssertEqual(found.cards, [TwinStep.id])
    }

    func testASwap() throws {
        let found = try write(state(nil, cards: [VanguardSwap.id])) {
            if case .ability(let ability) = $0 { ability.squares == [.named("b1"), .named("c1")] } else { false }
        }
        XCTAssertEqual(found.text, "Swap b1–c1")
        XCTAssertEqual(found.spoken, "Vanguard Swap, b1 and c1")
        XCTAssertEqual(found.cards, [VanguardSwap.id])
    }

    /// `DraftRecord` has no public initializer.
    private func draftRecord(_ picks: [AugmentID?]) throws -> DraftRecord {
        struct Fields: Encodable {
            var stage = 0, tier = AugmentTier.silver, afterTurns = 0
            var picks: [AugmentID?]
        }
        return try JSONDecoder().decode(DraftRecord.self, from: JSONEncoder().encode(Fields(picks: picks)))
    }

    func testDrafts() throws {
        let draft = try draftRecord([ForwardMarch.id, FlankGuard.id])
        let white = MoveNotation.draft(draft, names: ["You", "Elena"], first: .white, engine: engine)
        XCTAssertEqual(white.text, "Draft · You: Forward March · Elena: Flank Guard")
        XCTAssertEqual(white.spoken, "Draft. You, Forward March. Elena, Flank Guard")
        let none = try draftRecord([nil, FlankGuard.id])
        XCTAssertEqual(MoveNotation.draft(none, names: ["Elena", "You"], first: .black, engine: engine).text,
                       "Draft · You: Flank Guard · Elena: no card")
    }

    func testEveryEnd() {
        let texts: [EndReason: String] = [
            .kingCaptured: "King captured", .sixfoldCheck: "Sixfold Check", .timeout: "Time ran out",
            .resignation: "Black resigned", .drawAgreed: "Draw agreed", .stalemate: "Stalemate",
            .moveLimit: "Move limit reached", .checkmate: "Checkmate", .repetition: "Draw by repetition",
            .fiftyMoves: "Draw by the 50-move rule", .insufficientMaterial: "Draw, not enough pieces",
            .timeoutDraw: "Time ran out, draw", .abandoned: "Black left the game",
        ]
        for reason in EndReason.allCases {
            XCTAssertEqual(MoveNotation.end(makeRecord(reason, result: .win)).text, texts[reason], reason.rawValue)
        }
        for (result, white, loser) in [(MatchResult.win, false, "White"), (.loss, true, "White"), (.loss, false, "Black")] {
            XCTAssertEqual(MoveNotation.end(makeRecord(.resignation, result: result, white: white)).text, "\(loser) resigned")
        }
    }
}
