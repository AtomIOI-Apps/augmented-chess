import ChessCore

/// The losing king and the way it topples when a match ends by king capture (or checkmate).
public struct KingFall: Equatable, Sendable {
    public let king: Piece
    public let square: Square
    /// Board direction the king tips towards, each -1, 0 or 1 (never both 0).
    public let fileStep: Int
    public let rankStep: Int

    public struct Keyframe: Equatable, Sendable {
        public let degrees: Double
        public let duration: Double
    }

    /// Falls flat, rebounds a little, settles.
    public static let keyframes = [
        Keyframe(degrees: 90, duration: 0.34),
        Keyframe(degrees: 78, duration: 0.11),
        Keyframe(degrees: 90, duration: 0.10),
    ]

    /// The 2D board only tips sideways: file direction (-1 or 1) of the freer side.
    public let sideStep: Int

    private struct Step: Equatable {
        let file: Int
        let rank: Int
    }

    /// The 8 directions in ring order, so neighbours in the list are 45 degrees apart.
    private static let ring = [
        Step(file: 0, rank: 1), Step(file: 1, rank: 1), Step(file: 1, rank: 0), Step(file: 1, rank: -1),
        Step(file: 0, rank: -1), Step(file: -1, rank: -1), Step(file: -1, rank: 0), Step(file: -1, rank: 1),
    ]

    /// A lying king covers the next two squares. It falls away from the attacker if both are free, else
    /// the nearest direction to that with both free, else with the first one free, else away regardless.
    public init(king: Piece, square: Square, attackedFrom attacker: Square, occupied: Set<Square> = []) {
        self.king = king
        self.square = square

        func onBoard(_ step: Step, _ count: Int) -> Bool {
            (0...7).contains(square.file + count * step.file) && (0...7).contains(square.rank + count * step.rank)
        }
        func isFree(_ step: Step, _ count: Int) -> Bool {
            guard onBoard(step, count) else { return false }
            let index = (square.rank + count * step.rank) * 8 + square.file + count * step.file
            return !occupied.contains(Square(index: index))
        }

        let away = Step(file: (square.file - attacker.file).signum(), rank: (square.rank - attacker.rank).signum())
        var file = onBoard(Step(file: away.file, rank: 0), 2) ? away.file : 0
        let rank = onBoard(Step(file: 0, rank: away.rank), 2) ? away.rank : 0
        let inward = square.file < 4 ? 1 : -1
        if file == 0, rank == 0 { file = inward }
        let preferred = Step(file: file, rank: rank)

        // Nearest to "away" first; ring order settles ties.
        let origin = Self.ring.firstIndex(of: away) ?? Self.ring.firstIndex(of: preferred) ?? 0
        func turn(_ index: Int) -> Int {
            let distance = abs(index - origin)
            return min(distance, 8 - distance)
        }
        let order = Self.ring.indices.sorted { (turn($0), $0) < (turn($1), $1) }
        let candidates = [preferred] + order.map { Self.ring[$0] }.filter { $0 != preferred }

        let choice = candidates.first { isFree($0, 1) && isFree($0, 2) }
            ?? candidates.first { isFree($0, 1) && onBoard($0, 2) }
            ?? candidates.first { isFree($0, 1) }
            ?? preferred
        fileStep = choice.file
        rankStep = choice.rank

        func freeSquares(_ side: Int) -> Int {
            let step = Step(file: side, rank: 0)
            guard isFree(step, 1) else { return 0 }
            return isFree(step, 2) ? 2 : 1
        }
        let side = preferred.file != 0 ? preferred.file : inward
        sideStep = freeSquares(-side) > freeSquares(side) ? -side : side
    }

