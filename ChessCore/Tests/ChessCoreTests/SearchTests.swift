import ChessCoreTestSupport
import XCTest

@testable import ChessCore

private let e = ChessEngine()
private let rules3 = RuleConfig.forRules(3)!

/// The short cuts for searches under rules 3, each against the plain way.
final class SearchTests: XCTestCase {
    /// `applying` without what a search leaves out: the log and the clocks.
    private func plainResult(_ action: Action, by color: PlayerColor, in s: MatchState) throws -> MatchState {
        var after = try e.applying(action, by: color, to: s)
        after.log = s.log
        for c in PlayerColor.allCases { after[player: c].clockMs = s[player: c].clockMs }
        return after
    }

    private func assertShortCutsAgree(_ s: MatchState, _ note: String, reasons: inout [String: Int]) throws {
        let color = s.sideToMove
        let legal = e.legalActions(s, for: color, includingOptionalMultiMoves: false)
        XCTAssertEqual(e.hasLegalAction(s, for: color), !legal.isEmpty, note)

        var judged: [Action] = []
        for action in e.candidateActions(s, for: color) {
            let result = e.resultOfCandidate(action, by: color, in: s)
            XCTAssertEqual(result != nil, e.isLegalTurn(action, by: color, in: s), "\(note) \(action)")
            if result != nil { judged.append(action) }
        }
        XCTAssertEqual(judged, legal, note)

        // A double turn can have a thousand pairs: a spread of them is enough.
        for i in stride(from: 0, to: legal.count, by: max(1, legal.count / 40)) {
            let plain = try plainResult(legal[i], by: color, in: s)
            XCTAssertEqual(e.resultOfCandidate(legal[i], by: color, in: s), plain, "\(note) \(legal[i])")
            if let reason = plain.outcome?.reason { reasons["\(reason)", default: 0] += 1 }

            var quick = try XCTUnwrap(e.resultOfCandidate(legal[i], by: color, in: s, testingRepetition: false))
            if plain.outcome?.reason != .threefoldRepetition { XCTAssertEqual(quick.phase, plain.phase, note) }
            quick.positionHistory = plain.positionHistory
            quick.phase = plain.phase
            XCTAssertEqual(quick, plain, "\(note) \(legal[i])")
        }
    }

    /// 30 matches with random cards, or 200 with ALL_RANDOM_MATCHES=1; every sixth turn and the last
    /// turns of each are looked at.
    func testShortCutsAgreeWithThePlainWayInRandomMatches() throws {
        let games = ProcessInfo.processInfo.environment["ALL_RANDOM_MATCHES"] == "1" ? 200 : 30
        var reasons: [String: Int] = [:]
        var owned = Set<AugmentID>()
        var positions = 0
        for seed in 0..<games {
            let played = RandomGame.play(
                engine: e, seed: 95_000 + UInt64(seed), maxPlies: 160, checkInvariants: false, rules: rules3).state
            var s = try e.newMatch(played.config)
            for entry in played.log {
                if s.phase == .play, (s.turnsTaken + seed) % 6 == 0 || s.turnsTaken + 3 > played.turnsTaken {
                    positions += 1
                    for c in PlayerColor.allCases { owned.formUnion(s[player: c].augments.map(\.id)) }
                    try assertShortCutsAgree(s, "seed \(seed) turn \(s.turnsTaken)", reasons: &reasons)
                }
                switch entry {
                case .action(let c, let action, let ms): try e.apply(action, by: c, elapsedMs: ms, to: &s)
                case .timeout(let c): e.timeout(c, state: &s)
                }
            }
        }
        print("rules 3 search: \(positions) positions, \(reasons.sorted { $0.key < $1.key })")
        XCTAssertEqual(owned, Set(e.catalog.ids))
        XCTAssertGreaterThan(reasons["checkmate"] ?? 0, 0)
    }

    func testShortCutsAgreeAtMateStalemateAndDraws() throws {
        var reasons: [String: Int] = [:]
        for fen in [
            "6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1", "7k/8/6K1/8/8/8/8/5Q2 w - - 0 1", "4r1k1/8/8/8/8/8/8/R3K2R w KQ - 0 1",
            "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1", "4k3/8/8/8/8/8/3r4/4K3 w - - 0 1", "4r1k1/8/8/8/8/8/4N3/4K3 w - - 0 1",
            "8/8/8/K2pP2r/8/8/8/7k w - d6 0 1", "4k3/8/8/8/8/8/8/R3K3 w Q - 99 90", Position.kiwipeteFEN,
        ] {
            for cards in [[], [QuickCastling.id], [VanguardSwap.id, AscendedMonarch.id], [TwinStep.id]] {
                let s = try makeState(fen, rules: rules3, white: cards)
                try assertShortCutsAgree(s, "\(fen) \(cards)", reasons: &reasons)
            }
        }
        for reason in ["checkmate", "stalemate", "insufficientMaterial", "fiftyMoveRule"] {
            XCTAssertGreaterThan(reasons[reason] ?? 0, 0, reason)
        }
    }

    func testTheThirdOccurrenceIsSeenUnlessLeftOut() throws {
        var s = try makeState("4k2r/8/8/8/8/8/8/R3K3 w - - 0 1", rules: rules3)
        for uci in ["a1a2", "h8h7", "a2a1", "h7h8", "a1a2", "h8h7", "a2a1"] { play(e, &s, uci) }
        let back = try XCTUnwrap(e.candidateActions(s, for: .black).first {
            if case .move(let m) = $0 { return m.uci == "h7h8" } else { return false }
        })
        XCTAssertEqual(e.resultOfCandidate(back, by: .black, in: s)?.outcome?.reason, .threefoldRepetition)
        XCTAssertEqual(e.resultOfCandidate(back, by: .black, in: s, testingRepetition: false)?.phase, .play)
    }

    /// Under rules 2 the list is the legal one, so a caller that forgets the switch is still right.
    func testOlderRulesListLegalActions() throws {
        let s = try makeState("4r1k1/8/8/8/8/8/8/R3K2R w KQ - 0 1", white: [VanguardSwap.id])
        XCTAssertEqual(e.candidateActions(s, for: .white),
                       e.legalActions(s, for: .white, includingOptionalMultiMoves: false))
    }
}
