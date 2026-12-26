import ChessCore
import XCTest
@testable import AppCore

@MainActor
final class EffectLoopTests: XCTestCase {
    private var loops: [EffectLoop] { EffectRegistry.list.map { EffectLoop($0) } }

    // MARK: Parts

    func testEveryClipIsOnePartWithATitle() {
        XCTAssertEqual(loops.count, 21)
        for (loop, card) in zip(loops, EffectRegistry.list) {
            let moments = loop.parts.map(\.moment)
            XCTAssertEqual(moments.count, Set(moments).count, card.id.rawValue)
            XCTAssertEqual(Set(moments), Set(card.clips.keys).union(card.owned == nil ? [] : [.owned]), card.id.rawValue)
            XCTAssertEqual(Set(loop.parts.map(\.title)).count, moments.count, "two chips of \(card.id.rawValue) read the same")
            for part in loop.parts {
                XCTAssertNotEqual(part.title, EffectLoop.unnamed, "\(card.id.rawValue):\(part.moment.name) needs a title")
                XCTAssertFalse(part.title.isEmpty)
                XCTAssertNotEqual(part.title.lowercased(), part.moment.name.lowercased())
                XCTAssertGreaterThan(part.length, 0)
                if let clip = card.clips[part.moment] { XCTAssertEqual(part.length, Double(clip.length)) }
            }
        }
    }

    func testOrder() {
        func names(_ card: AugmentID) -> [String]? { EffectLoop(card)?.parts.map(\.moment.name) }
        XCTAssertEqual(names("doubleTime"), ["pick", "owned", "use", "turn", "second", "turnEcho", "echo"])
        XCTAssertEqual(names("reinforcements")?.filter { $0 != "owned" }, ["pick", "waiting", "late"])
        XCTAssertEqual(names("glassCannon")?.suffix(4), ["use", "growing", "regrown", "echo"])
        XCTAssertNil(EffectLoop("noSuchCard"))
        XCTAssertEqual(EffectLoop("twinStep")?.parts.first { $0.moment == .extra("second") }?.title, "Second step")
    }

    // MARK: Clock

    func testPlaysRestsAndGoesAround() throws {
        for loop in loops {
            var start = 0.0
            for part in loop.parts {
                for (offset, second) in [(0.01, 0.01), (part.length / 2, part.length / 2), (part.length + 0.3, part.length)] {
                    for lap in 0..<3 {
                        let now = try XCTUnwrap(loop.position(at: start + offset + Double(lap) * loop.duration()))
                        XCTAssertEqual(now.part, part)
                        XCTAssertEqual(now.second, Float(second), accuracy: 0.001)
                    }
                }
                start += part.length + EffectLoop.rest
            }
            XCTAssertEqual(loop.duration(), start, accuracy: 1e-9)
        }
    }

    func testHoldsOnePart() throws {
        let loop = try XCTUnwrap(EffectLoop("doubleTime")), part = loop.parts[2]
        XCTAssertEqual(loop.duration(holding: part.moment), part.length + EffectLoop.rest, accuracy: 1e-9)
        for i in 0..<400 { XCTAssertEqual(loop.position(at: Double(i) * 0.05, holding: part.moment)?.part, part) }
        let again = try XCTUnwrap(loop.position(at: part.length + EffectLoop.rest + 0.2, holding: part.moment))
        XCTAssertEqual(again.second, 0.2, accuracy: 0.001)
        XCTAssertEqual(loop.position(at: 0, holding: .extra("nothing"))?.part, loop.parts[0])
    }

    // MARK: Director

    /// Like the 3D board: the stage is read back from where the pieces were posed last.
    private final class Host: EffectHost {
        var stage: EffectStage
        var canvas = EffectCanvas()
        var mood = EffectMood()
        var open: Set<Square> = []
        var raised: [Square: Float] = [:]
        var clockRuns = false
        init(_ stage: EffectStage) { self.stage = stage }
        func effectStage() -> EffectStage? {
            var now = stage
            now.pieces = stage.pieces.map { EffectPiece(id: $0.id, kind: $0.kind, color: $0.color, x: $0.x, z: $0.z, y: $0.y) }
            return now
        }
        func effectCamera() -> (eye: SIMD3<Float>, pitch: Float) { ([0, 3.545396, 1.328283], 1.22173) }
        func effectMarkers() -> [SIMD2<Float>] { [] }
        func show(_ canvas: EffectCanvas, mood: EffectMood) { (self.canvas, self.mood) = (canvas, mood) }
        func pose(_ pieces: [EffectPiece], open: Set<Square>) {
            for piece in pieces { if let i = stage.index(piece.id) { stage.pieces[i] = piece } }
            self.open = open
        }
        func raise(_ tiles: [Square: Float]) { raised = tiles }
        func restore(_ pieces: Set<PieceID>) {}
        func runClock(_ on: Bool) { clockRuns = on }
        func endMood() {}
    }

    private func board(_ card: AugmentID) -> (Host, MatchController) {
        let controller = MatchController(setup: .effectGallery(EffectFreeze(card: card, moment: .pick, seconds: 0)), settings: GameSettings())
        return (Host(EffectStage(controller.projection, owner: .white, viewer: .white)), controller)
    }

