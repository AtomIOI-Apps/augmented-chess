import Foundation

/// Aggregates shown on History. Records are newest first.
public struct CareerStats: Equatable, Sendable {
    public var wins = 0
    public var losses = 0
    public var draws = 0
    public var bestStreak = 0
    /// Positive = current win streak.
    public var currentStreak = 0
    public var peakRating: Int
    /// Every augment the player has chosen, the most chosen first.
    public var chosenAugments: [ChosenAugment] = []
    /// Ranked rating after each game inside the window, oldest first.
    public var ratingSeries: [RatingPoint] = []

    public struct RatingPoint: Equatable, Sendable {
        public var date: Date
        public var rating: Int
    }

    public struct ChosenAugment: Equatable, Identifiable, Sendable {
        public var id: String
        /// Matches it was chosen in, and how many of them were won.
        public var matches = 0
        public var wins = 0
        public var winRate: Double { matches == 0 ? 0 : Double(wins) / Double(matches) }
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
        var chosen: [String: ChosenAugment] = [:]
        for r in records {
            for id in Set(r.playerAugments) {
                chosen[id, default: ChosenAugment(id: id)].matches += 1
                if r.result == .win { chosen[id]?.wins += 1 }
            }
        }
        chosenAugments = chosen.values.sorted { ($1.matches, $1.wins, $0.id) < ($0.matches, $0.wins, $1.id) }
        let start = now.addingTimeInterval(-Double(windowDays) * 86_400)
        ratingSeries = records.reversed()
            .filter { $0.mode == .ranked && $0.date >= start }
            .compactMap { r in r.ratingAfter.map { RatingPoint(date: r.date, rating: $0) } }
        if let maxSeen = records.compactMap(\.ratingAfter).max() { peakRating = max(peakRating, maxSeen) }
    }
}
