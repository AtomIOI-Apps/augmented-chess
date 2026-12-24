import ChessCore
import ChessCoreTestSupport
import XCTest

private let engine = ChessEngine()

private func armed(
    _ fen: String = Position.startFEN, white: [AugmentID] = [], black: [AugmentID] = [], rules: RuleConfig = RuleConfig()
) throws -> MatchState {
    var s = try makeState(fen, rules: rules, white: [TwinStep.id] + white, black: black)
    s.updateAugment(TwinStep.id, owner: .white) { $0.usesRemaining = 1 }
    return s
}

private func pairs(_ s: MatchState, _ e: ChessEngine = engine) -> [MultiMove] {
    e.legalActions(s, for: s.sideToMove).compactMap { if case .multiMove(let mm) = $0 { mm } else { nil } }
}

private func pair(_ s: MatchState, _ a: String, _ b: String) -> MultiMove? {
    pairs(s).first { $0.steps.map(\.uci) == [a, b] }
}

final class TwinStepTests: XCTestCase {
    func testAcquireGrantsOneUseAndPairResolvesInOrder() throws {
        var s = try makeState("4k3/8/8/8/8/4P3/3P4/4K3 w - - 0 1", white: [TwinStep.id])
        var rng = DeterministicRNG(seed: s.config.seed, purpose: .augmentAcquire, 0)
        let card = try XCTUnwrap(engine.catalog.behavior(TwinStep.id))
        card.onAcquire(owner: .white, state: &s, rng: &rng)
        XCTAssertEqual(s.owned(TwinStep.id, by: .white)?.usesRemaining, 1)
        XCTAssertEqual(card.hudCounter(owner: .white, state: s), "Ready")
        // The e-Pawn advances first, then the d-Pawn.
        let turn = try XCTUnwrap(pair(s, "e3e4", "d2d3"))
        try engine.apply(.multiMove(turn), by: .white, to: &s)
        XCTAssertEqual(s.position[sq("e4")]?.kind, .pawn)
        XCTAssertEqual(s.position[sq("d3")]?.kind, .pawn)
        XCTAssertEqual(s.lastEvents.map(\.move.uci), ["e3e4", "d2d3"])
        XCTAssertEqual(s.sideToMove, .black)
        XCTAssertEqual(s.turnsTaken, 1)
        XCTAssertEqual(card.hudCounter(owner: .white, state: s), "Used")
        play(engine, &s, "e8d8")
        XCTAssertTrue(pairs(s).isEmpty)
        XCTAssertTrue(engine.optionalMultiMoves(s, for: .white).isEmpty)
    }

    func testNeitherStepCapturesTheKing() throws {
        let s = try armed("8/8/8/8/8/3k1k2/4P2P/4K3 w - - 0 1")
        XCTAssertNotNil(engine.resolveMove(s, from: sq("e2"), to: sq("d3")))
        XCTAssertFalse(pairs(s).isEmpty)
        XCTAssertFalse(pairs(s).contains { $0.steps.contains { $0.to == sq("d3") || $0.to == sq("f3") } })
        let forged = MultiMove(
            source: TwinStep.id,
            steps: [Move(from: sq("h2"), to: sq("h3")), Move(from: sq("e2"), to: sq("d3"))])
        XCTAssertThrowsError(try engine.applying(.multiMove(forged), by: .white, to: s))
    }

    func testSamePawnCannotMoveTwice() throws {
        let s = try armed()
        for turn in pairs(s) { XCTAssertNotEqual(turn.steps[0].to, turn.steps[1].from) }
        let twice = MultiMove(
            source: TwinStep.id, steps: [Move(from: sq("e2"), to: sq("e3")), Move(from: sq("e3"), to: sq("e4"))])
        XCTAssertThrowsError(try engine.applying(.multiMove(twice), by: .white, to: s))
    }

    func testOwnEnPassantIsImpossible() throws {
        let s = try armed("4k3/8/8/8/8/8/3PP3/4K3 w - - 0 1")
        XCTAssertTrue(pairs(s).contains { $0.steps.first?.uci == "e2e4" })
        XCTAssertFalse(pairs(s).contains { $0.steps.map(\.uci) == ["e2e4", "d2e3"] })
        let forged = MultiMove(
            source: TwinStep.id,
            steps: [
                Move(from: sq("e2"), to: sq("e4"), flag: .doublePush),
                Move(from: sq("d2"), to: sq("e3"), flag: .enPassant),
            ])
        XCTAssertThrowsError(try engine.applying(.multiMove(forged), by: .white, to: s))
    }

