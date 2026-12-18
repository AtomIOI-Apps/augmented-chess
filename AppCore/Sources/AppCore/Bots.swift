import Foundation

/// A named opponent on the local ladder.
public struct BotProfile: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let rating: Int
    public let level: Int
    /// 1...5, shown as pips.
    public let strength: Int
    public let persona: String
    /// Portrait asset name, if painted art exists yet.
    public let portrait: String?
    /// Hue (0...1) for the monogram fallback.
    public let hue: Double

    public var initial: String { String(name.prefix(1)) }
    public var rank: Rank { Rank(rating: rating) }
}

public enum BotRoster {
    public static let all: [BotProfile] = [
        BotProfile(id: "theo", name: "Theo", rating: 900, level: 3, strength: 1,
                   persona: "Eager apprentice · still learning", portrait: nil, hue: 0.33),
        BotProfile(id: "isla", name: "Isla", rating: 1180, level: 7, strength: 2,
                   persona: "Curious · tries every augment", portrait: nil, hue: 0.08),
        BotProfile(id: "bram", name: "Bram", rating: 1320, level: 10, strength: 2,
                   persona: "Blacksmith · trades pieces happily", portrait: nil, hue: 0.05),
        BotProfile(id: "elena", name: "Elena", rating: 1442, level: 16, strength: 3,
                   persona: "Aggressive · loves Gold augments", portrait: "av-elena", hue: 0.40),
        BotProfile(id: "marcus", name: "Marcus", rating: 1560, level: 19, strength: 3,
                   persona: "Patient · punishes overextension", portrait: nil, hue: 0.60),
        BotProfile(id: "sora", name: "Sora", rating: 1680, level: 23, strength: 4,
                   persona: "Strategist · plans three drafts ahead", portrait: nil, hue: 0.47),
        BotProfile(id: "vivienne", name: "Vivienne", rating: 1820, level: 27, strength: 4,
                   persona: "Duchess · never wastes a tempo", portrait: nil, hue: 0.95),
        BotProfile(id: "warden", name: "The Warden", rating: 2000, level: 30, strength: 5,
                   persona: "Guardian of the crown", portrait: nil, hue: 0.12),
    ]

    public static func bot(id: String) -> BotProfile? { all.first { $0.id == id } }

    /// Ranked matchmaking: the bot whose rating is closest to the player's. Ties go to the
    /// stronger bot so climbing never stalls.
    public static func closest(to rating: Int) -> BotProfile {
        all.min { a, b in
            let da = abs(a.rating - rating), db = abs(b.rating - rating)
            return da == db ? a.rating > b.rating : da < db
        }!
    }
}