    func testNoPieceDriftsInAnyCard() throws {
        var moved = 0
        for loop in loops {
            let name = loop.card.rawValue
            let (host, _) = board(loop.card)
            let rest = host.stage.pieces
            let director = EffectDirector(host: host)
            var parts: [EffectMoment] = []
            director.loopWatcher = { parts.append($0) }
            director.loop = EffectLoopState(card: loop.card)
            XCTAssertFalse(host.clockRuns, "the board is not ready before `settled`")
            director.settled(moving: false)
            XCTAssertTrue(host.clockRuns)

            // Each lap has to draw what the first one drew, at the same seconds.
            var first: [EffectMoment: [EffectPiece]] = [:]
            var clock = 0.0
            let step = 0.04
            while clock < 4 * loop.duration() {
                director.tick(step)
                clock += step
                if host.stage.pieces != rest { moved += 1 }
                let now = try XCTUnwrap(loop.position(at: clock))
                guard Double(now.second) == Double(Float(now.part.length)) else { continue }
                if let before = first[now.part.moment] {
                    XCTAssertEqual(host.stage.pieces, before, "\(name):\(now.part.moment.name) ends elsewhere than in the first lap")
                } else {
                    first[now.part.moment] = host.stage.pieces
                }
            }
            XCTAssertEqual(first.count, loop.parts.count, name)
            // Told once per change, in order.
            for (i, moment) in parts.enumerated() { XCTAssertEqual(moment, loop.parts[i % loop.parts.count].moment, name) }
            XCTAssertGreaterThanOrEqual(parts.count, 3 * loop.parts.count, name)

            director.clear()
            XCTAssertEqual(host.stage.pieces, rest, "\(name) left a piece off its square")
            XCTAssertEqual(host.open, [], name)
            XCTAssertEqual(host.raised, [:], name)
            XCTAssertEqual(host.mood, EffectMood(), name)
            XCTAssertFalse(host.clockRuns, name)
        }
        XCTAssertGreaterThan(moved, 1000, "the clips have to move pieces for this test to mean anything")
    }

    func testHoldingReleasingAndPausing() throws {
        let (host, _) = board("doubleTime"), director = EffectDirector(host: host, reduceMotion: true)
        var parts: [EffectMoment] = []
        director.loopWatcher = { parts.append($0) }
        director.loop = EffectLoopState(card: "doubleTime", isRunning: false)
        director.settled(moving: false)
        XCTAssertFalse(host.clockRuns, "a paused loop shows its first picture and waits")
        director.loop = EffectLoopState(card: "doubleTime", held: .use)
        XCTAssertTrue(host.clockRuns)
        for _ in 0..<200 { director.tick(0.05) }
        XCTAssertEqual(parts, [.pick, .use])
        XCTAssertFalse(director.isBusy)
        director.loop = EffectLoopState(card: "doubleTime")
        director.tick(0.05)
        XCTAssertEqual(parts, [.pick, .use, .pick], "All starts from the beginning")
        director.loop?.isRunning = false
        XCTAssertFalse(host.clockRuns)
    }

    /// The app starts the clock when the board has faded in.
    func testWaitsOnTheFirstPictureAndMissesNothing() {
        for loop in loops {
            let (late, _) = board(loop.card), (now, _) = board(loop.card), name = loop.card.rawValue
            let waiting = EffectDirector(host: late), running = EffectDirector(host: now)
            var parts: [EffectMoment] = []
            waiting.loopWatcher = { parts.append($0) }
            waiting.loop = EffectLoopState(card: loop.card, isRunning: false)
            running.loop = EffectLoopState(card: loop.card)
            for director in [waiting, running] { director.settled(moving: false) }
            XCTAssertEqual(parts, [loop.parts[0].moment], "\(name): the first picture is drawn while the loop waits")
            for _ in 0..<50 { waiting.tick(0.05) }
            XCTAssertEqual(late.stage.pieces, now.stage.pieces, name)
            XCTAssertFalse(late.clockRuns, name)

            waiting.loop?.isRunning = true
            XCTAssertTrue(late.clockRuns, name)
            for _ in 0..<20 {
                for director in [waiting, running] { director.tick(0.04) }
                XCTAssertEqual(late.stage.pieces, now.stage.pieces, "\(name) starts at its first second")
            }
        }
    }

    func testLeavesTheMatchMemoryAlone() {
        let memory = EffectMemory(), match = UUID(), use = EffectMemory.Use(card: "doubleTime", owner: .white)
        memory.enter(match)
        _ = memory.repeats(in: [use])
        // One rough clip and a second one under way: any frame counted by the loop would end it.
        for _ in 0..<20 { memory.frame(0.05, running: true) }
        memory.frame(0.05, running: false)
        for _ in 0..<20 { memory.frame(0.05, running: true) }

        let (host, controller) = board("recombobulator")
        let director = EffectDirector(host: host, memory: memory)
        director.loop = EffectLoopState(card: "recombobulator")
        director.update(match: controller.setup.id, batch: controller.animationBatch, projection: controller.projection, held: false)
        director.settled(moving: false)
        for _ in 0..<400 { director.tick(0.05) }
        director.clear()

        XCTAssertFalse(memory.isRough)
        XCTAssertTrue(memory.changed.isEmpty)
        XCTAssertEqual(memory.repeats(in: [use]), [use], "the match still knows its first use")
        memory.frame(0.05, running: false)
        XCTAssertTrue(memory.isRough, "the match's own frames still count")
    }
}
