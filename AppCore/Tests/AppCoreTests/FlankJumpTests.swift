import ChessCore
import XCTest
@testable import AppCore

/// The Rook's jump over a friend: always the full one, and never through the piece it jumps.
/// Heights and widths of the pieces come from `EffectPiece.tall` and `EffectPiece.foot`, which follow
/// the board's piece scales (`ChessBoard3DView`, `pieceScale(for:)`).
@MainActor
final class FlankJumpTests: XCTestCase {
    @MainActor
    private final class Host: EffectHost {
        let stage: EffectStage
        var posed: [PieceID: EffectPiece] = [:]
        init(_ stage: EffectStage) { self.stage = stage }
        func effectStage() -> EffectStage? { stage }
        func effectCamera() -> (eye: SIMD3<Float>, pitch: Float) { ([0, 3.5, 1.3], 1.2) }
        func effectMarkers() -> [SIMD2<Float>] { [] }
        func show(_ canvas: EffectCanvas, mood: EffectMood) {}
        func pose(_ pieces: [EffectPiece], open: Set<Square>) { for piece in pieces { posed[piece.id] = piece } }
        func restore(_ pieces: Set<PieceID>) { for id in pieces { posed[id] = nil } }
        func runClock(_ on: Bool) {}
        func endMood() {}
    }

    private static let friends: [PieceKind] = [.pawn, .knight, .bishop, .rook, .queen, .king]
    private static let rook = PieceID(1), friend = PieceID(2), foe = PieceID(3)

    /// A Rook on the first square of a file or rank, a friend `k` squares away and perhaps a foe on the target.
    private func scene(_ kind: PieceKind, distance n: Int, friend k: Int, alongRank: Bool = false, foe: PieceKind? = nil,
                       viewer: PlayerColor = .white) -> (stage: EffectStage, from: Square, to: Square) {
        func square(_ i: Int) -> Square { alongRank ? Square(file: i, rank: 3)! : Square(file: 3, rank: i)! }
        var stage = EffectStage(owner: .white, viewer: viewer, pieces: [], facts: EffectFacts())
        func put(_ id: PieceID, _ kind: PieceKind, _ color: PlayerColor, _ i: Int) {
            let at = stage.xz(square(i))
            stage.pieces.append(EffectPiece(id: id, kind: kind, color: color, x: at.x, z: at.y))
        }
        put(Self.rook, .rook, .white, 0)
        put(Self.friend, kind, .white, k)
        if let foe { put(Self.foe, foe, .black, n) }
        return (stage, square(0), square(n))
    }

    /// Air between the Rook's lowest edge and the friend's head while one stands over the other; nil when their feet do not overlap.
    private func gap(_ stage: EffectStage) throws -> Float? {
        let rook = stage.pieces[try XCTUnwrap(stage.index(Self.rook))], friend = stage.pieces[try XCTUnwrap(stage.index(Self.friend))]
        let apart = Fx.length([rook.x - friend.x, 0, rook.z - friend.z])
        guard apart < rook.foot * rook.scale + friend.foot * friend.scale else { return nil }
        let tilt = max(abs(rook.rx), abs(rook.rz))
        return rook.y - rook.foot * Fx.sine(tilt) - (friend.y + friend.tall * friend.scale * friend.scaleY)
    }

    /// The smallest gap over a whole clip.
    private func tightest(_ clip: EffectClip, _ cue: EffectCue, _ start: EffectStage) throws -> Float {
        var least = Float.infinity
        for i in 0...100 {
            var stage = start, canvas = EffectCanvas()
            stage.owner = cue.owner
            clip.pose(&canvas, &stage, cue, clip.length * Float(i) / 100)
            if let gap = try gap(stage) { least = min(least, gap) }
        }
        return least
    }

    private func use(_ from: Square, _ to: Square) -> EffectCue {
        EffectCue("flankGuard", .use, owner: .white, step: 0, piece: Self.rook, from: from, to: to)
    }

