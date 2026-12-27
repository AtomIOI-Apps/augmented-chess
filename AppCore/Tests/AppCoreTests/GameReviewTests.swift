import XCTest
import ChessCore
import ChessCoreTestSupport
@testable import AppCore

func makeRecord(_ reason: EndReason, result: MatchResult = .draw, white: Bool = true) -> MatchRecord {
    MatchRecord(date: Date(timeIntervalSince1970: 1_000_000), mode: .duel, opponentName: "Morgan", opponentBotID: nil,
                playedWhite: white, result: result, ratingBefore: nil, ratingAfter: nil, turns: 1, durationSeconds: 1,
                endReason: reason, timeControl: .untimed, playerAugments: [], opponentAugments: [], stageTiers: [])
}

private func makeReview(_ config: MatchConfig, _ log: [LogEntry], setup: MatchSetup = makeSetup(mode: .duel), rules: Int = rulesVersion,
                    record: MatchRecord = makeRecord(.moveLimit)) throws -> ReviewGame {
    try ReviewGame(ArchivedGame(rulesNumber: rules, setup: StoredSetup(setup), online: nil, config: config, log: log), record: record)
}

/// Runs the waits by hand.
@MainActor
private final class Clock {
    var waits: [(ms: Int, run: @MainActor () -> Void)] = []
    func wait(_ ms: Int, _ then: @escaping @MainActor () -> Void) { waits.append((ms, then)) }
    func fire() { waits.removeFirst().run() }
}

@MainActor
final class GameReviewTests: XCTestCase {
    private let engine = ChessEngine(catalog: AugmentCatalog.forRules(rulesVersion)!)

    /// The seeds of `SavedMatchTests`, which cover every card.
    private func games(_ seeds: ClosedRange<UInt64> = 21...40) -> [MatchState] {
        seeds.map { seed in
            RandomGame.play(engine: engine, seed: seed, maxPlies: 60, checkInvariants: false,
                            rules: seed % 2 == 0 ? .current : nil).state
        }
    }

    private func apply(_ entry: LogEntry, to state: inout MatchState) throws {
        switch entry {
        case .action(let color, let action, let ms): try engine.apply(action, by: color, elapsedMs: ms, to: &state)
        case .timeout(let color): XCTAssertTrue(engine.timeout(color, state: &state))
        }
    }

    // MARK: Steps

    func testEveryStepIsTheGameAtThatPoint() throws {
        var kinds: [ReviewGame.Step.Kind: Int] = [:]
        var swaps = 0
        for game in games() {
            let review = try makeReview(game.config, game.log)
            XCTAssertFalse(review.isCut)
            var states = [try engine.newMatch(game.config)]
            var turns = 0
            for entry in game.log {
                var state = states.last!
                try apply(entry, to: &state)
                if case .action(_, let action, _) = entry, !action.isDraftAction, state.outcome?.reason.isFlagFall != true { turns += 1 }
                states.append(state)
            }
            for step in review.steps {
                kinds[step.kind, default: 0] += 1
                XCTAssertEqual(review.state(at: step.id), states[step.logCount])
                XCTAssertFalse(step.text.text.isEmpty)
                XCTAssertFalse(step.text.spoken.isEmpty)
                guard step.kind == .ability else { continue }
                let view = engine.boardProjection(review.state(at: step.id), viewer: .white)
                XCTAssertEqual(view.squares.filter { $0.overlays.contains(.lastMoveFrom) }.count, 1)
                XCTAssertEqual(view.squares.filter { $0.overlays.contains(.lastMoveTo) }.count, 1)
                swaps += 1
            }
            XCTAssertEqual(review.steps.map(\.id), Array(review.steps.indices))
            XCTAssertEqual(review.steps.first?.kind, .start)
            XCTAssertEqual(review.steps.last?.kind, .end)
            XCTAssertEqual(review.state(at: review.steps.count - 1), game)
            XCTAssertEqual(review.steps.filter { [.move, .pair, .ability].contains($0.kind) }.count, turns)
            XCTAssertEqual(review.steps.filter { $0.kind == .draft }.count, game.draftHistory.count)
        }
        XCTAssertGreaterThan(kinds[.draft] ?? 0, 20)
        XCTAssertGreaterThan(kinds[.pair] ?? 0, 0)
        XCTAssertGreaterThan(swaps, 0)
    }

