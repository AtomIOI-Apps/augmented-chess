import XCTest
import ChessCore
@testable import AppCore

@MainActor
final class ReviewAnalysisTests: XCTestCase {
    private let engine = ChessEngine(catalog: AugmentCatalog.forRules(rulesVersion)!)

    /// Few positions: the tests are not built for speed.
    private var judge: MoveJudge {
        var judge = MoveJudge(engine: engine)
        judge.botNodes = 6_000
        judge.nodeLimit = 3_000
        return judge
    }

    private func state(_ fen: String) throws -> MatchState {
        try engine.newMatch(MatchConfig(seed: MatchSeed(1), rules: .current, clock: nil, draft: .none, startFEN: fen))
    }

    private func action(_ from: String, _ to: String, in state: MatchState) throws -> Action {
        try XCTUnwrap(engine.resolveMove(state, from: .named(from), to: .named(to)))
    }

    private func rating(_ from: String, _ to: String, _ fen: String) throws -> MoveRating {
        let state = try state(fen)
        let verdict = try XCTUnwrap(judge.judge(state, played: action(from, to, in: state)))
        return .of(best: verdict.score, played: try XCTUnwrap(verdict.played))
    }

    // MARK: Judging

    func testFindsMatesAndCountsTheirTurns() throws {
        let one = try state("6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1")
        let verdict = try XCTUnwrap(judge.judge(one))
        XCTAssertEqual(verdict.best, try action("a1", "a8", in: one))
        XCTAssertEqual(PositionScore(verdict.score, for: .white), .mate(.white, 1))
        // Two Rooks need one quiet move first.
        let two = try state("7k/8/8/8/8/8/R7/1R4K1 w - - 0 1")
        XCTAssertEqual(PositionScore(try XCTUnwrap(judge.judge(two)).score, for: .white), .mate(.white, 2))
        // The other side sees the same mate coming.
        XCTAssertEqual(PositionScore(-(MoveJudge.mate - 2), for: .black), .mate(.white, 1))
    }

    /// Matches from before checkmate ended them are judged without the bots' search.
    func testJudgesOldRulesToo() throws {
        let fen = "4k3/8/8/3q4/4P3/8/8/3QK3 w - - 0 1"
        for number in [2, 3] {
            let old = ChessEngine(catalog: try XCTUnwrap(AugmentCatalog.forRules(number)))
            let rules = try XCTUnwrap(RuleConfig.forRules(number))
            let state = try old.newMatch(MatchConfig(seed: MatchSeed(1), rules: rules, clock: nil, draft: .none, startFEN: fen))
            var judge = MoveJudge(engine: old)
            judge.nodeLimit = 3_000
            let played = try XCTUnwrap(old.resolveMove(state, from: .named("e1"), to: .named("f2")))
            for verdict in [judge.judge(state, played: played), judge.judgeAlone(state, played: played)] {
                let verdict = try XCTUnwrap(verdict)
                let takes = ["e4", "d1"].map { old.resolveMove(state, from: .named($0), to: .named("d5")) }
                XCTAssertTrue(takes.contains(verdict.best), "one of the two takes the Queen")
                XCTAssertEqual(MoveRating.of(best: verdict.score, played: try XCTUnwrap(verdict.played)), .blunder)
            }
        }
    }

    func testRatesMoves() throws {
        // The Queen can be taken for nothing, or be left alone, or give itself away.
        let hanging = "4k3/8/8/3q4/4P3/8/8/3QK3 w - - 0 1"
        XCTAssertEqual(try rating("e4", "d5", hanging), .best)
        XCTAssertEqual(try rating("e1", "f2", hanging), .blunder)
        XCTAssertEqual(try rating("d1", "d5", "4k3/8/4p3/3p4/8/8/8/3QK3 w - - 0 1"), .blunder)
        // Ordinary first moves are fine.
        for (from, to) in [("e2", "e4"), ("d2", "d4"), ("g1", "f3")] {
            XCTAssertFalse(try rating(from, to, Position.startFEN).hasBetter, to)
        }
    }

