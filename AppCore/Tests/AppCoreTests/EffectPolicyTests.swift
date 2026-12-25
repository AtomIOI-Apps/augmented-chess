import ChessCore
import XCTest
@testable import AppCore

@MainActor
final class EffectPolicyTests: XCTestCase {
    @MainActor
    private final class Host: EffectHost {
        var canvas = EffectCanvas()
        func effectStage() -> EffectStage? { EffectStage(owner: .white, viewer: .white, pieces: [], facts: EffectFacts()) }
        func effectCamera() -> (eye: SIMD3<Float>, pitch: Float) { ([0, 3.5, 1.3], 1.2) }
        func effectMarkers() -> [SIMD2<Float>] { [] }
        func show(_ canvas: EffectCanvas, mood: EffectMood) { self.canvas = canvas }
        func pose(_ pieces: [EffectPiece], open: Set<Square>) {}
        func restore(_ pieces: Set<PieceID>) {}
        func runClock(_ on: Bool) {}
        func endMood() {}
    }

    /// A card whose clips say which one they are by their number of copies.
    private let card: AugmentID = "sixfoldCheck"
    private func cards(use: Float = 0.3) -> [AugmentID: CardEffects] {
        func clip(_ copies: Int, _ length: Float = 0.3) -> EffectClip {
            EffectClip(length: length) { k, _, _, _ in for _ in 0..<copies { k.add(.ball, .gold(), 0, 0.1, 0, 0.01) } }
        }
        return [card: CardEffects(id: card, clips: [.pick: clip(1), .use: clip(2, use), .echo: clip(3), .extra("sixth"): clip(4, use)],
                                  demo: EffectDemo(fen: "4k3/8/8/8/8/8/8/4K3 w - - 0 1", stills: [], cue: { EffectCue("sixfoldCheck", $0, owner: .white) }))]
    }

    /// Plays the cues and tells which clip was drawn first.
    private func shown(_ director: EffectDirector, _ host: Host, _ moment: EffectMoment, _ owner: PlayerColor = .white, steps: Int = 1) -> Int {
        director.play((0..<steps).map { EffectCue(card, moment, owner: owner, step: moment == .pick ? nil : $0) })
        if moment == .pick { director.settled(moving: false) } else { director.landed(step: 0) }
        let copies = host.canvas.batches.first?.copies.count ?? 0
        for _ in 0..<30 { director.tick(0.05) }
        return copies
    }

    private func projection() -> (MatchProjection, MoveAnimationBatch) {
        let controller = MatchController(setup: .effectGallery(EffectRegistry.gallery[0]), settings: GameSettings())
        return (controller.projection, controller.animationBatch)
    }

    func testFirstUseInFullThenEchoes() {
        let host = Host(), memory = EffectMemory(), match = UUID(), (projection, batch) = projection()
        let director = EffectDirector(host: host, memory: memory, cards: cards())
        director.update(match: match, batch: batch, projection: projection, held: false)
        XCTAssertEqual(shown(director, host, .pick), 1)
        XCTAssertEqual(shown(director, host, .use, .white), 2)
        XCTAssertEqual(shown(director, host, .use, .black), 2, "each player has a first time")
        XCTAssertEqual(shown(director, host, .use, .white), 3)
        XCTAssertEqual(shown(director, host, .use, .black), 3)
        XCTAssertEqual(shown(director, host, .pick), 1, "picks are always full")
        XCTAssertEqual(shown(director, host, .extra("sixth")), 4)

        // Away and back, and a board built again: still the same match.
        director.suspend()
        director.update(match: match, batch: batch, projection: projection, held: false)
        XCTAssertEqual(shown(director, host, .use), 3)
        let again = EffectDirector(host: host, memory: memory, cards: cards())
        again.update(match: match, batch: batch, projection: projection, held: false)
        XCTAssertEqual(shown(again, host, .use), 3)
        // A rejoin sets the match up anew, but it is the same one.
        again.update(match: UUID(), lasting: match, batch: batch, projection: projection, held: false)
        XCTAssertEqual(shown(again, host, .use), 3)
        again.update(match: UUID(), batch: batch, projection: projection, held: false)
        XCTAssertEqual(shown(again, host, .use), 2, "a new match starts over")
    }

    func testBothHalvesOfOneActionAreItsFirstUse() {
        let host = Host(), director = EffectDirector(host: host, cards: cards())
        director.play([EffectCue(card, .use, owner: .white, step: 0), EffectCue(card, .use, owner: .white, step: 1)])
        director.landed(step: 0)
        director.tick(0.05)
        director.landed(step: 1)
        XCTAssertEqual(host.canvas.batches.first?.copies.count, 4, "two full clips of two")
    }

    func testLevels() {
        for setting in EffectSetting.allCases {
            for lowPower in [false, true] {
                for heat in EffectHeat.allCases {
                    XCTAssertEqual(EffectLevel.of(setting: setting, lowPower: lowPower, heat: heat, reduceMotion: true), .still)
                    let level = EffectLevel.of(setting: setting, lowPower: lowPower, heat: heat, reduceMotion: false)
                    switch heat {
                    case .critical: XCTAssertEqual(level, .still)
                    case .serious: XCTAssertEqual(level, .calm)
                    case .nominal, .fair: XCTAssertEqual(level, setting == .full && !lowPower ? .full : .calm)
                    }
                }
            }
        }
    }

    func testALevelChangeWaitsForTheClip() {
        let host = Host(), director = EffectDirector(host: host, cards: cards())
        director.play([EffectCue(card, .use, owner: .white, step: 0)])
        director.landed(step: 0)
        director.level = .still
        XCTAssertFalse(host.canvas.reduceMotion)
        for _ in 0..<10 { director.tick(0.05) }
        XCTAssertTrue(host.canvas.reduceMotion)
        director.level = .calm
        XCTAssertTrue(host.canvas.calm)
        XCTAssertFalse(host.canvas.reduceMotion)
        XCTAssertEqual(shown(director, host, .use, .black), 3, "calm takes the short form")
        director.level = .full
        XCTAssertFalse(host.canvas.calm)
    }

    func testTwoRoughClipsCalmTheRestOfTheMatch() {
        let host = Host(), memory = EffectMemory(), (projection, batch) = projection()
        let director = EffectDirector(host: host, memory: memory, cards: cards(use: 0.8))
        director.update(match: UUID(), batch: batch, projection: projection, held: false)
        func clip(_ frame: Double) {
            director.play([EffectCue(card, .extra("sixth"), owner: .white, step: 0)])
            director.landed(step: 0)
            for _ in 0..<Int(1 / frame) { director.tick(frame) }
        }
        clip(1.0 / 60)
        clip(0.03)
        XCTAssertFalse(host.canvas.calm)
        clip(0.03)
        XCTAssertTrue(host.canvas.calm)
        director.update(match: UUID(), batch: batch, projection: projection, held: false)
        director.drawFrame()
        XCTAssertFalse(host.canvas.calm)
    }

    func testOldSettingsStillLoad() throws {
        var settings = GameSettings()
        XCTAssertEqual(settings.effects, .full)
        settings.effects = .calm
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(GameSettings.self, from: data).effects, .calm)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(old.removeValue(forKey: "effects3D") as? String, "calm")
        old["haptics"] = false
        let loaded = try JSONDecoder().decode(GameSettings.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(loaded.effects, .full)
        XCTAssertFalse(loaded.haptics)
    }
}
