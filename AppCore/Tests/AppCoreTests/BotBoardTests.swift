import ChessCore
import XCTest

@testable import AppCore

/// The bots' own board must follow the engine, which is the judge, in every rule and card.
final class BotBoardTests: XCTestCase {
    private struct Tally: Sendable {
        var positions = 0, turns = 0
        var cards: Set<AugmentID> = []
    }

    /// What the two boards must agree on. The bot does not know which squares crack next.
    private static func comparable(_ board: BotBoard, crack: BotBoard) -> BotBoard {
        var out = board
        out.crack = crack.crack
        out.sixfoldWon = false
        return out
    }

    private static func follow(seed: UInt64, stride: Int) throws -> Tally {
        let engine = ChessEngine()
        let style = DraftStyle.allCases[Int(seed) % DraftStyle.allCases.count]
        var config = makeConfig(makeSetup(style: style), drafts: true, maxPlies: 140, rules: 3)
        config.seed = MatchSeed(seed)
        var state = try engine.newMatch(config)
        var random = DeterministicRNG(seed: MatchSeed(seed ^ 0xB07), purpose: .simulation)
        var tally = Tally()
        let buffer = UnsafeMutablePointer<BotMove>.allocate(capacity: 512)
        defer { buffer.deallocate() }
        while !state.isOver {
            let color = try XCTUnwrap(engine.actors(state).first)
            let actions = engine.legalActions(state, for: color, includingOptionalMultiMoves: false)
            var all = actions
            if state.phase == .play, tally.positions % stride == 0 {
                let place = "seed \(seed) turn \(state.turnsTaken) \(state.position.fen) "
                    + "\(PlayerColor.allCases.map { state[player: $0].augments.map(\.id.rawValue) })"
                let board = BotBoard(state, engine: engine)
                // The same legal turns.
                var count = board.moves(into: buffer)
                count += board.swaps(into: buffer + count)
                let mine = Set((0..<count).filter { board.after(buffer[$0]) != nil }.map { buffer[$0].bits })
                let judged = Set(actions.map { action -> UInt32 in
                    switch action {
                    case .move(let move): BotMove(move).bits
                    case .ability(let swap):
                        BotMove(from: swap.squares[0].index, to: swap.squares[1].index, flag: BotMove.swapFlag).bits
                    default: 0
                    }
                })
                guard mine == judged else {
                    XCTFail("\(place): only the bot \(mine.subtracting(judged).map(name)), "
                        + "only the engine \(judged.subtracting(mine).map(name))")
                    return tally
                }
                let loud = board.moves(into: buffer, capturesOnly: true)
                XCTAssertTrue(Set((0..<loud).map { buffer[$0] }.filter { board.after($0) != nil }.map(\.bits)).isSubset(of: mine), place)

                // The same board after each, and after some of the turns of two moves.
                let pairs = engine.optionalMultiMoves(state, for: color)
                all += pairs.map { .multiMove($0) }
                let some = pairs.isEmpty ? [] : (0..<8).map { _ in Action.multiMove(pairs[random.nextInt(below: pairs.count)]) }
                for action in actions + some {
                    let after = try XCTUnwrap(engine.resultOfCandidate(action, by: color, in: state), place)
                    let next = try XCTUnwrap(board.after(action), "\(place) \(action)")
                    tally.turns += 1
                    if case .over(let outcome) = after.phase {
                        if outcome.reason == .augmentWin(SixfoldCheck.id) { XCTAssertTrue(next.sixfoldWon, place) }
                        continue
                    }
                    guard after.phase == .play else { continue }
                    let expected = BotBoard(after, engine: engine)
                    guard comparable(next, crack: expected) == expected else {
                        XCTFail("\(place) after \(action):\n\(next)\n\(expected)")
                        return tally
                    }
                    XCTAssertEqual(comparable(next, crack: expected).key, expected.key)
                }
            } else if state.phase == .play {
                all += engine.optionalMultiMoves(state, for: color, limit: 40).map { .multiMove($0) }
            }
            if state.phase == .play { tally.positions += 1 }
            try engine.apply(all[random.nextInt(below: all.count)], by: color, to: &state)
        }
        for color in PlayerColor.allCases { tally.cards.formUnion(state[player: color].augments.map(\.id)) }
        return tally
    }

    private static func name(_ bits: UInt32) -> String {
        let square = { (index: UInt32) in Square(index: Int(index & 63)).name }
        return square(bits) + square(bits >> 6) + "/\(bits >> 12)"
    }

    /// Random matches with drafted cards. BOT_FULL=1 plays many more and compares every turn.
    func testTheBoardFollowsTheEngine() async throws {
        let full = ProcessInfo.processInfo.environment["BOT_FULL"] == "1"
        let total = try await withThrowingTaskGroup(of: Tally.self) { group in
            for seed in UInt64(1)...(full ? 600 : 40) {
                group.addTask { try Self.follow(seed: seed, stride: full ? 1 : 9) }
            }
            return try await group.reduce(into: Tally()) {
                $0.positions += $1.positions
                $0.turns += $1.turns
                $0.cards.formUnion($1.cards)
            }
        }
        print("bot board: \(total.positions) positions, \(total.turns) turns compared, \(total.cards.count) cards")
        XCTAssertEqual(total.cards, Set(AugmentCatalog.standard.ids))
    }
}
