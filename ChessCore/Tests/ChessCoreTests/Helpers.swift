import ChessCore
import ChessCoreTestSupport
import XCTest

let sq = Square.named

/// Play-phase state from a FEN with no drafts/clock; optionally pre-owned augments.
func makeState(
    _ fen: String = Position.startFEN, engine: ChessEngine = ChessEngine(), rules: RuleConfig = RuleConfig(),
    white: [AugmentID] = [], black: [AugmentID] = [], clock: ClockConfig? = nil
) throws -> MatchState {
    var s = try engine.newMatch(MatchConfig(seed: MatchSeed(42), rules: rules, clock: clock, draft: .none, startFEN: fen))
    s[player: .white].augments = white.map { OwnedAugment(id: $0, stage: 0) }
    s[player: .black].augments = black.map { OwnedAugment(id: $0, stage: 0) }
    return s
}

/// Gives `color` a card as a draft would: adds it and runs `onAcquire` with a seeded generator.
func acquire(
    _ id: AugmentID, by color: PlayerColor, state: inout MatchState, engine: ChessEngine = ChessEngine(),
    seed: UInt64 = 1
) {
    state[player: color].augments.append(OwnedAugment(id: id, stage: 0))
    var rng = DeterministicRNG(seed: MatchSeed(seed), purpose: .augmentAcquire, color.rawValue, 0, id.stableHash)
    engine.catalog.behavior(id)?.onAcquire(owner: color, state: &state, rng: &rng)
}

func moves(_ e: ChessEngine, _ s: MatchState, from: String) -> [Move] {
    e.legalActions(s, for: s.sideToMove).compactMap {
        if case .move(let m) = $0, m.from == sq(from) { return m }
        return nil
    }
}

func play(_ e: ChessEngine, _ s: inout MatchState, _ uci: String, file: StaticString = #filePath, line: UInt = #line) {
    let from = sq(String(uci.prefix(2)))
    let to = sq(String(uci.dropFirst(2).prefix(2)))
    let promo = uci.count > 4 ? PieceKind(fenLetter: uci.last!) : nil
    guard let a = e.resolveMove(s, from: from, to: to, promotion: promo) else {
        XCTFail("move \(uci) not legal\n\(s.position.ascii)", file: file, line: line)
        return
    }
    XCTAssertNoThrow(try e.apply(a, by: s.sideToMove, to: &s), file: file, line: line)
}

func assertHealthy(_ e: ChessEngine, _ s: MatchState, file: StaticString = #filePath, line: UInt = #line) {
    let v = e.invariantViolations(s)
    XCTAssertTrue(v.isEmpty, "invariant violations: \(v)", file: file, line: line)
}

/// Draft catalog: standard augments + 6 no-op stubs per tier.
let draftEngine = ChessEngine(catalog: AugmentCatalog.standard.adding(TestAugments.fillers(perTier: 6)))
