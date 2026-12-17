// Deterministic randomness. Every random event in a match derives from the 64-bit MatchSeed via a
// labelled sub-stream, so results don't depend on the order unrelated events happen in
// (e.g. White rerolling before Black). We deliberately do NOT conform to RandomNumberGenerator:
// stdlib helpers like `shuffled(using:)` may change algorithm between Swift releases, which would
// silently break replays. Use the methods below instead.

public struct MatchSeed: Hashable, Sendable, Codable, CustomStringConvertible {
    public var value: UInt64
    public init(_ value: UInt64) { self.value = value }
    public var description: String { "seed(\(value))" }
}

public struct SplitMix64: Hashable, Sendable, Codable {
    public var state: UInt64
    public init(state: UInt64) { self.state = state }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Labels for derived random streams.
public enum RandomPurpose: UInt64, Hashable, Sendable, Codable {
    case tierPattern = 1
    case draftOffers = 2
    case augmentAcquire = 3
    case augmentEvent = 4
    case simulation = 5
}

/// xoshiro256** seeded through SplitMix64.
public struct DeterministicRNG: Hashable, Sendable, Codable {
    var s0: UInt64, s1: UInt64, s2: UInt64, s3: UInt64

    public init(seed: UInt64) {
        var sm = SplitMix64(state: seed)
        s0 = sm.next(); s1 = sm.next(); s2 = sm.next(); s3 = sm.next()
        if s0 | s1 | s2 | s3 == 0 { s0 = 1 }
    }

    /// Raw state (test vectors).
    init(rawState a: UInt64, _ b: UInt64, _ c: UInt64, _ d: UInt64) {
        s0 = a; s1 = b; s2 = c; s3 = d
    }

    /// Sub-stream for (seed, purpose, a, b). Same inputs → same stream, on every platform.
    public init(seed: MatchSeed, purpose: RandomPurpose, _ a: Int = 0, _ b: Int = 0, _ c: UInt64 = 0) {
        func mix(_ x: UInt64) -> UInt64 {
            var sm = SplitMix64(state: x)
            return sm.next()
        }
        var mixed = mix(seed.value) ^ (purpose.rawValue &* 0xD1B5_4A32_D192_ED03)
        mixed = mix(mixed) ^ (UInt64(bitPattern: Int64(a)) &* 0x9E37_79B9_7F4A_7C15)
        mixed = mix(mixed) ^ (UInt64(bitPattern: Int64(b)) &* 0xC2B2_AE3D_27D4_EB4F)
        mixed = mix(mixed) ^ (c &* 0x1656_67B1_9E37_79F9)
        self.init(seed: mixed)
    }

    @inline(__always) private static func rotl(_ x: UInt64, _ k: UInt64) -> UInt64 { (x << k) | (x >> (64 - k)) }

    public mutating func next() -> UInt64 {
        let result = Self.rotl(s1 &* 5, 7) &* 9
        let t = s1 << 17
        s2 ^= s0
        s3 ^= s1
        s1 ^= s2
        s0 ^= s3
        s2 ^= t
        s3 = Self.rotl(s3, 45)
        return result
    }

    /// Unbiased integer in 0..<n (rejection sampling).
    public mutating func nextInt(below n: Int) -> Int {
        precondition(n > 0, "nextInt(below:) needs n > 0")
        let bound = UInt64(n)
        let threshold = (0 &- bound) % bound
        while true {
            let r = next()
            if r >= threshold { return Int(r % bound) }
        }
    }

    /// Fisher–Yates with our own index draw (stable across Swift versions).
    public mutating func shuffle<T>(_ a: inout [T]) {
        guard a.count > 1 else { return }
        var i = a.count - 1
        while i > 0 {
            let j = nextInt(below: i + 1)
            if i != j { a.swapAt(i, j) }
            i -= 1
        }
    }

    public mutating func pick<T>(_ a: [T]) -> T? {
        a.isEmpty ? nil : a[nextInt(below: a.count)]
    }

    /// Index drawn proportionally to non-negative weights; nil if all weights are 0.
    public mutating func pickWeighted(_ weights: [Int]) -> Int? {
        let total = weights.reduce(0) { $0 + max(0, $1) }
        guard total > 0 else { return nil }
        var r = nextInt(below: total)
        for (i, w) in weights.enumerated() where w > 0 {
            if r < w { return i }
            r -= w
        }
        return nil
    }
}