    /// Plays one jump through the director: how long it takes to land and how high the Rook goes.
    private func jump(_ director: EffectDirector, _ host: Host, _ cue: EffectCue) throws -> (lands: Float, top: Float) {
        director.play([cue])
        let lands = try XCTUnwrap(director.carry(step: 0))
        var top: Float = 0
        for _ in 0..<60 {
            director.tick(0.01)
            top = max(top, host.posed[Self.rook]?.y ?? 0)
        }
        director.landed(step: 0)
        director.settled(moving: false)
        for _ in 0..<10 { director.tick(0.05) }
        XCTAssertFalse(director.isRunning)
        return (lands, top)
    }

    // MARK: Always the full jump

    func testTheSecondJumpOfAMatchIsTheFullOne() throws {
        let (stage, from, to) = scene(.pawn, distance: 5, friend: 3), host = Host(stage)
        let director = EffectDirector(host: host)
        for turn in 1...3 {
            let seen = try jump(director, host, use(from, to))
            XCTAssertEqual(seen.lands, 0.36, accuracy: 1e-4, "jump \(turn)")
            XCTAssertGreaterThan(seen.top, 0.28, "jump \(turn)")
        }
    }

    func testCalmPlaysTheFullJump() throws {
        let (stage, from, to) = scene(.pawn, distance: 5, friend: 3), host = Host(stage)
        let seen = try jump(EffectDirector(host: host, level: .calm), host, use(from, to))
        XCTAssertEqual(seen.lands, 0.36, accuracy: 1e-4)
        XCTAssertGreaterThan(seen.top, 0.28)
    }

    // MARK: Never through the friend

    func testTheRookClearsEveryFriendFromEveryDistance() throws {
        for calm in [false, true] {
            var through: [String] = []
            for n in 2...7 {
                for k in 1..<n {
                    for kind in Self.friends {
                        let side = (n + k) % 2 == 0, (stage, from, to) = scene(kind, distance: n, friend: k, alongRank: side, viewer: side ? .black : .white)
                        let clip = try XCTUnwrap(EffectTimeline(calm: calm).clip(for: use(from, to)))
                        let gap = try tightest(clip, use(from, to), stage)
                        XCTAssertLessThan(gap, 1, "they never met: \(kind) \(k)/\(n)")
                        if gap <= 0 { through.append("\(kind) \(k)/\(n): \(gap)") }
                    }
                }
            }
            XCTAssertEqual(through.count, 0, "calm \(calm), of 126: \(through.prefix(8))")
        }
    }

    /// The shield throws the Rook back to where it came from, so it crosses the friend twice.
    private func shieldBreak(_ foe: PieceKind, glass: Bool, calm: Bool = false, distances: [Int] = Array(2...7)) throws -> [String] {
        var through: [String] = []
        for n in distances {
            for k in 1..<n {
                for kind in Self.friends {
                    let (stage, from, to) = scene(kind, distance: n, friend: k, foe: foe)
                    var hit = StepEvent(mover: .white, move: Move(from: from, to: to, motion: .jump, origin: .augment("flankGuard")),
                                        pieceID: Self.rook, pieceKind: .rook, landedOn: from)
                    (hit.shieldAbsorbed, hit.shieldedPiece) = (true, Self.foe)
                    var facts = EffectFacts()
                    if glass { facts.glass[Self.foe] = 6 }
                    let cue = try XCTUnwrap(EffectTracker.moves([hit], effects: [], before: facts, after: EffectFacts()).first)
                    XCTAssertEqual(cue.card, glass ? "glassCannon" : "sanctuaryTiles")
                    let clip = try XCTUnwrap(EffectTimeline(calm: calm).clip(for: cue))
                    let gap = try tightest(clip, cue, stage)
                    if gap <= 0 { through.append("\(kind) \(k)/\(n): \(gap)") }
                    // It ends at home, upright, and the friend stands up again.
                    var end = stage, canvas = EffectCanvas()
                    end.owner = cue.owner
                    clip.pose(&canvas, &end, cue, clip.length)
                    let rook = end.pieces[0], friend = end.pieces[1], home = stage.xz(from)
                    XCTAssertEqual(abs(rook.x - home.x) + abs(rook.y) + abs(rook.z - home.y) + abs(rook.rx) + abs(rook.rz), 0, accuracy: 1e-3)
                    XCTAssertEqual(friend.scaleY, 1, accuracy: 1e-3)
                    XCTAssertEqual(friend.scale, 1, accuracy: 1e-3)
                }
            }
        }
        return through
    }

