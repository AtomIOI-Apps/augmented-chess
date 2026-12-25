import ChessCore
import XCTest
@testable import AppCore

@MainActor
final class EffectDirectorTests: XCTestCase {
    @MainActor
    private final class Host: EffectHost {
        var stage: EffectStage
        var posed: [PieceID: EffectPiece] = [:]
        var open: Set<Square> = []
        var canvas = EffectCanvas()
        var mood = EffectMood()
        var clockRuns = false
        var rests = 0
        init(_ stage: EffectStage) { self.stage = stage }
        func effectStage() -> EffectStage? { stage }
        func effectCamera() -> (eye: SIMD3<Float>, pitch: Float) { ([0, 3.545396, 1.328283], 1.22173) }
        func effectMarkers() -> [SIMD2<Float>] { [] }
        func show(_ canvas: EffectCanvas, mood: EffectMood) { (self.canvas, self.mood) = (canvas, mood) }
        func pose(_ pieces: [EffectPiece], open: Set<Square>) {
            for piece in pieces { posed[piece.id] = piece }
            self.open = open
        }
        func restore(_ pieces: Set<PieceID>) { for id in pieces { posed[id] = nil } }
        func runClock(_ on: Bool) { clockRuns = on }
        func endMood() { rests += 1 }
    }

    private func board(_ freeze: EffectFreeze) -> EffectStage {
        let controller = MatchController(setup: .effectGallery(freeze), settings: AppStore.demo().profile.settings)
        var stage = EffectStage(controller.projection, owner: .white, viewer: .white)
        EffectRegistry.cards[freeze.card]?.demo.facts(freeze.moment, &stage.facts)
        return stage
    }

    private func start(_ card: AugmentID, reduceMotion: Bool = false) throws -> (Host, EffectDirector, EffectClip) {
        let effects = try XCTUnwrap(EffectRegistry.cards[card])
        let host = Host(board(EffectFreeze(card: card, moment: .use, seconds: 0)))
        let director = EffectDirector(host: host, reduceMotion: reduceMotion)
        var cue = effects.demo.cue(.use)
        cue.step = 0
        director.play([cue])
        return (host, director, try XCTUnwrap(effects.clips[.use]))
    }

    private func run(_ director: EffectDirector, _ seconds: Float) {
        for _ in 0..<Int((seconds / 0.05).rounded(.up)) { director.tick(0.05) }
    }

    func testClipsCarryTheirPieceAndGiveItBack() throws {
        for (id, card) in EffectRegistry.cards where card.clips[.use] != nil {
            let (host, director, clip) = try start(id)
            guard let lands = clip.lands else { continue }
            XCTAssertEqual(director.carry(step: 0), lands, "\(id)")
            run(director, lands / 2)
            XCTAssertFalse(host.posed.isEmpty, "\(id) should move its piece")
            run(director, lands)
            director.landed(step: 0)
            director.settled(moving: false)
            run(director, clip.length + 0.1)
            XCTAssertTrue(host.posed.isEmpty, "\(id) keeps a piece")
            XCTAssertTrue(host.open.isEmpty)
            XCTAssertEqual(host.mood, EffectMood(), "\(id) leaves the light changed")
            XCTAssertFalse(director.isRunning)
        }
    }

    func testWatcherNamesTheLookAndTheClip() throws {
        let (host, director, clip) = try start("flankGuard")
        defer { withExtendedLifetime(host) {} }   // the director holds it weakly
        host.stage.facts.cards[.white] = ["flankGuard"]
        var seen: [(looks: [String], clips: [String])] = []
        director.watcher = { seen.append(($0, $1)) }
        director.drawFrame()
        XCTAssertEqual(seen.last?.looks, ["own.flankGuard"])
        XCTAssertEqual(seen.last?.clips, [])
        XCTAssertNotNil(director.carry(step: 0))
        XCTAssertEqual(seen.last?.looks, [], "the clip draws the look itself")
        XCTAssertEqual(seen.last?.clips, ["own.flankGuard:use"])
        run(director, clip.length + 0.1)
        XCTAssertEqual(seen.last?.looks, ["own.flankGuard"])
        XCTAssertEqual(seen.last?.clips, [])
    }

