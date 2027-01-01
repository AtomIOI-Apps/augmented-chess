import ChessCore

/// Flank Guard's jump: the Rook's way over the piece it jumps, and how far that piece ducks.
/// The effect clips and the board's own slow last move share it, so the Rook never goes through its friend.
/// Pure numbers; every time is in seconds since the start of the jump.
public struct FlankJump: Equatable, Sendable {
    /// The Rook leaves the board, lands, and its highest point.
    static let takeOff: Float = 0.03
    static let airTime: Float = 0.33
    static let height: Float = 0.30
    public static let lands: Float = 0.36
    /// Where in the air a shield stops the Rook: just above the target, coming down.
    private static let contact: Float = 0.88
    /// The second a shield is hit, and the second the Rook is home again.
    static let hits: Float = takeOff + contact * airTime
    static let home: Float = hits + 0.36
    /// How long the friend needs to crouch and to stand up again.
    private static let crouch: Float = 0.08
    static let rise: Float = 0.10
    /// Straight pieces of the way that a board without clips moves the Rook along.
    public static let steps = 12

    public let from: SIMD2<Float>, to: SIMD2<Float>
    /// The piece it jumps.
    public let friend: PieceID?
    /// The part of the flight 0...1 in which Rook and friend stand over each other.
    private let over: ClosedRange<Float>?

    /// `pieces` as they stand before the move. Nil when the Rook does not leave its square.
    public init?(from: SIMD2<Float>, to: SIMD2<Float>, owner: PlayerColor, pieces: [EffectPiece]) {
        let d = to - from, square = d.x * d.x + d.y * d.y
        guard square > 1e-6 else { return nil }
        (self.from, self.to) = (from, to)
        // The own piece strictly between the two ends of the way.
        let jumped = pieces.first { piece in
            guard piece.color == owner, piece.show else { return false }
            let q = SIMD2<Float>(piece.x0, piece.z0) - from, along = (q.x * d.x + q.y * d.y) / square, off = q - d * along
            return along > 0.01 && along < 0.99 && abs(off.x) + abs(off.y) < 0.01
        }
        friend = jumped?.id
        over = jumped.map { piece in
            let q = SIMD2<Float>(piece.x0, piece.z0) - from, along = (q.x * d.x + q.y * d.y) / square
            let rook = EffectPiece(id: piece.id, kind: .rook, color: owner, x: 0, z: 0)
            let reach = (rook.foot + piece.foot * Self.wide(1)) / square.squareRoot()
            return Self.when(along - reach)...Self.when(along + reach)
        }
    }

    /// The part of the flight at which the Rook has gone the share `v` of the way.
    private static func when(_ v: Float) -> Float {
        var a: Float = 0, b: Float = 1
        for _ in 0..<16 {
            let middle = (a + b) / 2
            if Fx.io(middle) < v { a = middle } else { b = middle }
        }
        return (a + b) / 2
    }

    /// Straight up and straight down at the ends, long at the top: a friend next to either end is cleared too.
    func place(_ u: Float) -> SIMD3<Float> {
        let u = Fx.clamp(u), at = from + (to - from) * Fx.io(u), edge = (2 * u - 1) * (2 * u - 1)
        return [at.x, Self.height * (1 - edge * edge), at.y]
    }
    static func flown(_ t: Float) -> Float { Fx.clamp((t - takeOff) / airTime) }

    /// The turns that lean the Rook by `lean` along its way.
    private func turn(_ lean: Float) -> SIMD2<Float> {
        let way = to - from, length = (way.x * way.x + way.y * way.y).squareRoot()
        return [way.y / length * lean, -way.x / length * lean]
    }

    /// Where the Rook is at `t`, and its turns about x and z: nose up, then nose down.
    public func rook(_ t: Float) -> (at: SIMD3<Float>, tilt: SIMD2<Float>) {
        let u = Self.flown(t)
        return (place(u), turn(u < 1 ? 0.5 * Fx.sine(Fx.tau * u) : 0))
    }

    /// How deep the friend ducks, 0...1: down before the Rook comes, up when it is past.
    public func duck(_ t: Float) -> Float {
        guard let over else { return 0 }
        return min(down(t, over), 1 - Fx.io(Fx.clamp((t - Self.takeOff - Self.airTime * over.upperBound) / Self.rise)))
    }
    private func down(_ t: Float, _ over: ClosedRange<Float>) -> Float {
        let meets = Self.takeOff + Self.airTime * over.lowerBound, starts = max(0, meets - Self.crouch)
        return Fx.io(Fx.clamp((t - starts) / (meets - starts)))
    }

    /// The same for a jump that a shield throws back: over the friend, onto the shield, and all the way home.
    func thrown(_ t: Float) -> (at: SIMD3<Float>, tilt: SIMD2<Float>) {
        guard t > Self.hits else { return rook(t) }
        let back = Fx.seg(t, Self.hits, Self.home), start: Float = 0.5 * Fx.sine(Fx.tau * Self.contact)
        return (place(Self.contact * (1 - back)), turn(back < 1 ? start * (1 - back) + 0.42 * Fx.bell(back) : 0))
    }
    func thrownDuck(_ t: Float) -> Float {
        guard let over else { return 0 }
        let past = Self.hits + (Self.home - Self.hits) * (1 - over.lowerBound / Self.contact)
        return min(down(t, over), 1 - Fx.io(Fx.clamp((t - past) / Self.rise)))
    }

    /// Size and height of a friend that ducks by `d`.
    public static func wide(_ d: Float) -> Float { 1 + 0.22 * d }
    public static func low(_ d: Float) -> Float { 1 - 0.55 * d }
}

extension EffectStage {
    /// The jump of the piece `i` to `target`, over whatever friend stands between.
    func flankJump(_ i: Int, to target: SIMD2<Float>) -> FlankJump? {
        FlankJump(from: [pieces[i].x0, pieces[i].z0], to: target, owner: pieces[i].color, pieces: pieces)
    }

    /// Poses the Rook `i` and the friend it jumps. `thrown`: a shield on the target throws the Rook back.
    mutating func pose(_ jump: FlankJump, rook i: Int, _ t: Float, thrown: Bool = false) {
        let now = thrown ? jump.thrown(t) : jump.rook(t), duck = thrown ? jump.thrownDuck(t) : jump.duck(t)
        pieces[i].at = now.at
        (pieces[i].rx, pieces[i].rz) = (now.tilt.x, now.tilt.y)
        if let j = index(jump.friend), duck > 0 { (pieces[j].scale, pieces[j].scaleY) = (FlankJump.wide(duck), FlankJump.low(duck)) }
    }
}