    func testBackForwardAndJumpsShowTheSameBoards() throws {
        var dice = DeterministicRNG(seed: MatchSeed(5), purpose: .simulation)
        for game in games(21...26) {
            let steps = try makeReview(game.config, game.log)
            let forward = GameReview(steps), backward = GameReview(steps), jumping = GameReview(steps)
            forward.first()
            var boards = [forward.projection]
            while !forward.isAtEnd {
                forward.forward()
                boards.append(forward.projection)
            }
            XCTAssertEqual(boards.count, steps.steps.count)
            while true {
                XCTAssertEqual(backward.projection, boards[backward.index])
                if backward.isAtStart { break }
                backward.back()
            }
            for _ in 0..<40 {
                jumping.go(to: dice.nextInt(below: steps.steps.count))
                XCTAssertEqual(jumping.projection, boards[jumping.index])
            }
        }
    }

    func testAFlagFallIsNoMove() throws {
        let config = MatchConfig(seed: MatchSeed(1), rules: .current, clock: ClockConfig(initialMs: 60_000, incrementMs: 0),
                                 draft: .none)
        var played = try engine.newMatch(config)
        try engine.apply(.move(move(played, "e2", "e4")), by: .white, elapsedMs: 10, to: &played)
        // By the action that came too late, and reported by the host.
        var late = played, reported = played
        try engine.apply(.move(move(played, "e7", "e5")), by: .black, elapsedMs: 70_000, to: &late)
        XCTAssertTrue(engine.timeout(.black, state: &reported))
        for state in [late, reported] {
            XCTAssertEqual(state.log.count, 2)
            let review = try makeReview(config, state.log, record: makeRecord(.timeout, result: .win))
            XCTAssertEqual(review.steps.map(\.text.text), ["Start", "e4", "Time ran out"])
            XCTAssertEqual(review.state(at: 2), state)
        }
    }

    func testAMoveThatOpensADraftIsAStepOfItsOwn() throws {
        var found = 0
        for game in games(21...26) {
            let steps = try makeReview(game.config, game.log)
            let review = GameReview(steps)
            for step in steps.steps.dropLast() where steps.steps[step.id + 1].kind == .draft && step.kind != .start {
                found += 1
                XCTAssertNotNil(step.mover)
                review.go(to: step.id)
                XCTAssertNotNil(review.projection.draft, "the effects need it")
                review.forward()
                XCTAssertNil(review.projection.draft)
            }
        }
        XCTAssertGreaterThan(found, 5)
    }

    func testAGameThatEndedInADraft() throws {
        let game = games(22...22)[0]
        let first = try XCTUnwrap(game.log.firstIndex { if case .action(_, .draftPick, _) = $0 { true } else { false } })
        let review = try makeReview(game.config, Array(game.log[...first]), record: makeRecord(.resignation, result: .loss))
        XCTAssertFalse(review.steps.contains { $0.kind == .draft })
        XCTAssertEqual(review.steps.last?.text.text, "White resigned")
        XCTAssertFalse(review.isCut)
        // Nothing was played.
        let none = try makeReview(game.config, [], record: makeRecord(.abandoned, result: .win))
        XCTAssertEqual(none.steps.map(\.kind), [.start, .end])
    }

    func testALogThatFailsMidwayIsCutThere() throws {
        let game = games(22...22)[0]
        let half = Array(game.log.prefix(game.log.count / 2))
        let whole = try makeReview(game.config, half)
        for wrong in [LogEntry.action(.white, .move(Move(from: .named("a1"), to: .named("h8"))), elapsedMs: 0),
                      .action(.black, .draftPick(slot: 77), elapsedMs: 0)] {
            let cut = try makeReview(game.config, half + [wrong] + game.log.dropFirst(half.count))
            XCTAssertTrue(cut.isCut)
            XCTAssertEqual(cut.steps.map(\.text), whole.steps.dropLast().map(\.text))
            XCTAssertNotEqual(cut.steps.last?.kind, .end)
            XCTAssertTrue(GameReview(cut).isAtEnd)
        }
    }