    func testAJumpIntoASanctuaryShieldClearsTheFriend() throws {
        let through = try shieldBreak(.knight, glass: false)
        XCTAssertEqual(through.count, 0, "of 126: \(through.prefix(8))")
    }

    func testAJumpIntoGlassArmourClearsTheFriend() throws {
        for calm in [false, true] {
            let through = try shieldBreak(.bishop, glass: true, calm: calm, distances: calm ? [2, 7] : Array(2...7))
            XCTAssertEqual(through.count, 0, "calm \(calm): \(through.prefix(8))")
        }
    }

    // MARK: The same jump on a board without clips

    /// The move that ends a match is drawn by the board: the Rook goes along `FlankJump.steps` straight pieces of the same way.
    func testTheStraightPiecesOfTheLastMoveClearTheFriend() throws {
        for n in 2...7 {
            for k in 1..<n {
                for kind in Self.friends {
                    let (stage, from, to) = scene(kind, distance: n, friend: k)
                    let jump = try XCTUnwrap(FlankJump(from: stage.xz(from), to: stage.xz(to), owner: .white, pieces: stage.pieces))
                    XCTAssertEqual(jump.friend, Self.friend)
                    let stops = (0...FlankJump.steps).map { step in
                        let t = FlankJump.lands * Float(step) / Float(FlankJump.steps)
                        return (rook: jump.rook(t), duck: jump.duck(t))
                    }
                    XCTAssertEqual(stops[0].rook.at.y, 0)
                    XCTAssertEqual(try XCTUnwrap(stops.last).rook.at.y, 0, accuracy: 1e-4)
                    for (a, b) in zip(stops, stops.dropFirst()) {
                        for part in 0...10 {
                            let u = Float(part) / 10, duck = Fx.lerp(a.duck, b.duck, u)
                            var now = stage
                            now.pieces[0].at = a.rook.at + (b.rook.at - a.rook.at) * u
                            (now.pieces[0].rx, now.pieces[0].rz) = (Fx.lerp(a.rook.tilt.x, b.rook.tilt.x, u), Fx.lerp(a.rook.tilt.y, b.rook.tilt.y, u))
                            (now.pieces[1].scale, now.pieces[1].scaleY) = (FlankJump.wide(duck), FlankJump.low(duck))
                            if let gap = try gap(now) { XCTAssertGreaterThan(gap, 0, "\(kind) \(k)/\(n)") }
                        }
                    }
                }
            }
        }
    }

    func testOnlyAnOwnPieceOnTheWayIsJumped() throws {
        let (stage, from, to) = scene(.pawn, distance: 5, friend: 3)
        var foes = stage.pieces
        foes[1] = EffectPiece(id: Self.friend, kind: .pawn, color: .black, x: foes[1].x0, z: foes[1].z0)
        let free = try XCTUnwrap(FlankJump(from: stage.xz(from), to: stage.xz(to), owner: .white, pieces: foes))
        XCTAssertNil(free.friend)
        XCTAssertEqual(free.duck(0.2), 0)
        XCTAssertNil(FlankJump(from: stage.xz(from), to: stage.xz(from), owner: .white, pieces: stage.pieces), "a Rook that stays does not jump")
    }
}
