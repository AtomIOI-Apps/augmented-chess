import XCTest
import ChessCore
import ChessCoreTestSupport
@testable import AppCore

/// A folder with the two files of one phone.
@MainActor
private struct Phone {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ac-\(UUID().uuidString)")
    var historyFile: URL { dir.appendingPathComponent("history.json") }
    var matchFile: URL { dir.appendingPathComponent("match.json") }

    init() throws { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }

    func launch() -> (history: AppStore, saved: SavedMatchStore) {
        let history = AppStore(fileURL: historyFile)
        return (history, SavedMatchStore(fileURL: matchFile, history: history))
    }

    var hasMatch: Bool { FileManager.default.fileExists(atPath: matchFile.path) }
    func remove() { try? FileManager.default.removeItem(at: dir) }
}

@MainActor
private func give(_ c: MatchController, _ id: AugmentID, to color: PlayerColor = .white) {
    c.state[player: color].augments = [OwnedAugment(id: id, stage: 0)]
    if id == DoubleTime.id { c.state.updateAugment(id, owner: color) { $0.counters[DoubleTime.turnsKey] = 4 } }
    if id == TwinStep.id { c.state.updateAugment(id, owner: color) { $0.usesRemaining = 1 } }
}

/// Through the file and back.
@MainActor
private func relaunched(_ c: MatchController, now: Date = Date()) throws -> MatchController {
    let data = try JSONEncoder().encode(c.savedMatch(now: now))
    return MatchController(saved: try JSONDecoder().decode(SavedMatch.self, from: data), settings: c.settings, now: now)
}

@MainActor
final class SavedMatchTests: XCTestCase {
    // MARK: Nothing is lost

    func testKilledAfterEveryLogEntry() throws {
        let phone = try Phone()
        defer { phone.remove() }
        let catalog = try XCTUnwrap(AugmentCatalog.forRules(rulesVersion))
        let engine = ChessEngine(catalog: catalog)
        var seen: Set<AugmentID> = []
        var inDraft = 0, afterReroll = 0
        for seed in 21...40 as ClosedRange<UInt64> {
            let game = RandomGame.play(engine: engine, seed: seed, maxPlies: 60, checkInvariants: false,
                                       rules: seed % 2 == 0 ? .current : nil).state
            game.players.forEach { seen.formUnion($0.augments.map(\.id)) }
            game.draftHistory.forEach { seen.formUnion($0.picks.compactMap { $0 }) }
            let setup = makeSetup(mode: .duel)
            var state = try engine.newMatch(game.config)
            for (index, entry) in game.log.enumerated() {
                try Self.apply(entry, engine, &state)
                var match = SavedMatch(rulesNumber: rulesVersion, setup: StoredSetup(setup), state: state)
                match.turnElapsedMs = index
                try JSONEncoder().encode(match).write(to: phone.matchFile, options: .atomic)
                if state.isOver { continue }
                guard case .ready(let loaded) = SavedMatchStore(fileURL: phone.matchFile, history: AppStore(fileURL: nil)).content
                else { return XCTFail("seed \(seed) entry \(index)") }
                XCTAssertEqual(loaded.state, state, "seed \(seed) entry \(index)")
                if state.draft != nil { inDraft += 1 }
                if case .action(_, .draftReroll, _) = entry { afterReroll += 1 }
                let restored = MatchController(saved: loaded, settings: settings())
                // The whole rest from every third entry; the first one from the others.
                var rest = restored.state
                let remaining = game.log[(index + 1)...]
                for next in index % 3 == 0 ? remaining : remaining.prefix(1) {
                    try Self.apply(next, restored.engine, &rest)
                }
                if index % 3 == 0 { XCTAssertEqual(rest, game, "seed \(seed) entry \(index)") }
            }
        }
        XCTAssertGreaterThan(inDraft, 20)
        XCTAssertGreaterThan(afterReroll, 5)
        XCTAssertEqual(seen, Set(catalog.ids), "every card was in a saved match")
    }

    private static func apply(_ entry: LogEntry, _ engine: ChessEngine, _ state: inout MatchState) throws {
        switch entry {
        case .action(let color, let action, let ms): try engine.apply(action, by: color, elapsedMs: ms, to: &state)
        case .timeout(let color): XCTAssertTrue(engine.timeout(color, state: &state))
        }
    }