    func testTapEndsAClipButNotAMoveInTheAir() throws {
        let (host, director, clip) = try start("sanctuaryTiles")
        let lands = try XCTUnwrap(clip.lands)
        XCTAssertNotNil(director.carry(step: 0))
        run(director, 0.1)
        director.skip()
        XCTAssertTrue(director.isRunning)
        run(director, lands)
        director.landed(step: 0)
        director.skip()
        XCTAssertFalse(director.isRunning)
        XCTAssertTrue(host.posed.isEmpty)
    }

    func testPicksWaitForTheDraftPanel() throws {
        let (host, director, _) = try start("ascendedMonarch")
        director.play([try XCTUnwrap(EffectRegistry.cards["ascendedMonarch"]).demo.cue(.pick)])
        director.held = true
        director.settled(moving: false)
        XCTAssertFalse(director.isRunning)
        XCTAssertTrue(host.canvas.batches.isEmpty, "nothing may show before the panel closes")
        director.held = false
        director.settled(moving: false)
        XCTAssertTrue(director.isRunning)
        XCTAssertTrue(host.clockRuns)
    }

    func testATapDoesNotEndAPickAndTheBotWaitsForIt() throws {
        let (host, director, _) = try start("flankGuard")
        defer { withExtendedLifetime(host) {} }
        director.clear()
        XCTAssertFalse(director.isBusy)
        director.play([try XCTUnwrap(EffectRegistry.cards["flankGuard"]).demo.cue(.pick)])
        director.held = true
        director.settled(moving: false)
        XCTAssertTrue(director.isBusy, "the pick still waits for the draft panel")
        director.held = false
        director.settled(moving: false)
        run(director, 0.2)
        director.skip()
        XCTAssertTrue(director.isRunning)
        run(director, 0.8)
        XCTAssertFalse(director.isBusy)
    }

    /// The bot waits 5 s at most (see MatchView), also when both players have just picked.
    func testTwoPicksInARowEndBeforeTheBotMovesAnyway() throws {
        let lengths = EffectRegistry.list.flatMap { card in
            [false, true].flatMap { calm in card.clips.keys.filter { $0 == .pick || $0 == .extra("waiting") }.map { Double(card.clip($0, calm: calm)?.length ?? 0) } }
        }
        XCTAssertLessThan(try XCTUnwrap(lengths.max()) * 2, 4.5)
        let (host, director, _) = try start("shatteredBoard")
        defer { withExtendedLifetime(host) {} }
        for (one, two) in [(GlassCannon.id, ShatteredBoard.id), (RecombobulatorEffects.id, GlassCannon.id), (ShatteredBoard.id, DoubleTime.id)] {
            director.clear()
            var cues = [one, two].compactMap { EffectRegistry.cards[$0]?.demo.cue(.pick) }
            XCTAssertEqual(cues.count, 2)
            cues[1].owner = .black
            director.play(cues)
            director.settled(moving: false)
            var seconds = 0.0
            while director.isBusy, seconds < 10 {
                run(director, 0.05)
                seconds += 0.05
                director.skip()
            }
            XCTAssertLessThan(seconds, 4.5, "\(one) and \(two)")
            XCTAssertGreaterThan(seconds, 2.5, "a tap cuts neither pick")
        }
    }

    /// Every pick ends by itself at every level, so the bot is never held up by a look that stays.
    func testEveryPickEndsAtEveryLevel() throws {
        for level in EffectLevel.allCases {
            for card in EffectRegistry.list where card.clips[.pick] != nil {
                let host = Host(board(EffectFreeze(card: card.id, moment: .pick, seconds: 0)))
                defer { withExtendedLifetime(host) {} }
                let director = EffectDirector(host: host, level: level)
                director.play([card.demo.cue(.pick)])
                director.settled(moving: false)
                XCTAssertTrue(director.isBusy, "\(card.id) \(level)")
                run(director, 2.4)
                XCTAssertFalse(director.isBusy, "\(card.id) \(level)")
            }
        }
    }

