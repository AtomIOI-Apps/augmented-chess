import Foundation

/// Rank tiers on the local ladder. Each tier below Crown has three ascending divisions of
/// 100 rating points (I < II < III), e.g. Gold II = 1,400–1,499, then Gold III at 1,500.
public enum RankTier: Int, CaseIterable, Codable, Sendable, Comparable {
    case bronze, silver, gold, platinum, diamond, crown

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public var name: String {
        switch self {
        case .bronze: "Bronze"
        case .silver: "Silver"
        case .gold: "Gold"
        case .platinum: "Platinum"
        case .diamond: "Diamond"
        case .crown: "Crown"
        }
    }

    /// Lowest rating of the tier's first division.
    public var floor: Int { 700 + rawValue * 300 }

    /// Asset name of the tier's badge art.
    public var badgeAsset: String { "rank-\(String(describing: self))" }
}

public struct Rank: Equatable, Sendable {
    public let rating: Int
    public let tier: RankTier
    /// 1...3 below Crown; nil for Crown.
    public let division: Int?

    public static let divisionSize = 100

    public init(rating: Int) {
        self.rating = rating
        if rating >= RankTier.crown.floor {
            tier = .crown
            division = nil
            return
        }
        let clamped = max(rating, RankTier.bronze.floor)
        let step = (clamped - RankTier.bronze.floor) / Self.divisionSize   // 0-based division index overall
        tier = RankTier(rawValue: step / 3) ?? .bronze
        division = step % 3 + 1
    }

    public var title: String {
        guard let division else { return tier.name }
        return "\(tier.name) \(Self.roman(division))"
    }

    /// Rating where the current division starts.
    public var divisionFloor: Int {
        guard let division else { return RankTier.crown.floor }
        return tier.floor + (division - 1) * Self.divisionSize
    }

    /// Rating that reaches the next division; nil at Crown.
    public var nextFloor: Int? { division == nil ? nil : divisionFloor + Self.divisionSize }

    public var next: Rank? { nextFloor.map { Rank(rating: $0) } }

    public var pointsToNext: Int? { nextFloor.map { max(0, $0 - rating) } }

    /// Progress through the current division, 0...1 (1 at Crown).
    public var progress: Double {
        guard let nextFloor else { return 1 }
        let span = Double(nextFloor - divisionFloor)
        return min(1, max(0, Double(rating - divisionFloor) / span))
    }

    static func roman(_ n: Int) -> String { ["I", "II", "III"][max(0, min(2, n - 1))] }
}
