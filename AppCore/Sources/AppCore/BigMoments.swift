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

    public init(king: Piece, square: Square, attackedFrom attacker: Square) {
        self.king = king
        self.square = square
        // Away from the attacker, but a lying king needs two squares: don't tip off the board.
        var file = (square.file - attacker.file).signum()
        var rank = (square.rank - attacker.rank).signum()
        if !(0...7).contains(square.file + 2 * file) { file = 0 }
        if !(0...7).contains(square.rank + 2 * rank) { rank = 0 }
        if file == 0, rank == 0 { file = square.file < 4 ? 1 : -1 }
        fileStep = file
        rankStep = rank
    }

    /// The fallen king after `events` ended the match against `loser`. A captured king is no longer
    /// in the projection, so it comes from the capture event.
    public static func find(loser: PlayerColor, events: [StepEvent], squares: [SquareView]) -> KingFall? {
        let captures = events.filter { $0.captured?.color == loser && !$0.shieldAbsorbed }
        if let event = captures.last(where: { $0.captured?.kind == .king }), let king = event.captured {
            return KingFall(king: king, square: event.capturedOn ?? event.landedOn, attackedFrom: event.move.from)
        }
        if let view = squares.first(where: { $0.piece?.kind == .king && $0.piece?.color == loser }), let king = view.piece {
            return KingFall(king: king, square: view.square, attackedFrom: events.last?.landedOn ?? view.square)
        }
        // A royal piece other than the king was taken.
        guard let event = captures.last, let piece = event.captured else { return nil }
        return KingFall(king: piece, square: event.capturedOn ?? event.landedOn, attackedFrom: event.move.from)
    }
}

/// Timing of the moments between the end of the game and the result screen, in seconds.
public struct FinishSequence: Equatable, Sendable {
    /// Duration multiplier for the final move of a king-capture finish (half speed).
    public static let slowMotion: Double = 2
    /// Camera dolly towards the losing king; starts with the final move.
    public static let dollyDuration: Double = 0.9

    /// The checkmate sound and rumble play.
    public let kingFalls: Bool
    /// Longest wait for the board to report the final landing (0 = don't wait).
    public let landingTimeout: Double
    /// Sound, rumble and flash, counted from the landing.
    public let impactDelay: Double
    public let flashes: Bool
    /// The result appears this long after the landing.
    public let resultDelay: Double

    public init(reason: EndReason, steps: Int, reduceMotion: Bool) {
        kingFalls = reason == .kingCaptured
        flashes = kingFalls && !reduceMotion
        impactDelay = kingFalls ? 0.12 : 0
        switch reason {
        case .kingCaptured:
            landingTimeout = 0.6 + Double(max(steps, 1)) * 1.2
            resultDelay = reduceMotion ? 0.8 : 1.35
        case .resignation, .drawAgreed:
            landingTimeout = 0
            resultDelay = 0.35
        case .timeout, .stalemate, .sixfoldCheck, .moveLimit:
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