    /// Judging only the rivals of a move must give the texts that listing every legal turn gives.
    func testTheTextsAreThoseOfTheFullListOfLegalTurns() throws {
        var withRivals = [false: 0, true: 0]
        for game in games() {
            let review = try makeReview(game.config, game.log)
            var state = try engine.newMatch(game.config)
            var texts: [MoveText] = []
            for entry in game.log {
                let before = state
                try apply(entry, to: &state)
                guard case .action(let mover, let action, _) = entry, !action.isDraftAction,
                      state.outcome?.reason.isFlagFall != true else { continue }
                texts.append(MoveNotation.turn(action, by: mover, before: before, after: state, isMate: false,
                                               engine: engine) { others, step in
                    let steps = action.steps
                    let isPair = if case .multiMove = action { true } else { false }
                    let origins = engine.legalActions(before, for: mover, includingOptionalMultiMoves: isPair)
                        .filter { other in
                            switch (action, other) {
                            case (.move, .move): true
                            case (.multiMove(let played), .multiMove(let multi)): multi.source == played.source
                            default: false
                            }
                        }
                        .map(\.steps)
                        .filter { $0.count > step && $0.prefix(step) == steps.prefix(step) && $0[step].to == steps[step].to }
                        .map { $0[step].from }
                    let found = others.filter(origins.contains)
                    if !found.isEmpty { withRivals[isPair, default: 0] += 1 }
                    return found
                })
            }
            XCTAssertEqual(review.steps.filter { [.move, .pair, .ability].contains($0.kind) }.map(\.text), texts)
        }
        XCTAssertGreaterThan(withRivals[false] ?? 0, 20)
        XCTAssertGreaterThan(withRivals[true] ?? 0, 0)
    }

    // MARK: What the board gets

    func testTheBatchesThroughARealTracker() throws {
        var dice = DeterministicRNG(seed: MatchSeed(9), purpose: .simulation)
        var picks = 0
        for game in games(21...30) {
            let steps = try makeReview(game.config, game.log)
            let review = GameReview(steps)
            var tracker = EffectTracker()
            func update() -> EffectUpdate { tracker.update(match: review.matchID, batch: review.batch, projection: review.projection) }
            XCTAssertEqual(update(), .adopt)
            review.first()
            XCTAssertEqual(update(), .adopt)
            for _ in 0..<150 {
                let before = review.batch
                if dice.nextInt(below: 4) == 0 {
                    let from = review.index
                    switch dice.nextInt(below: 3) {
                    case 0: review.back()
                    case 1: review.first()
                    default: review.go(to: dice.nextInt(below: steps.steps.count))
                    }
                    guard review.index != from else {
                        XCTAssertEqual(review.batch.sequence, before.sequence)
                        continue
                    }
                    XCTAssertEqual(review.batch.sequence, before.sequence + 2)
                    XCTAssertTrue(review.batch.events.isEmpty)
                    XCTAssertTrue(review.setsPosition)
                    XCTAssertEqual(update(), .adopt)
                } else if !review.isAtEnd {
                    review.forward()
                    XCTAssertFalse(review.setsPosition)
                    switch review.step.kind {
                    case .move, .pair:
                        XCTAssertEqual(review.batch.sequence, before.sequence + 1)
                        XCTAssertEqual(review.batch.events, review.game.state(at: review.index).lastEvents)
                        XCTAssertEqual(review.batch.mover, review.step.mover)
                        XCTAssertNotEqual(update(), .adopt)
                    case .ability:
                        XCTAssertEqual(review.batch.sequence, before.sequence + 1)
                        XCTAssertTrue(review.batch.events.isEmpty)
                        guard case .play = update() else { return XCTFail("the swap has an effect") }
                    case .draft:
                        XCTAssertEqual(review.batch, before)
                        if case .play(let cues) = update() {
                            picks += 1
                            XCTAssertFalse(cues.isEmpty)
                        }
                    case .start, .end:
                        XCTAssertEqual(review.batch, before)
                        _ = update()
                    }
                }
                XCTAssertEqual(update(), .none, "once")
            }
        }
        XCTAssertGreaterThan(picks, 10)
    }