    func testEnemyEnPassantWorksAsTheFirstStep() throws {
        var s = try armed("4k3/3p4/8/4P3/8/8/P7/4K3 w - - 0 1")
        s.position.sideToMove = .black
        play(engine, &s, "d7d5")
        let turn = try XCTUnwrap(pair(s, "e5d6", "a2a3"))
        // Like any other move, the first step ends the right to capture en passant.
        XCTAssertNil(pair(s, "a2a3", "e5d6"))
        try engine.apply(.multiMove(turn), by: .white, to: &s)
        XCTAssertNil(s.position[sq("d5")])
        XCTAssertEqual(s.position[sq("d6")]?.color, .white)
    }

    func testPairsWithSidestepAndForwardMarch() throws {
        var side = try armed(white: [Sidestep.id])
        play(engine, &side, "e2e4")
        play(engine, &side, "a7a6")
        let turn = try XCTUnwrap(pair(side, "e4d4", "e2e3") ?? pair(side, "e4d4", "h2h3"))
        try engine.apply(.multiMove(turn), by: .white, to: &side)
        XCTAssertEqual(side.position[sq("d4")]?.kind, .pawn)

        var march = try armed("4k3/8/8/8/4p3/4P3/7P/4K3 w - - 0 1", white: [ForwardMarch.id])
        let capture = try XCTUnwrap(pair(march, "e3e4", "h2h3"))
        try engine.apply(.multiMove(capture), by: .white, to: &march)
        XCTAssertEqual(march.position[sq("e4")]?.color, .white)
        XCTAssertEqual(march[player: .white].captured.count, 1)
    }

    func testReplayIsIdentical() throws {
        var replayed = 0
        for seed in UInt64(1)...200 where replayed < 3 {
            var s = try engine.newMatch(MatchConfig(seed: MatchSeed(seed)))
            var used = false
            for _ in 0..<80 where !s.isOver && !used {
                let actor = try XCTUnwrap(engine.actors(s).first)
                let actions = engine.legalActions(s, for: actor)
                var choice = actions[Int(seed) % actions.count]
                if let draft = s.draft {
                    if let slot = draft[actor].offers.firstIndex(where: { $0.current == TwinStep.id }) {
                        choice = .draftPick(slot: slot)
                    }
                } else if let twin = pairs(s).first {
                    choice = .multiMove(twin)
                    used = true
                }
                try engine.apply(choice, by: actor, to: &s)
            }
            guard used else { continue }
            XCTAssertEqual(try engine.replay(config: s.config, log: s.log), s)
            replayed += 1
        }
        XCTAssertEqual(replayed, 3)
    }
}

/// A test-only grant that must be taken: two moves by any two pieces (or one piece twice).
private struct MustMoveTwice: AugmentBehavior {
    static let id: AugmentID = "test.mustMoveTwice"
    var distinct = true
    var kinds: Set<PieceKind>? = nil
    var definition = AugmentDefinition(
        id: MustMoveTwice.id, name: "Must Move Twice", tier: .silver, archetype: .tempoEconomy, summary: "TEST")

    func multiMoveGrants(owner: PlayerColor, state: MatchState) -> [MultiMoveGrant] {
        [MultiMoveGrant(
            source: Self.id, steps: 2, pieceKinds: kinds, distinctPieces: distinct,
            kingCaptureAllowed: [false, true], mandatory: true)]
    }
}