    /// Nothing may leave the bot waiting: a frozen picture, a board that stops, the app in the background.
    func testTheBotNeverWaitsForAnIdleBoard() throws {
        let cue = try XCTUnwrap(EffectRegistry.cards[GlassCannon.id]).demo.cue(.pick)
        for stop: (EffectDirector) -> Void in [{ $0.clear() }, { $0.suspend() }, { $0.frozen = EffectFreeze(card: GlassCannon.id, moment: .pick, seconds: 0.5) }] {
            let (host, director, _) = try start("flankGuard")
            defer { withExtendedLifetime(host) {} }
            director.clear()
            director.play([cue])
            director.held = true
            director.settled(moving: false)
            XCTAssertTrue(director.isBusy)
            stop(director)
            XCTAssertFalse(director.isBusy)
        }
    }

    func testReduceMotionLeavesTheMoveToTheBoard() throws {
        let (host, director, _) = try start("ascendedMonarch", reduceMotion: true)
        XCTAssertNil(director.carry(step: 0))
        director.landed(step: 0)
        XCTAssertTrue(director.isRunning)
        run(director, 0.6)
        XCTAssertFalse(director.isRunning)
        XCTAssertTrue(host.posed.isEmpty)
    }

    func testEveryCutEndsTheDuskAtOnce() throws {
        let next = MatchController(setup: .effectGallery(EffectFreeze(card: "ascendedMonarch", moment: .use, seconds: 0)),
                                   settings: AppStore.demo().profile.settings)
        let cuts: [(String, (EffectDirector) -> Void)] = [
            ("the board stops", { $0.clear() }),
            ("the app leaves the screen", { $0.suspend() }),
            ("a tap", { $0.skip() }),
            ("the next move", {
                $0.update(match: next.setup.id, batch: MoveAnimationBatch(sequence: 7, events: [], mover: nil, givesCheck: false),
                          projection: next.projection, held: false)
            }),
        ]
        for (name, cut) in cuts {
            let (host, director, clip) = try start("ascendedMonarch")
            director.landed(step: 0)
            for _ in 0..<Int(clip.length / 0.05) where host.mood.dusk == 0 { director.tick(0.05) }
            XCTAssertGreaterThan(host.mood.dusk, 0, name)
            let before = host.rests
            cut(director)
            XCTAssertGreaterThan(host.rests, before, name)
            XCTAssertFalse(director.isRunning, name)
        }
    }

    func testClearGivesEverythingBackAndStopsTheClock() throws {
        let (host, director, _) = try start("ascendedMonarch")
        _ = director.carry(step: 0)
        run(director, 0.1)
        director.clear()
        XCTAssertTrue(host.posed.isEmpty)
        XCTAssertTrue(host.canvas.batches.isEmpty)
        XCTAssertFalse(host.clockRuns)
    }

    func testClipEndsWhenTheFramesStop() async throws {
        let (host, director, clip) = try start("sanctuaryTiles")
        _ = director.carry(step: 0)
        director.tick(0.05)
        try await Task.sleep(nanoseconds: UInt64((clip.length + 0.6) * 1_000_000_000))
        XCTAssertFalse(director.isRunning)
        XCTAssertTrue(host.posed.isEmpty)
    }

    /// Frames that come late stretch a clip; its last part is still shown.
    func testLateFramesDoNotCutTheEnd() async throws {
        let (host, director, piece) = try hiding()
        for _ in 0..<8 {
            try await Task.sleep(nanoseconds: 120_000_000)
            director.tick(0.05)
        }
        XCTAssertTrue(director.isRunning, "0.4 of 0.5 s shown after about 1 s")
        XCTAssertEqual(host.posed[piece]?.show, false)
        run(director, 0.15)
        XCTAssertFalse(director.isRunning)
        XCTAssertNil(host.posed[piece])
    }