    func testALostPawnMattersLessWhenTheGameIsDecided() {
        XCTAssertTrue(MoveRating.of(best: 0, played: -120).hasBetter)
        XCTAssertFalse(MoveRating.of(best: 1_500, played: 1_380).hasBetter)
        XCTAssertEqual(MoveRating.of(best: 40, played: 60), .best)
        XCTAssertEqual(MoveRating.of(best: MoveJudge.mate - 1, played: 0), .blunder)
    }

    func testDraftsDoNotHideWhatHappens() throws {
        // A draft opens after this turn; the Queen still hangs afterwards.
        var config = MatchConfig(seed: MatchSeed(3), rules: .current, clock: nil, startFEN: "4k3/8/4p3/3p4/8/8/8/3QK3 b - - 0 1")
        config.draft.stagesAfterFullTurns = [1]
        var state = try engine.newMatch(config)
        try engine.apply(action("e8", "e7", in: state), by: .black, elapsedMs: 0, to: &state)
        let verdict = try XCTUnwrap(judge.judge(state, played: action("d1", "d5", in: state)))
        XCTAssertEqual(MoveRating.of(best: verdict.score, played: try XCTUnwrap(verdict.played)), .blunder)
    }

    // MARK: The bar

    func testTheBar() {
        XCTAssertEqual(PositionScore.centipawns(0).whiteShare, 0.5, accuracy: 1e-9)
        XCTAssertGreaterThan(PositionScore.centipawns(100).whiteShare, 0.55)
        XCTAssertEqual(PositionScore.centipawns(9_000).whiteShare, 0.95)
        XCTAssertEqual(PositionScore.over(.black).whiteShare, 0)
        XCTAssertEqual(PositionScore.centipawns(-134).text, "1.3")
        XCTAssertEqual(PositionScore.centipawns(-134).spoken, "Black is ahead by 1.3")
        XCTAssertEqual(PositionScore.centipawns(996).text, "10.0")
        XCTAssertEqual(PositionScore.over(nil).text, "½–½")
        XCTAssertEqual(PositionScore(-250, for: .black), .centipawns(250))
    }

    // MARK: A whole game

    func testAnalysesTheWholeGame() async throws {
        let store = AppStore.demo()
        store.addUITestReviewGame()
        let record = try XCTUnwrap(store.matches.first)
        guard case .success(let game) = await ReviewGame.load(store.archive.file(for: record.id), record: record) else {
            return XCTFail("the demo game loads")
        }
        let analysis = ReviewAnalysis(game, focus: game.steps.count - 1)
        analysis.judge = judge
        let begun = ContinuousClock.now
        analysis.start()
        while !analysis.isDone, ContinuousClock.now - begun < .seconds(300) { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(analysis.isDone)
        for step in game.steps {
            XCTAssertNotNil(analysis.scores[step.id])
            XCTAssertEqual(analysis.marks[step.id] != nil, step.action != nil, "step \(step.id)")
            if let mark = analysis.marks[step.id] {
                XCTAssertEqual(mark.better != nil, mark.rating.hasBetter)
            }
        }
        XCTAssertEqual(analysis.scores[game.steps.count - 1], .over(.white))
        // Stopping keeps what is known, and a finished analysis has nothing to start.
        analysis.stop()
        analysis.start()
        XCTAssertTrue(analysis.isDone)
    }

    func testStopsAndGoesOn() async throws {
        let store = AppStore.demo()
        store.addUITestReviewGame()
        let record = try XCTUnwrap(store.matches.first)
        guard case .success(let game) = await ReviewGame.load(store.archive.file(for: record.id), record: record) else {
            return XCTFail("the demo game loads")
        }
        let order = ReviewAnalysis(game, focus: 5)
        XCTAssertEqual((0..<5).map { _ in order.take() }, [5, 4, 6, 0, 1], "the shown step and its neighbours come first")
        order.focus = 10
        XCTAssertEqual(order.take(), 10, "and follow the player")

        let analysis = ReviewAnalysis(game, focus: 5)
        analysis.judge = judge
        analysis.start(workers: 1)
        while analysis.scores.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        analysis.stop()
        // What was under way still arrives; nothing is lost or done twice.
        analysis.start()
        let begun = ContinuousClock.now
        while !analysis.isDone, ContinuousClock.now - begun < .seconds(300) { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(analysis.isDone)
    }
}