    /// The fallen king after `events` ended the match against `loser`. A captured king is no longer
    /// in the projection, so it comes from the capture event.
    public static func find(loser: PlayerColor, events: [StepEvent], squares: [SquareView]) -> KingFall? {
        let captures = events.filter { $0.captured?.color == loser && !$0.shieldAbsorbed }
        let blocked = squares.filter { $0.piece != nil || $0.tile.kind == .void || $0.tile.kind == .ghost }
        let occupied = Set(blocked.map(\.square))
        if let event = captures.last(where: { $0.captured?.kind == .king }), let king = event.captured {
            return KingFall(king: king, square: event.capturedOn ?? event.landedOn, attackedFrom: event.move.from,
                            occupied: occupied)
        }
        if let view = squares.first(where: { $0.piece?.kind == .king && $0.piece?.color == loser }), let king = view.piece {
            return KingFall(king: king, square: view.square, attackedFrom: events.last?.landedOn ?? view.square,
                            occupied: occupied)
        }
        // A royal piece other than the king was taken.
        guard let event = captures.last, let piece = event.captured else { return nil }
        return KingFall(king: piece, square: event.capturedOn ?? event.landedOn, attackedFrom: event.move.from,
                            occupied: occupied)
    }
}

extension EndReason {
    /// The losing King falls over on the board.
    var fellsKing: Bool { self == .checkmate || self == .kingCaptured }
}

/// Timing of the moments between the end of the game and the result screen, in seconds.
public struct FinishSequence: Equatable, Sendable {
    /// Duration multiplier for the final move of a checkmate or king-capture finish (half speed).
    public static let slowMotion: Double = 2
    /// Camera dolly towards the losing king; starts with the final move.
    public static let dollyDuration: Double = 0.9
    /// When the briar around a mated King has closed and he falls.
    public static let briarFallDelay: Double = 0.6
    /// How much of the way to the losing king the 3D camera goes.
    public static let dollyFraction: Double = 0.2

    /// The checkmate sound and rumble play.
    public let kingFalls: Bool
    /// Longest wait for the board to report the final landing (0 = don't wait).
    public let landingTimeout: Double
    /// Sound, rumble and flash, counted from the landing.
    public let impactDelay: Double
    public let flashes: Bool
    /// The result appears this long after the landing.
    public let resultDelay: Double
    /// The King stands this long after the landing, while the briar closes around him.
    public let fallDelay: Double
    /// The board shows the winning flower or the roses first; a tap on it opens the result at once.
    public let tapOpensResult: Bool

    /// `fullEffects`: the 3D board is on screen and shows its effects at the full level.
    /// `briar`: the 3D board covers a mated King in roses.
    public init(reason: EndReason, steps: Int, reduceMotion: Bool, fullEffects: Bool = false, briar: Bool = false) {
        let blooms = briar && reason == .checkmate && !reduceMotion
        tapOpensResult = blooms || reason == .sixfoldCheck && fullEffects && !reduceMotion
        kingFalls = reason.fellsKing
        flashes = kingFalls && !reduceMotion && !blooms
        fallDelay = blooms ? Self.briarFallDelay : 0
        impactDelay = blooms ? Self.briarFallDelay + 0.34 : kingFalls ? 0.12 : 0
        switch reason {
        case .checkmate, .kingCaptured:
            landingTimeout = 0.6 + Double(max(steps, 1)) * 1.2
            resultDelay = reduceMotion ? 0.8 : blooms ? 2.6 : 1.35
        case .resignation, .drawAgreed, .abandoned:
            landingTimeout = 0
            resultDelay = 0.35
        case .sixfoldCheck where tapOpensResult:
            landingTimeout = 0.6 + Double(max(steps, 1)) * 0.6
            resultDelay = 2
        case .timeout, .stalemate, .sixfoldCheck, .moveLimit,
             .repetition, .fiftyMoves, .insufficientMaterial, .timeoutDraw:
            landingTimeout = 0
            resultDelay = 0.55
        }
    }

    /// The step whose landing takes the king; the last step when none does.
    public static func impactStep(_ events: [StepEvent]) -> Int {
        events.lastIndex { $0.captured?.kind == .king && !$0.shieldAbsorbed } ?? max(0, events.count - 1)
    }
}