    /// Frames that hardly move the clock may stretch a clip, but not without end.
    func testACrawlingClipIsGivenUp() async throws {
        let (host, director, piece) = try hiding()
        for _ in 0..<80 where director.isRunning {
            try await Task.sleep(nanoseconds: 100_000_000)
            director.tick(0.001)
        }
        XCTAssertFalse(director.isRunning)
        XCTAssertFalse(director.isBusy)
        XCTAssertNil(host.posed[piece])
    }

    func testEveryGalleryMomentDrawsAndRepeats() {
        for freeze in EffectRegistry.gallery {
            XCTAssertEqual(EffectFreeze(freeze.text), freeze)
            let host = Host(board(freeze))
            let director = EffectDirector(host: host)
            director.frozen = freeze
            director.settled(moving: false)
            let first = host.canvas.batches
            XCTAssertFalse(first.isEmpty, freeze.text)
            director.tick(0.05)
            XCTAssertEqual(host.canvas.batches, first, freeze.text)
        }
    }

    func testGalleryPartsAreTheWholeGallery() {
        let all = EffectRegistry.gallery, parts = (1...5).map { EffectRegistry.gallery(part: "\($0)/5") }
        XCTAssertEqual(parts.flatMap { $0 }, all)
        XCTAssertGreaterThan(all.count, 40)
        for part in parts { XCTAssertTrue((10...36).contains(part.count), "\(part.count) pictures in one test") }
        for text in [nil, "", "-demo", "0/3", "4/3", "1/0"] { XCTAssertEqual(EffectRegistry.gallery(part: text), all) }
        print("gallery parts:", parts.map(\.count), "of", all.count)
    }

    // MARK: Hidden pieces

    /// A card whose clip hides its piece from start to end.
    private func hiding() throws -> (Host, EffectDirector, PieceID) {
        let stage = board(EffectFreeze(card: "ascendedMonarch", moment: .use, seconds: 0))
        let piece = try XCTUnwrap(stage.pieces.first).id
        let real = try XCTUnwrap(EffectRegistry.cards["ascendedMonarch"])
        let clip = EffectClip(length: 0.5, lands: 0.2) { _, stage, cue, _ in
            if let i = stage.index(cue.piece) { stage.pieces[i].show = false }
        }
        let card = CardEffects(id: "ascendedMonarch", owned: nil, clips: [.use: clip, .pick: clip], still: nil, demo: real.demo)
        let host = Host(stage), director = EffectDirector(host: host, cards: [card.id: card])
        director.play([EffectCue(card.id, .use, owner: .white, step: 0, piece: piece)])
        XCTAssertEqual(director.carry(step: 0), 0.2)
        XCTAssertEqual(host.posed[piece]?.show, false)
        return (host, director, piece)
    }

    func testAHiddenPieceComesBackAtTheEnd() throws {
        let (host, director, piece) = try hiding()
        run(director, 0.6)
        XCTAssertNil(host.posed[piece])
    }

    func testAHiddenPieceComesBackOnATap() throws {
        let (host, director, piece) = try hiding()
        director.landed(step: 0)
        director.skip()
        XCTAssertNil(host.posed[piece])
    }

    func testAHiddenPieceComesBackWhenTheBoardStops() throws {
        let (host, director, piece) = try hiding()
        director.clear()
        XCTAssertNil(host.posed[piece])
    }

    func testAHiddenPieceComesBackWithoutFrames() async throws {
        let (host, director, piece) = try hiding()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertNil(host.posed[piece])
        XCTAssertFalse(director.isRunning)
    }

    func testAHiddenPieceComesBackWhenTheAppLeaves() throws {
        let (host, director, piece) = try hiding()
        director.suspend()
        XCTAssertNil(host.posed[piece])
        XCTAssertFalse(director.isRunning)
    }

    func testANewPieceStaysHiddenOnlyUntilItsClip() throws {
        let (host, director, piece) = try hiding()
        director.play([EffectCue("ascendedMonarch", .pick, owner: .white, piece: piece)])
        director.held = true
        director.settled(moving: false)
        XCTAssertTrue(director.claims(piece))
        XCTAssertEqual(host.posed[piece]?.show, false)
        director.held = false
        director.settled(moving: false)
        run(director, 0.6)
        XCTAssertFalse(director.claims(piece))
        XCTAssertNil(host.posed[piece])
    }

