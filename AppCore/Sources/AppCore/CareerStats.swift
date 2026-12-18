import Foundation

/// Aggregates shown on Profile and History. Records are newest first.
public struct CareerStats: Equatable, Sendable {
    public var wins = 0
    public var losses = 0
    public var draws = 0
    public var bestStreak = 0
    /// Positive = current win streak.
    public var currentStreak = 0
    public var peakRating: Int
    /// Most-drafted augment across won games.
    public var topAugment: String?
    /// Ranked rating after each game inside the window, oldest first.
    public var ratingSeries: [RatingPoint] = []

    public struct RatingPoint: Equatable, Sendable {
        public var date: Date
        public var rating: Int
    }

    public var total: Int { wins + losses + draws }
    public var winRate: Double { total == 0 ? 0 : Double(wins) / Double(total) }
    public var record: String { "\(wins)\u{2013}\(losses)\u{2013}\(draws)" }

    public init(records: [MatchRecord], profile: PlayerProfile, now: Date, windowDays: Int = 30) {
        peakRating = profile.peakRating
        var run = 0
        for r in records.reversed() {               // oldest → newest
            switch r.result {
            case .win: wins += 1; run += 1
            case .loss: losses += 1; run = 0
            case .draw: draws += 1; run = 0
            }
            bestStreak = max(bestStreak, run)
        }
        currentStreak = run
        var counts: [String: Int] = [:]
        for r in records where r.result == .win {
            for a in r.playerAugments { counts[a, default: 0] += 1 }
        }
        topAugment = counts.max { a, b in a.value == b.value ? a.key > b.key : a.value < b.value }?.key
        let start = now.addingTimeInterval(-Double(windowDays) * 86_400)
        ratingSeries = records.reversed()
            .filter { $0.mode == .ranked && $0.date >= start }
            .compactMap { r in r.ratingAfter.map { RatingPoint(date: r.date, rating: $0) } }
        if let maxSeen = records.compactMap(\.ratingAfter).max() { peakRating = max(peakRating, maxSeen) }
    }
}