/// Start times of the result screen's parts.
public enum ResultCeremony {
    public enum Part: Int, CaseIterable, Sendable {
        case emblem, title, laurel, pills, rating, bar, buttons
    }

    public static func cadence(loss: Bool) -> Double { loss ? 0.15 : 0.12 }

    public static func delay(_ part: Part, loss: Bool) -> Double { Double(part.rawValue) * cadence(loss: loss) }
}

/// The rating change counting from 0 to its final value.
public enum RatingCountUp {
    public static let duration: Double = 0.8
    public static let maxTicks = 12

    /// Values in order, evenly spaced over `duration`; the last one is `delta`. Empty when nothing changed.
    public static func values(delta: Int) -> [Int] {
        let count = min(abs(delta), maxTicks)
        guard count > 0 else { return [] }
        return (1...count).map { delta * $0 / count }
    }

    /// Pause before each value.
    public static func interval(delta: Int) -> Double { duration / Double(max(1, min(abs(delta), maxTicks))) }

    /// The badge art changes for the better.
    public static func isRankUp(before: Int, after: Int) -> Bool {
        Rank(rating: after).tier.rawValue > Rank(rating: before).tier.rawValue
    }

    /// Where the rating bar starts filling: the old spot, or the end it wrapped around from.
    public static func barStart(before: Int, after: Int) -> Double {
        let old = Rank(rating: before), new = Rank(rating: after)
        if old.divisionFloor == new.divisionFloor { return old.progress }
        return after > before ? 0 : 1
    }
}

public enum WinStreak {
    /// The flame pulses once when a visible streak (2+) has grown since the player last saw it.
    public static func shouldPulse(seen: Int?, current: Int) -> Bool {
        guard let seen else { return false }
        return current >= 2 && current > seen
    }
}

public enum DraftCountdown {
    public static let urgentMs = 5_000

    /// 1 at rest; under 5 s it jumps to 1.18 at each new second and eases back.
    public static func pulse(remainingMs: Int) -> Double {
        guard remainingMs > 0, remainingMs < urgentMs else { return 1 }
        let left = Double((remainingMs - 1) % 1000 + 1) / 1000
        return 1 + 0.18 * left * left
    }

    /// Sound for a newly reached second.
    public static func cue(second: Int) -> TimedCue? {
        switch second {
        case 4, 5: TimedCue(cue: .clockTick, delay: 0)
        case 2, 3: TimedCue(cue: .countdown, delay: 0)
        case 1: TimedCue(cue: .countdown, delay: 0, pitch: 1.12)
        default: nil
        }
    }
}

/// A short deterministic confetti burst in unit coordinates (x and y both relative to the width).
public struct ConfettiPiece: Equatable, Sendable {
    public static let duration: Double = 1.6
    public static let limit = 120

    public let vx: Double
    public let vy: Double
    public let spin: Double
    public let size: Double
    public let color: Int

    public static func burst(count: Int = limit, seed: UInt64 = 7) -> [ConfettiPiece] {
        var state = seed
        func unit() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var x = state
            x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
            x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
            x ^= x >> 31
            return Double(x % 100_000) / 100_000
        }
        return (0..<min(max(count, 0), limit)).map { i in
            ConfettiPiece(vx: (unit() - 0.5) * 1.5, vy: -0.25 - unit() * 0.85,
                          spin: (unit() - 0.5) * 14, size: 0.012 + unit() * 0.012, color: i)
        }
    }

    /// Offset from the burst's origin after `t` seconds.
    public func offset(at t: Double) -> (x: Double, y: Double) {
        let drag = t / (1 + 0.45 * t)
        return (vx * drag, vy * drag + 0.75 * t * t)
    }

    /// Fades out over the last 0.5 s.
    public static func opacity(at t: Double) -> Double { min(1, max(0, (duration - t) / 0.5)) }
}
