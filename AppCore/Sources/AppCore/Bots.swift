import Foundation

/// How well one bot plays: how far it looks, and what it gets wrong. The defaults change nothing, so
/// a bot without its own settings plays exactly as its strength says.
public struct BotSkill: Hashable, Sendable {
    /// Centipawns of misjudgement either way. Nil keeps the strength's own.
    public let noise: Int?
    /// Chance in 100, for each enemy piece and turn, of not seeing that the piece can be taken.
    public let overlooksCapture: Int
    /// Chance in 100, each turn, of not seeing a move that wins the game at once.
    public let overlooksWin: Int
    /// Chance in 100, each turn, of a move without any thought. It never gives the King away.
    public let aimlessMove: Int
    /// Turns it looks ahead under standard endings, both sides counted. Nil keeps the strength's own.
    public let depth: Int?
    /// Positions it looks at before it has to choose. Nil keeps the strength's own.
    public let nodes: Int?

    public init(
        noise: Int? = nil, overlooksCapture: Int = 0, overlooksWin: Int = 0, aimlessMove: Int = 0,
        depth: Int? = nil, nodes: Int? = nil
    ) {
        self.noise = noise
        self.overlooksCapture = overlooksCapture
        self.overlooksWin = overlooksWin
        self.aimlessMove = aimlessMove
        self.depth = depth
        self.nodes = nodes
    }
}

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
    public var skill = BotSkill()

    public var initial: String { String(name.prefix(1)) }
    public var rank: Rank { Rank(rating: rating) }
}

public enum BotRoster {
    /// From Theo up the ratings are measured in classic chess: against Stockfish 16 with its strength
    /// limited to the same number, and Theo and Isla also against their neighbours (its lowest is 1320).
    /// The three beginners are easier than their ratings. Measure again after a change to the search or
    /// to these numbers.
    public static let all: [BotProfile] = [
        BotProfile(id: "pip", name: "Pip", rating: 300, level: 1, strength: 1,
                   persona: "First lessons · moves before looking", portrait: nil, hue: 0.16,
                   skill: BotSkill(noise: 560, overlooksCapture: 88, overlooksWin: 65, aimlessMove: 15)),
        BotProfile(id: "nell", name: "Nell", rating: 450, level: 2, strength: 1,
                   persona: "Daydreamer · forgets what is attacked", portrait: nil, hue: 0.78,
                   skill: BotSkill(noise: 450, overlooksCapture: 45, overlooksWin: 45, aimlessMove: 8, depth: 1)),
        BotProfile(id: "otto", name: "Otto", rating: 600, level: 3, strength: 1,
                   persona: "Cheerful · grabs whatever he spots", portrait: nil, hue: 0.53,
                   skill: BotSkill(noise: 200, overlooksCapture: 14, overlooksWin: 14, aimlessMove: 2, depth: 1)),
        BotProfile(id: "theo", name: "Theo", rating: 900, level: 4, strength: 1,
                   persona: "Eager apprentice · still learning", portrait: nil, hue: 0.33,
                   skill: BotSkill(noise: 230, depth: 2)),
        BotProfile(id: "isla", name: "Isla", rating: 1180, level: 7, strength: 2,
                   persona: "Curious · tries every augment", portrait: nil, hue: 0.08,
                   skill: BotSkill(noise: 120, depth: 2)),
        BotProfile(id: "bram", name: "Bram", rating: 1320, level: 10, strength: 2,
                   persona: "Blacksmith · trades pieces happily", portrait: nil, hue: 0.05,
                   skill: BotSkill(noise: 70, depth: 2)),
        BotProfile(id: "elena", name: "Elena", rating: 1442, level: 16, strength: 3,
                   persona: "Aggressive · loves Gold augments", portrait: "av-elena", hue: 0.40,
                   skill: BotSkill(noise: 15, depth: 2)),
        BotProfile(id: "marcus", name: "Marcus", rating: 1560, level: 19, strength: 3,
                   persona: "Patient · punishes overextension", portrait: nil, hue: 0.60,
                   skill: BotSkill(noise: 60, depth: 3)),
        BotProfile(id: "sora", name: "Sora", rating: 1680, level: 23, strength: 4,
                   persona: "Strategist · plans three drafts ahead", portrait: nil, hue: 0.47,
                   skill: BotSkill(noise: 5, depth: 3)),
        BotProfile(id: "vivienne", name: "Vivienne", rating: 1820, level: 27, strength: 4,
                   persona: "Duchess · never wastes a tempo", portrait: nil, hue: 0.95,
                   skill: BotSkill(noise: 0, depth: 4)),
        BotProfile(id: "warden", name: "The Warden", rating: 2200, level: 30, strength: 5,
                   persona: "Guardian of the crown", portrait: nil, hue: 0.12,
                   skill: BotSkill(noise: 0, depth: 40, nodes: 30_000)),
    ]

    /// The lowest-rated bot: a new player's first opponent.
    public static let lowest = all.min { $0.rating < $1.rating }!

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