    // MARK: What is shown and what is only taken over

    private struct Table {
        let match = UUID(), projection: MatchProjection, events: [StepEvent]
    }

    private func table(drafting: Bool = false) throws -> Table {
        let engine = richEngine()
        let projection = engine.projection(try engine.newMatch(makeConfig(makeSetup(), drafts: drafting)), viewer: .white)
        XCTAssertEqual(projection.draft != nil, drafting)
        let square = try XCTUnwrap(projection.squares.first { $0.piece?.kind == .king && $0.piece?.color == .white })
        let king = try XCTUnwrap(square.piece), to = Square.named("d3")
        let event = StepEvent(mover: .white, move: Move(from: square.square, to: to, flag: .normal, origin: .augment("ascendedMonarch")),
                              pieceID: king.id, pieceKind: .king, captured: nil, capturedOn: nil, landedOn: to)
        return Table(projection: projection, events: [event])
    }

    /// Sends one snapshot and says whether its move is carried by a clip.
    private func plays(_ director: EffectDirector, _ table: Table, _ sequence: Int, match: UUID? = nil) -> Bool {
        director.update(match: match ?? table.match, batch: MoveAnimationBatch(sequence: sequence, events: table.events, mover: .white),
                        projection: table.projection, held: false)
        return director.carry(step: 0) != nil
    }

    func testOnlyTheNextMovePlays() throws {
        let table = try table(), host = Host(EffectStage(table.projection, owner: .white, viewer: .white))
        let director = EffectDirector(host: host)
        XCTAssertFalse(plays(director, table, 3), "first snapshot")
        XCTAssertTrue(plays(director, table, 4))
        run(director, 0.4)
        XCTAssertFalse(host.posed.isEmpty)
        XCTAssertFalse(plays(director, table, 6), "a jump")
        XCTAssertFalse(director.isRunning, "taking the board over ends the clip")
        XCTAssertTrue(host.posed.isEmpty)
        XCTAssertTrue(plays(director, table, 7))
        XCTAssertFalse(plays(director, table, 5), "a lower number")
        XCTAssertTrue(plays(director, table, 6))
        XCTAssertFalse(plays(director, table, 7, match: UUID()), "another match")
    }

    func testReturnFromBackgroundReplaysNothing() throws {
        let table = try table(), host = Host(EffectStage(table.projection, owner: .white, viewer: .white))
        let director = EffectDirector(host: host)
        XCTAssertFalse(plays(director, table, 3))
        XCTAssertTrue(plays(director, table, 4))
        director.suspend()
        XCTAssertFalse(director.isRunning)
        XCTAssertFalse(plays(director, table, 5))
        XCTAssertTrue(plays(director, table, 6))
    }

    func testAnOpenDraftShowsNothing() throws {
        let before = try table(), open = try table(drafting: true)
        let host = Host(EffectStage(open.projection, owner: .white, viewer: .white)), director = EffectDirector(host: host)
        XCTAssertFalse(plays(director, before, 3))
        for _ in 0..<2 {
            // The last move is still in the list; `held` is false on purpose.
            director.update(match: before.match, batch: MoveAnimationBatch(sequence: 3, events: before.events, mover: .white),
                            projection: open.projection, held: false)
            XCTAssertNil(director.carry(step: 0))
            director.settled(moving: false)
            run(director, 0.2)
            XCTAssertFalse(director.isRunning)
            XCTAssertTrue(host.canvas.batches.isEmpty)
            XCTAssertTrue(host.posed.isEmpty)
        }
        // Even a pick that is already known waits for the draft to close.
        director.play([EffectCue("ascendedMonarch", .pick, owner: .white)])
        director.settled(moving: false)
        XCTAssertFalse(director.isRunning)
        XCTAssertTrue(host.canvas.batches.isEmpty)
    }
}