    func testCommandsAtBothEnds() throws {
        let game = games(22...22)[0]
        let steps = try makeReview(game.config, game.log)
        let review = GameReview(steps)
        XCTAssertTrue(review.isAtEnd)
        let batch = review.batch
        review.forward()
        review.last()
        review.go(to: steps.steps.count)
        review.go(to: -1)
        XCTAssertTrue(review.isAtEnd)
        XCTAssertEqual(review.batch, batch)
        review.first()
        XCTAssertTrue(review.isAtStart)
        review.back()
        XCTAssertTrue(review.isAtStart)
        XCTAssertNotEqual(GameReview(steps).matchID, review.matchID)
    }

    func testTheSideAtTheBottom() throws {
        let config = MatchConfig(seed: MatchSeed(1), rules: .current)
        let shared = GameReview(try makeReview(config, []))
        XCTAssertEqual(shared.bottom, .white)
        shared.flip()
        XCTAssertEqual(shared.bottom, .black)
        XCTAssertEqual(shared.projection.viewer, .white, "only the board turns")
        let own = try makeReview(config, [], setup: makeSetup(white: false))
        XCTAssertEqual(GameReview(own).bottom, .black)
        XCTAssertEqual(own.playerName(for: .black), "Rowan")
        XCTAssertEqual(own.playerName(for: .white), testBot.name)
    }

    // MARK: Autoplay

    func testAutoplay() throws {
        let game = games(22...22)[0]
        let steps = try makeReview(game.config, game.log)
        let clock = Clock()
        let review = GameReview(steps, wait: clock.wait)
        review.togglePlay()
        XCTAssertTrue(review.isPlaying)
        XCTAssertTrue(review.isAtStart, "from the end it starts over")
        while review.isPlaying {
            let isLong = review.step.kind == .pair || review.step.kind == .draft
            XCTAssertEqual(clock.waits.map(\.ms), [isLong ? 2_400 : 1_400])
            let index = review.index
            clock.fire()
            XCTAssertEqual(review.index, index + 1)
        }
        XCTAssertTrue(review.isAtEnd)
        XCTAssertTrue(clock.waits.isEmpty)
    }

    func testEveryOtherCommandStopsAutoplay() throws {
        let game = games(22...22)[0]
        let steps = try makeReview(game.config, game.log)
        let commands: [(String, @MainActor (GameReview) -> Void)] = [
            ("first", { $0.first() }), ("back", { $0.back() }), ("forward", { $0.forward() }), ("last", { $0.last() }),
            ("tap", { $0.go(to: 4) }), ("flip", { $0.flip() }), ("pause", { $0.togglePlay() }), ("app left", { $0.stop() }),
        ]
        for (name, command) in commands {
            let clock = Clock()
            let review = GameReview(steps, wait: clock.wait)
            review.go(to: 2)
            review.togglePlay()
            XCTAssertEqual(review.index, 3, "it moves at once")
            command(review)
            XCTAssertFalse(review.isPlaying, name)
            let index = review.index
            // The wait that was running does nothing any more, also not to a new start.
            clock.fire()
            XCTAssertEqual(review.index, index, name)
        }
        let clock = Clock()
        let review = GameReview(steps, wait: clock.wait)
        review.first()
        review.togglePlay()
        review.togglePlay()
        review.togglePlay()
        XCTAssertEqual(review.index, 2)
        clock.fire()
        XCTAssertEqual(review.index, 2, "the wait of the first start")
        clock.fire()
        XCTAssertEqual(review.index, 3)
    }

    private func move(_ state: MatchState, _ from: String, _ to: String) -> Move {
        engine.legalMoves(state, for: state.sideToMove).first { $0.from == .named(from) && $0.to == .named(to) }!
    }
}