final class ActionValidatorTests: XCTestCase {
    /// `apply` checks one action without listing them all; it must agree with the full list.
    func testValidatorAgreesWithTheFullListOnRandomPositions() throws {
        let cards: [AugmentID] = [
            Sidestep.id, ForwardMarch.id, QuickCastling.id, Crossover.id, Reinforcements.id, MustMoveTwice.id,
        ]
        var positions = 0, accepted = 0, rejected = 0, blockedPositions = 0
        for seed in UInt64(1)...120 {
            var rng = DeterministicRNG(seed: MatchSeed(seed), purpose: .simulation)
            // Every third game has the mandatory grant, restricted to Knights half the time.
            var must = MustMoveTwice()
            must.kinds = rng.nextInt(below: 2) == 0 ? [.knight] : nil
            let e = ChessEngine(catalog: AugmentCatalog.standard.adding([must]))
            var rules = RuleConfig()
            rules.enforceCheckLegality = seed % 4 == 0
            var s = try makeState(engine: e, rules: rules)
            for color in PlayerColor.allCases {
                var own: [AugmentID] = [TwinStep.id]
                own.append(cards[rng.nextInt(below: cards.count - 1)])
                if color == .white, seed % 3 == 0 { own.append(MustMoveTwice.id) }
                s[player: color].augments = own.map { OwnedAugment(id: $0, stage: 0) }
                s.updateAugment(TwinStep.id, owner: color) { $0.usesRemaining = 1 }
            }
            let plies = rng.nextInt(below: 50)
            for _ in 0..<plies where !s.isOver {
                let actions = e.legalActions(s, for: s.sideToMove, includingOptionalMultiMoves: false)
                guard let a = rng.pick(actions) else { break }
                try e.apply(a, by: s.sideToMove, to: &s)
            }
            guard !s.isOver, s.phase == .play else { continue }
            if seed % 5 == 0 { s.kingCaptureBanTurns = 1 }
            positions += 1

            let color = s.sideToMove
            let legal = e.legalActions(s, for: color)
            let legalSet = Set(legal)
            let singles = e.legalMoves(s, for: color)
            let multis = legal.compactMap { if case .multiMove(let mm) = $0 { mm } else { nil } }
            if !multis.isEmpty, multis.first?.source == MustMoveTwice.id { blockedPositions += 1 }

            var candidates: [Action] = (0..<12).compactMap { _ in rng.pick(legal) }
            candidates += (0..<8).compactMap { _ in rng.pick(singles).map(Action.move) }
            for _ in 0..<12 {
                if let m = rng.pick(singles) { candidates.append(.move(corrupt(m, &rng))) }
            }
            for _ in 0..<12 {
                guard let a = rng.pick(singles), let b = rng.pick(singles) else { continue }
                let source = [TwinStep.id, MustMoveTwice.id, Sidestep.id][rng.nextInt(below: 3)]
                candidates.append(.multiMove(MultiMove(source: source, steps: [a, b])))
            }
            for _ in 0..<20 {
                guard var mm = rng.pick(multis) else { break }
                switch rng.nextInt(below: 6) {
                case 0: mm.steps.reverse()
                case 1: mm.steps.removeLast()
                case 2: mm.steps.append(mm.steps[0])
                case 3: mm.source = mm.source == TwinStep.id ? MustMoveTwice.id : TwinStep.id
                case 4: mm.steps = []
                default:
                    let i = rng.nextInt(below: mm.steps.count)
                    mm.steps[i] = corrupt(mm.steps[i], &rng)
                }
                candidates.append(.multiMove(mm))
            }
            for action in candidates {
                let applied = (try? e.applying(action, by: color, to: s)) != nil
                XCTAssertEqual(applied, legalSet.contains(action), "seed \(seed) \(action)\n\(s.position.fen)")
                if applied { accepted += 1 } else { rejected += 1 }
            }
        }
        XCTAssertGreaterThan(positions, 80)
        XCTAssertGreaterThan(accepted, 1_000)
        XCTAssertGreaterThan(rejected, 1_000)
        XCTAssertGreaterThan(blockedPositions, 5)
    }

    private func corrupt(_ move: Move, _ rng: inout DeterministicRNG) -> Move {
        var m = move
        switch rng.nextInt(below: 6) {
        case 0: m.from = Square(index: rng.nextInt(below: 64))
        case 1: m.to = Square(index: rng.nextInt(below: 64))
        case 2: m.promotion = m.promotion == nil ? .queen : nil
        case 3: m.flag = m.flag == .normal ? .enPassant : .normal
        case 4: m.motion = m.motion == .step ? .jump : .step
        default: m.origin = m.origin == .classic ? .augment(TwinStep.id) : .classic
        }
        return m
    }
}