    func testTheBotPlaysTheSameAfterARestart() throws {
        for seed in [3, 8, 21] as [UInt64] {
            let logs = try [false, true].map { restarts -> [LogEntry] in
                var setup = makeSetup(style: .classic, white: seed % 2 == 0, seed: seed)
                setup.opponent = BotRoster.lowest
                var c = MatchController(setup: setup, settings: settings())
                var human = DeterministicRNG(seed: MatchSeed(seed), purpose: .simulation)
                for _ in 0..<60 where !c.isFinished {
                    if c.needsBotAction {
                        if restarts { c = try relaunched(c) }
                        XCTAssertTrue(c.performBotActionIfNeeded())
                    } else {
                        let actions = c.engine.legalActions(c.state, for: c.setup.humanColor)
                        let action = try XCTUnwrap(human.pick(actions))
                        switch action {
                        case .draftPick(let slot): c.pickDraft(slot: slot)
                        case .draftReroll(let slot): c.rerollDraft(slot: slot)
                        default: c.commitHuman(action)
                        }
                    }
                }
                return c.state.log
            }
            XCTAssertGreaterThan(logs[0].count, 20)
            XCTAssertEqual(logs[0], logs[1], "seed \(seed)")
        }
    }

    func testTheRestoredBoardShowsNothingAgain() throws {
        let c = vsBot(rules: 3)
        tapMove(c, "e2", "e4")
        XCTAssertEqual(c.moveSequence, 1)
        let again = try relaunched(c)
        XCTAssertEqual(again.setup.id, c.setup.id)
        XCTAssertEqual(again.setup.opponent, c.setup.opponent)
        XCTAssertEqual(again.moveSequence, 0)
        XCTAssertTrue(again.lastStepEvents.isEmpty)
        XCTAssertEqual(again.projection, c.projection)
        XCTAssertTrue(again.needsBotAction)
    }

    func testSamePhoneShowsTheDraftOfTheOneWhoPicks() throws {
        let c = duel(drafts: true, rules: 3)
        c.pickDraft(slot: 0)
        XCTAssertEqual(c.activeHumanColor, .black)
        let again = try relaunched(c)
        XCTAssertEqual(again.activeHumanColor, .black)
        XCTAssertEqual(again.activeDraftView, c.activeDraftView)
        XCTAssertEqual(again.setup.opponentKind, .samePhone)
    }

    // MARK: Time

    func testUsedTimeStaysUsedAndClosedTimeIsFree() throws {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let c = vsBot(time: .blitz5, rules: 3)
        c.runClock(elapsedMs: 0)
        for _ in 0..<73 { c.runClock(elapsedMs: 100) }
        XCTAssertEqual(c.turnElapsedMs, 7300)
        let data = try JSONEncoder().encode(c.savedMatch(now: start))
        let saved = try JSONDecoder().decode(SavedMatch.self, from: data)
        let later = MatchController(saved: saved, settings: settings(), now: start + 3600)
        XCTAssertEqual(later.turnElapsedMs, 7300)
        XCTAssertEqual(later.liveClockMs(for: .white), c.liveClockMs(for: .white))
        XCTAssertEqual(later.playedSeconds(at: start + 3600), saved.playedSeconds, accuracy: 0.01)

        let draft = vsBot(drafts: true, time: .blitz5, rules: 3)
        for _ in 0..<12 { draft.runClock(elapsedMs: 1000) }
        let again = try relaunched(draft)
        XCTAssertEqual(again.draftElapsedMs, 12_000)
        XCTAssertEqual(again.liveDraftRemainingMs, draft.liveDraftRemainingMs)
    }

    func testOneTickCannotTakeTheWholeClock() {
        let c = vsBot(time: .blitz5, rules: 3)
        c.runClock(elapsedMs: 600_000)
        XCTAssertEqual(c.turnElapsedMs, 1000)
        XCTAssertFalse(c.isFinished)
    }

    func testTheBackgroundIsNotPlayedTime() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let setup = makeSetup()
        let c = MatchController(setup: setup, settings: settings(), startTime: start)
        c.setPaused(true, now: start + 10)
        c.setPaused(true, now: start + 50)
        XCTAssertEqual(c.savedMatch(now: start + 100).playedSeconds, 10, accuracy: 0.01)
        c.setPaused(false, now: start + 610)
        XCTAssertEqual(c.playedSeconds(at: start + 620), 20, accuracy: 0.01)
    }

    // MARK: Save points

    /// Runs `change` and returns what was saved in it.
    private func saves(_ c: MatchController, _ change: () -> Void) -> [SavedMatch] {
        var all: [SavedMatch] = []
        c.onSave = { [weak c] in if let c { all.append(c.savedMatch()) } }
        change()
        c.onSave = nil
        if let last = all.last {
            XCTAssertEqual(last.state, c.state)
            XCTAssertEqual(last.turnElapsedMs, c.turnElapsedMs)
            XCTAssertEqual(last.draftElapsedMs, c.draftElapsedMs)
            XCTAssertEqual(last.input, c.savedInput)
        }
        return all
    }

    func testEveryChangeIsSavedOnceWithSettledTimers() throws {
        let c = vsBot(time: .blitz5, rules: 3)
        c.runClock(elapsedMs: 900)
        XCTAssertTrue(saves(c) { c.tapSquare(.named("e2")) }.isEmpty, "a selection is no change")
        let move = saves(c) { c.tapSquare(.named("e4")) }
        XCTAssertEqual(move.map(\.turnElapsedMs), [0])
        XCTAssertEqual(saves(c) { XCTAssertTrue(c.performBotActionIfNeeded()) }.count, 1)
        XCTAssertEqual(saves(c) { for _ in 0..<49 { c.runClock(elapsedMs: 100) } }.count, 0)
        XCTAssertEqual(saves(c) { c.runClock(elapsedMs: 100) }.map(\.turnElapsedMs), [5000])
        XCTAssertEqual(saves(c) { c.setPaused(true) }.count, 1)
        XCTAssertEqual(saves(c) { c.setPaused(false) }.count, 0)
        XCTAssertEqual(saves(c) { c.resign() }.map(\.manualReason), ["resignation"])

        let draw = vsBot(rules: 3)
        let agreed = saves(draw) { draw.agreeDraw() }
        XCTAssertEqual(agreed.map(\.manualReason), ["drawAgreed"])
        XCTAssertNil(agreed.first?.manualWinner)

        let draft = vsBot(drafts: true, rules: 3)
        draft.runClock(elapsedMs: 800)
        XCTAssertEqual(saves(draft) { draft.rerollDraft(slot: 0) }.map(\.draftElapsedMs), [0])
        draft.runClock(elapsedMs: 800)
        XCTAssertEqual(saves(draft) { draft.pickDraft(slot: 1) }.map(\.draftElapsedMs), [0])

        let late = vsBot(drafts: true, rules: 3)
        XCTAssertEqual(saves(late) { late.tick(elapsedMs: 600_000) }.map(\.draftElapsedMs), [0])
        let flag = vsBot(time: .blitz5, rules: 3)
        let lost = saves(flag) { flag.tick(elapsedMs: 600_000) }
        XCTAssertEqual(lost.map(\.isFinished), [true])
        XCTAssertEqual(lost.map(\.turnElapsedMs), [0])
    }

    func testPromotionIsSavedOnce() {
        let c = duel(fen: promotionFEN, settings: settings(autoQueen: false), rules: 3)
        XCTAssertEqual(saves(c) { tapMove(c, "a7", "a8") }.count, 0)
        XCTAssertEqual(saves(c) { c.choosePromotion(.knight) }.count, 1)
    }

    func testOnlineAndScenarioMatchesAreNotSaved() throws {
        let store = SavedMatchStore(fileURL: nil, history: AppStore(fileURL: nil))
        let scenario = MatchController(setup: try XCTUnwrap(.uiTestCards("refused")), settings: GameSettings())
        store.open(scenario)
        XCTAssertNil(scenario.onSave)
        XCTAssertEqual(store.content, .none)
    }

    // MARK: Half a card turn

    func testKilledAfterTheFirstStep() throws {
        for id in [TwinStep.id, DoubleTime.id] {
            for takesBack in [false, true] {
                let c = duel(rules: 3)
                give(c, id)
                if id == TwinStep.id { XCTAssertEqual(saves(c) { c.beginTwinStep() }.count, 1) }
                XCTAssertEqual(saves(c) { tapMove(c, "e2", "e4") }.count, 1)
                let again = try relaunched(c)
                XCTAssertEqual(again.twoStep, c.twoStep)
                XCTAssertEqual(again.twoStep?.first?.uci, "e2e4")
                XCTAssertEqual(again.twinStep != nil, id == TwinStep.id)
                if takesBack {
                    XCTAssertEqual(saves(again) { again.takeBackFirstStep() }.count, 1)
                    XCTAssertNil(again.twoStep?.first)
                    tapMove(again, "d2", "d4")
                    XCTAssertEqual(again.twoStep?.first?.uci, "d2d4")
                }
                tapMove(again, "b2", "b3")
                XCTAssertEqual(again.state.log.count, 1)
                guard case .action(.white, .multiMove(let turn), _) = again.state.log.first else { return XCTFail("\(id)") }
                XCTAssertEqual(turn.steps.map(\.uci), [takesBack ? "d2d4" : "e2e4", "b2b3"])
                XCTAssertNil(again.savedInput)
            }
        }
    }

    func testKilledInTheSwap() throws {
        let c = duel(rules: 3)
        give(c, VanguardSwap.id)
        XCTAssertEqual(saves(c) { c.beginSwap() }.count, 1)
        XCTAssertNotNil(try relaunched(c).swapInput)
        let first = try XCTUnwrap(c.swapInput?.usableSquares.first)
        XCTAssertEqual(saves(c) { c.tapSquare(first) }.count, 1)
        let again = try relaunched(c)
        XCTAssertEqual(again.swapInput, c.swapInput)
        XCTAssertEqual(again.swapInput?.chosen, first)
        let partner = try XCTUnwrap(again.swapInput?.partners.first)
        again.tapSquare(partner)
        XCTAssertEqual(again.state.log.count, 1)
        guard case .action(.white, .ability(let swap), _) = again.state.log.first else { return XCTFail("no swap") }
        XCTAssertEqual(swap.source, VanguardSwap.id)
    }

    func testAStepThatIsNoLongerPossibleIsLeftOut() throws {
        let c = duel(rules: 3)
        give(c, DoubleTime.id)
        tapMove(c, "e2", "e4")
        var saved = c.savedMatch()
        saved.state.position[.named("e2")] = nil
        let again = MatchController(saved: saved, settings: settings())
        XCTAssertNil(again.savedInput)
        XCTAssertNil(again.previewedStep)
    }

    // MARK: The result counts once

    private func rankedMatch(_ end: (MatchController) -> Void, fen: String? = nil) -> MatchController {
        let c = vsBot(mode: .ranked, fen: fen, time: .blitz5, rules: 3)
        end(c)
        return c
    }

    private let ends: [(name: String, fen: String?, end: @MainActor (MatchController) -> Void)] = [
        ("mate", mateFEN, { tapMove($0, "a1", "a8") }),
        ("resignation", nil, { $0.resign() }),
        ("draw", nil, { $0.agreeDraw() }),
        ("time", nil, { $0.tick(elapsedMs: 600_000) }),
    ]

    func testKilledAnywhereAroundTheEnd() throws {
        enum Kill: CaseIterable { case beforeRecord, afterRecord, afterClose }
        for (name, fen, end) in ends {
            // What one win, loss or draw is worth.
            let plain = AppStore(fileURL: nil)
            rankedMatch(end, fen: fen).recordIfFinished(into: plain)
            for kill in Kill.allCases {
                let phone = try Phone()
                defer { phone.remove() }
                let (history, saved) = phone.launch()
                let c = vsBot(mode: .ranked, fen: fen, time: .blitz5, rules: 3)
                saved.open(c)
                end(c)
                XCTAssertTrue(c.isFinished, name)
                let finished = try Data(contentsOf: phone.matchFile)
                if kill != .beforeRecord {
                    saved.finish(c)
                    XCTAssertTrue(phone.hasMatch, "its result is on the screen")
                }
                if kill == .afterRecord { try finished.write(to: phone.matchFile) }
                if kill == .afterClose {
                    saved.close(c)
                    XCTAssertFalse(phone.hasMatch)
                }
                // Two more launches: nothing may be counted again.
                for _ in 0..<2 {
                    let next = phone.launch()
                    XCTAssertEqual(next.history.matches.count, 1, "\(name) \(kill)")
                    XCTAssertEqual(next.history.matches.first?.id, c.setup.id)
                    XCTAssertEqual(next.history.matches.first?.endReason, plain.matches.first?.endReason)
                    XCTAssertEqual(next.history.matches.first?.result, plain.matches.first?.result)
                    XCTAssertEqual(next.history.profile.rating, plain.profile.rating, "\(name) \(kill)")
                    XCTAssertEqual(next.history.profile.xp, plain.profile.xp, "\(name) \(kill)")
                    XCTAssertEqual(phone.hasMatch, kill != .afterClose, "\(name) \(kill)")
                    XCTAssertEqual(next.saved.status, .none)
                    XCTAssertEqual(next.saved.matchToReopen() != nil, kill != .afterClose, "\(name) \(kill)")
                }
                _ = history
                // The result screen never came up in either: it is not tried again.
                XCTAssertNil(phone.launch().saved.matchToReopen())
                XCTAssertFalse(phone.hasMatch)
            }
        }
    }

    /// The app was left on the result screen and closed by the system.
    func testAFinishedMatchIsBackUntilItIsLeft() throws {
        for (name, fen, end) in ends {
            let phone = try Phone()
            defer { phone.remove() }
            let (_, saved) = phone.launch()
            let c = vsBot(mode: .ranked, fen: fen, time: .blitz5, rules: 3)
            saved.open(c)
            end(c)
            saved.finish(c)
            c.setPaused(true)
            for _ in 0..<3 {
                let next = phone.launch()
                XCTAssertEqual(next.saved.status, .none, "nothing waits on Play")
                let match = try XCTUnwrap(next.saved.matchToReopen(), name)
                XCTAssertEqual(match.id, c.setup.id)
                let again = match.makeController(settings: settings())
                XCTAssertTrue(again.isFinished)
                XCTAssertEqual(again.endReason, c.endReason, name)
                XCTAssertEqual(again.matchResult, c.matchResult, name)
                next.saved.open(again)
                next.saved.finish(again)
                next.saved.clocksRun(in: again)
                XCTAssertEqual(next.history.matches.count, 1)
                XCTAssertEqual(again.recordedMatch, next.history.matches.first, "the stored numbers")
            }
            let last = phone.launch()
            let again = try XCTUnwrap(last.saved.matchToReopen()).makeController(settings: settings())
            last.saved.close(again)
            XCTAssertFalse(phone.hasMatch, "left for Play")
            XCTAssertNil(phone.launch().saved.matchToReopen())
        }
    }

    /// The system took the screens, but the app went on running: the same store is asked again.
    func testTheOpenMatchIsBackWhenOnlyTheScreensWent() throws {
        let phone = try Phone()
        defer { phone.remove() }
        let (history, saved) = phone.launch()
        XCTAssertNil(saved.matchStillOpen())
        let c = vsBot(rules: 3)
        saved.open(c)
        tapMove(c, "e2", "e4")
        XCTAssertEqual(saved.matchStillOpen()?.state, c.state, "in the middle of the match")
        c.resign()
        saved.finish(c)
        saved.noteReview(step: 1, of: c)
        c.setPaused(true)
        for _ in 0..<4 {
            let match = try XCTUnwrap(saved.matchStillOpen())
            XCTAssertTrue(match.isFinished)
            XCTAssertEqual(match.id, c.setup.id)
            XCTAssertEqual(match.reviewStep, 1)
            let again = match.makeController(settings: settings())
            saved.finish(again)
            XCTAssertEqual(again.recordedMatch, history.matches.first)
        }
        XCTAssertEqual(history.matches.count, 1)

        // Play again on the same screen, whose entry still has the first match's setup.
        let next = vsBot(rules: 3)
        saved.open(next)
        XCTAssertEqual(saved.matchStillOpen()?.id, next.setup.id)
        saved.releaseScreen()
        guard case .waiting = saved.status else { return XCTFail("it waits on Play") }
        XCTAssertNil(saved.matchStillOpen())
    }

    func testTheReviewIsBackAtItsStep() throws {
        let phone = try Phone()
        defer { phone.remove() }
        let (_, saved) = phone.launch()
        let c = vsBot(rules: 3)
        saved.open(c)
        saved.noteReview(step: 1, of: c)
        tapMove(c, "e2", "e4")
        c.resign()
        saved.finish(c)
        func reopened() throws -> SavedMatch { try JSONDecoder().decode(SavedMatch.self, from: Data(contentsOf: phone.matchFile)) }
        XCTAssertNil(try reopened().reviewStep, "a running match has no review")
        saved.noteReview(step: 1, of: c)
        // Going to the background writes the match again.
        c.setPaused(true)
        XCTAssertEqual(try reopened().reviewStep, 1)
        XCTAssertEqual(phone.launch().saved.matchToReopen()?.reviewStep, 1)
        saved.noteReview(step: nil, of: c)
        XCTAssertNil(try reopened().reviewStep)

        // The next match takes its place.
        let next = vsBot(rules: 3)
        saved.open(next)
        XCTAssertEqual(try reopened().id, next.setup.id)
        XCTAssertEqual(phone.launch().history.matches.map(\.id), [c.setup.id])
    }

    func testAFailedRecordKeepsTheMatch() throws {
        let phone = try Phone()
        defer { phone.remove() }
        let missing = phone.dir.appendingPathComponent("later")
        let history = AppStore(fileURL: missing.appendingPathComponent("history.json"))
        let saved = SavedMatchStore(fileURL: phone.matchFile, history: history)
        let c = vsBot(mode: .ranked, rules: 3)
        saved.open(c)
        c.resign()
        saved.finish(c)
        XCTAssertFalse(c.recordIsOnDisk)
        XCTAssertTrue(phone.hasMatch, "the only place that has the result")
        saved.close(c)
        XCTAssertTrue(phone.hasMatch)
        // Another match may not take its place.
        let next = vsBot(mode: .ranked, rules: 3)
        saved.open(next)
        guard case .ready(let kept) = saved.content else { return XCTFail("no match") }
        XCTAssertEqual(kept.id, c.setup.id)
        // The disk is back.
        try FileManager.default.createDirectory(at: missing, withIntermediateDirectories: true)
        tapMove(next, "e2", "e4")
        guard case .ready(let now) = saved.content else { return XCTFail("no match") }
        XCTAssertEqual(now.id, next.setup.id)
        let reloaded = AppStore(fileURL: missing.appendingPathComponent("history.json"))
        XCTAssertEqual(reloaded.matches.map(\.id), [c.setup.id])
        XCTAssertEqual(reloaded.profile.rating, history.profile.rating)
        XCTAssertLessThan(reloaded.profile.rating, 1200)
    }

    func testTheLateRecordHasTheDateOfTheEnd() throws {
        let phone = try Phone()
        defer { phone.remove() }
        let ended = Date(timeIntervalSince1970: 1_700_000_000)
        let c = vsBot(rules: 3)
        c.resign()
        try JSONEncoder().encode(c.savedMatch(now: ended)).write(to: phone.matchFile)
        XCTAssertEqual(phone.launch().history.matches.first?.date, ended)
    }

    func testReplacingAMatch() throws {
        for mode in [GameMode.ranked, .casual, .duel] {
            let phone = try Phone()
            defer { phone.remove() }
            let (_, saved) = phone.launch()
            let c = mode == .duel ? duel(rules: 3) : vsBot(mode: mode, rules: 3)
            saved.open(c)
            saved.close(c)
            saved.giveUp()
            XCTAssertEqual(saved.status, .none)
            let next = phone.launch()
            XCTAssertFalse(phone.hasMatch)
            XCTAssertEqual(next.history.matches.map(\.endReason), mode == .ranked ? [.resignation] : [])
            XCTAssertEqual(next.history.matches.map(\.result), mode == .ranked ? [.loss] : [])
            XCTAssertEqual(next.history.profile.rating < 1200, mode == .ranked)
        }
    }

    // MARK: Leaving

    func testLeavingKeepsTheMatchAndIgnoresLateChanges() throws {
        let phone = try Phone()
        defer { phone.remove() }
        let (_, saved) = phone.launch()
        let c = vsBot(rules: 3)
        saved.open(c)
        XCTAssertEqual(saved.status, .none, "it is on the screen")
        tapMove(c, "e2", "e4")
        saved.close(c)
        guard case .waiting(let summary) = saved.status else { return XCTFail("no match waits") }
        XCTAssertEqual(summary.title, "Match vs Theo")
        XCTAssertEqual(summary.turn, "Theo's turn.")
        let left = c.state
        // The search that ran while the player left comes back.
        XCTAssertTrue(c.performBotActionIfNeeded())
        let next = phone.launch().saved
        XCTAssertNil(next.matchToReopen(), "it was not on the screen")
        let again = try XCTUnwrap(next.matchToContinue())
        XCTAssertEqual(again.state, left)
        XCTAssertNil(next.matchToContinue(), "only once")
    }

    func testTheTextsOfTheCard() {
        func summary(_ c: MatchController) -> SavedMatchSummary { SavedMatchSummary(c.savedMatch()) }
        let ranked = summary(vsBot(mode: .ranked, rules: 3))
        XCTAssertEqual(ranked.turn, "Your turn.")
        XCTAssertEqual(ranked.replaceMessage, "Your match vs Theo will count as a resignation.")
        XCTAssertEqual(summary(vsBot(rules: 3)).replaceMessage, "Your match vs Theo will be dropped.")
        XCTAssertEqual(summary(vsBot(drafts: true, rules: 3)).turn, "Pick your card.")
        let two = duel(drafts: true, rules: 3)
        XCTAssertEqual(summary(two).turn, "Rowan picks a card.")
        two.pickDraft(slot: 0)
        XCTAssertEqual(summary(two).turn, "Morgan picks a card.")
        XCTAssertEqual(summary(duel(rules: 3)).turn, "Rowan's turn.")
    }

    // MARK: Crash loop

    func testTwoLaunchesWithoutARunningClock() throws {
        let phone = try Phone()
        defer { phone.remove() }
        let c = vsBot(rules: 3)
        let first = phone.launch().saved
        first.open(c)
        XCTAssertNotNil(phone.launch().saved.matchToReopen())
        XCTAssertNotNil(phone.launch().saved.matchToReopen())
        let third = phone.launch().saved
        XCTAssertNil(third.matchToReopen())
        guard case .waiting = third.status else { return XCTFail("the card must be there") }
        let again = MatchController(saved: try XCTUnwrap(third.matchToContinue()), settings: settings())
        third.open(again)
        third.clocksRun(in: again)
        XCTAssertNotNil(phone.launch().saved.matchToReopen())
    }

    // MARK: Damage

    func testADamagedFileCostsNothingElse() throws {
        let c = vsBot(time: .blitz5, rules: 3)
        tapMove(c, "e2", "e4")
        c.performBotActionIfNeeded()
        let good = try JSONEncoder().encode(c.savedMatch())
        typealias JSON = [String: Any]
        func edited(_ change: (inout JSON) -> Void) throws -> Data {
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: good) as? JSON)
            change(&json)
            return try JSONSerialization.data(withJSONObject: json)
        }
        func inside(_ key: String, _ change: @escaping (inout JSON) -> Void) throws -> Data {
            try edited { var part = $0[key] as? JSON ?? [:]; change(&part); $0[key] = part }
        }
        enum Expected { case unreadable(String?), same }
        let cases: [(String, Data, Expected)] = [
            ("truncated", good.prefix(good.count / 2), .unreadable(nil)),
            ("empty", Data(), .unreadable(nil)),
            ("no JSON", Data("hello".utf8), .unreadable(nil)),
            ("rules", try edited { $0["rulesNumber"] = 99 }, .unreadable("Theo")),
            ("format", try edited { $0["format"] = 99 }, .unreadable("Theo")),
            ("mode", try inside("setup") { $0["mode"] = "blind" }, .unreadable("Theo")),
            ("bot", try inside("setup") { $0["botID"] = "nobody" }, .same),
            ("style", try inside("setup") { $0["draftStyle"] = "unheard" }, .same),
            ("reason", try edited { $0["input"] = 7; $0["effects"] = "x" }, .same),
            ("state", try inside("state") { $0["position"] = nil }, .same),
            ("board", try inside("state") {
                var position = $0["position"] as? JSON ?? [:]
                position["board"] = [Any]()
                $0["position"] = position
            }, .same),
            ("log", try inside("state") {
                $0["position"] = nil
                $0["log"] = ($0["log"] as? [Any]).map { Array($0.reversed()) }
            }, .unreadable("Theo")),
        ]
        for (name, data, expected) in cases {
            let phone = try Phone()
            defer { phone.remove() }
            AppStore(fileURL: phone.historyFile).update { $0.rating = 1777 }
            let before = try Data(contentsOf: phone.historyFile)
            try data.write(to: phone.matchFile)
            let (history, saved) = phone.launch()
            switch expected {
            case .unreadable(let opponent):
                XCTAssertEqual(saved.status, .unreadable(opponentName: opponent), name)
                XCTAssertNil(saved.matchToReopen(), name)
                XCTAssertTrue(phone.hasMatch, name)
                saved.dropUnreadable()
                XCTAssertFalse(phone.hasMatch, name)
            case .same:
                guard case .ready(let match) = saved.content else { XCTFail(name); continue }
                XCTAssertEqual(match.state.position, c.state.position, name)
                XCTAssertEqual(match.state.log, c.state.log, name)
                let again = MatchController(saved: match, settings: settings())
                XCTAssertEqual(again.setup.opponentKind, .bot, name)
                XCTAssertEqual(again.setup.opponentName, "Theo", name)
            }
            XCTAssertEqual(history.profile.rating, 1777, name)
            XCTAssertEqual(try Data(contentsOf: phone.historyFile), before, name)
        }
    }

    func testAnUnknownBotGetsAStandIn() throws {
        var stored = StoredSetup(makeSetup(mode: .ranked))
        stored.botID = "nobody"
        stored.botRating = 1450
        XCTAssertEqual(stored.setup?.opponent, BotRoster.closest(to: 1450))
        stored.botRating = nil
        XCTAssertEqual(stored.setup?.opponent, BotRoster.lowest)
        XCTAssertEqual(stored.setup?.opponentKind, .bot)
    }

    func testAnUnknownReasonOfTheEndIsStillRecorded() throws {
        let c = vsBot(mode: .ranked, rules: 3)
        c.resign()
        var saved = c.savedMatch()
        saved.manualReason = "unheard"
        XCTAssertEqual(MatchController(saved: saved, settings: settings()).endReason, .resignation)
        saved.manualWinner = nil
        XCTAssertEqual(MatchController(saved: saved, settings: settings()).matchResult, .draw)
    }

    // MARK: Files of earlier versions. Never write these again: they stand for what is on phones.

    private func fixture(_ name: String) throws -> SavedMatch {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
        return try JSONDecoder().decode(SavedMatch.self, from: Data(contentsOf: url))
    }

    func testTheFirstFormatStillLoads() throws {
        let saved = try fixture("saved-match-1-rules3.json")
        XCTAssertEqual(saved.rulesNumber, 3)
        XCTAssertEqual(saved.matchSetup.opponent?.id, "elena")
        XCTAssertEqual(saved.matchSetup.mode, .ranked)
        XCTAssertNotNil(saved.state.draft)
        XCTAssertEqual(saved.draftElapsedMs, 4200)
        let catalog = try XCTUnwrap(AugmentCatalog.forRules(3))
        XCTAssertEqual(try ChessEngine(catalog: catalog).replay(config: saved.state.config, log: saved.state.log), saved.state)
        let c = MatchController(saved: saved, settings: settings())
        c.pickDraft(slot: 0)
        XCTAssertEqual(c.state.log.count, saved.state.log.count + 1)
    }

    func testAMatchOfRules2IsFinishedUnderRules2() throws {
        let saved = try fixture("saved-match-1-rules2.json")
        XCTAssertEqual(saved.rulesNumber, 2)
        let c = MatchController(saved: saved, settings: settings())
        XCTAssertEqual(c.engine.catalog.ids, AugmentCatalog.forRules(2)?.ids)
        XCTAssertNotEqual(c.state.rules, .current)
        // The King may stay in check there, and is captured.
        XCTAssertTrue(c.hud(for: .white).kingCapturable)
        tapMove(c, "a2", "a3")
        XCTAssertEqual(c.moveSequence, 1)
        tapMove(c, "e7", "e1")
        XCTAssertEqual(c.endReason, .kingCaptured)
        XCTAssertEqual(c.savedMatch().rulesNumber, 2)
    }

    // MARK: Effects

    func testEffectsStayAsShortAsTheyWere() throws {
        let memory = EffectMemory()
        let id = UUID()
        let use = EffectMemory.Use(card: TwinStep.id, owner: .white)
        memory.enter(id)
        _ = memory.repeats(in: [use])
        let saved = try XCTUnwrap(memory.saved(for: id))
        XCTAssertNil(memory.saved(for: UUID()))
        let later = EffectMemory()
        later.restore(try JSONDecoder().decode(EffectMemory.Saved.self, from: JSONEncoder().encode(saved)), for: id)
        later.enter(id)
        XCTAssertEqual(later.repeats(in: [use]), [use])
    }

    // MARK: Launch

    func testUITestsNeverTouchThePlayersMatch() {
        let history = AppStore(fileURL: nil)
        for arguments in [["-demo"], ["-uiTestMatch"], ["-uiTestCards", "swap"]] {
            let store = SavedMatchStore.forLaunch(arguments: arguments, history: history)
            store.open(vsBot(rules: 3))
            XCTAssertEqual(SavedMatchStore.forLaunch(arguments: arguments, history: history).content, .none)
        }
    }
}
