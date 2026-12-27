import Foundation
import ChessCore

/// Display copy and art for the Set 1 augments. Gameplay lives in ChessCore; this is what
/// the catalog, draft cards and detail sheet show. Ids match ChessCore's `AugmentID`s.
public struct AugmentInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let tier: AugmentTier
    public let archetype: AugmentArchetype
    /// One short sentence for grid cards (fits two lines at card width).
    public let cardText: String
    /// Full rule text for the detail sheet and draft panel.
    public let rules: String
    /// "How it plays" explanation next to the diagram.
    public let howItPlays: String
    /// Set only where a word of `name` is too wide for the in-match HUD slot.
    public internal(set) var shortName: String? = nil
    /// The name printed in the HUD slot. Everywhere else, and for VoiceOver, use `name`.
    public var slotName: String { shortName ?? name }
    /// Draft stages (1-based) where this tier can be offered.
    public var stages: [Int] {
        switch tier {
        case .silver: [1, 2, 3]
        case .gold: [1, 2, 3]
        case .prismatic: [2, 3]
        }
    }

    public var augmentID: AugmentID { AugmentID(id) }
    public var artAsset: String { "aug-\(id)" }
}

public extension AugmentArchetype {
    var title: String {
        switch self {
        case .pieceEvolution: "Piece Evolution"
        case .boardControl: "Board Control"
        case .tempoEconomy: "Tempo"
        case .captureTrigger: "Capture Trigger"
        case .riskReward: "Risk & Reward"
        case .alternateWinCondition: "Win Condition"
        }
    }

    /// SF Symbol for filter chips and meta lines.
    var symbol: String {
        switch self {
        case .pieceEvolution: "figure.stand"
        case .boardControl: "square.grid.3x3.square"
        case .tempoEconomy: "bolt"
        case .captureTrigger: "scope"
        case .riskReward: "dice"
        case .alternateWinCondition: "crown"
        }
    }

    /// Order of the filter chips.
    static let chipOrder: [AugmentArchetype] = [
        .pieceEvolution, .boardControl, .tempoEconomy, .captureTrigger, .riskReward, .alternateWinCondition,
    ]
}

public extension AugmentTier {
    var badge: String { description.uppercased() }
}

public enum AugmentLibrary {
    public static let setName = "Set 1"

    public static let all: [AugmentInfo] = [
        // Silver
        AugmentInfo(id: "forwardMarch", name: "Forward March", tier: .silver, archetype: .pieceEvolution,
                    cardText: "Pawns capture 1 square straight forward.",
                    rules: "Your pawns may also capture the piece directly in front of them, in addition to capturing diagonally.",
                    howItPlays: "A pawn on e4 can take a piece standing on e5."),
        AugmentInfo(id: "flankGuard", name: "Flank Guard", tier: .silver, archetype: .pieceEvolution,
                    cardText: "Rooks leap over 1 friendly piece.",
                    rules: "Your Rooks can jump over one friendly piece along a rank or file.",
                    howItPlays: "A Rook on a1 can pass a Knight on b1 and keep sliding."),
        AugmentInfo(id: "sanctuaryTiles", name: "Sanctuary Tiles", tier: .silver, archetype: .boardControl,
                    cardText: "Sanctuary tiles grant a 1-hit capture shield.",
                    rules: "Two mirrored squares on ranks 4 and 5 become your Sanctuaries. A piece of yours that ends your turn on one gains a shield that blocks one capture. Each square works once.",
                    howItPlays: "Park a piece on a glowing tile to earn a shield."),
        AugmentInfo(id: "bountyHunter", name: "Bounty Hunter", tier: .silver, archetype: .tempoEconomy,
                    cardText: "Your next 2 captures earn bonus rerolls.",
                    rules: "Your next 2 captures each give +1 reroll for later augment drafts. A capture stopped by a shield does not count.",
                    howItPlays: "Captures now pay off in better drafts later."),
        AugmentInfo(id: "quickCastling", name: "Quick Castling", tier: .silver, archetype: .tempoEconomy,
                    cardText: "Castle once, even after moving.",
                    rules: "Once per match, castle even if your King or Rook has moved. Both need a clear path on your back rank. You may castle out of and through check, but not into it. Tap the King, then the Rook.",
                    howItPlays: "A King that stepped to f1 can still castle short."),
        AugmentInfo(id: "twinStep", name: "Twin Step", tier: .silver, archetype: .tempoEconomy,
                    cardText: "Once per match, move two pawns in one turn.",
                    rules: "Activate once per match to move two different pawns in a single turn.",
                    howItPlays: "Push both center pawns at once to seize space."),
        AugmentInfo(id: "sidestep", name: "Sidestep", tier: .silver, archetype: .pieceEvolution,
                    cardText: "Pawns can also step 1 square sideways.",
                    rules: "Your pawns can also move 1 square left or right onto an empty square. This step never captures.",
                    howItPlays: "A pawn on e4 can slip to d4 or f4."),
        AugmentInfo(id: "crossover", name: "Crossover", tier: .silver, archetype: .pieceEvolution,
                    cardText: "Bishops can step 1 square straight.",
                    rules: "Your Bishops can also move 1 square up, down, left or right onto an empty square. This step never captures.",
                    howItPlays: "A Bishop can switch to the other square color."),
        AugmentInfo(id: "reinforcements", name: "Reinforcements", tier: .silver, archetype: .tempoEconomy,
                    cardText: "Gain 1 extra pawn on your 2nd rank.",
                    rules: "Gain 1 extra pawn on an empty square of your 2nd rank. If the rank is full, it arrives after your first turn that leaves a square free.",
                    howItPlays: "Move a pawn forward and a fresh one fills the gap.",
                    shortName: "Reinforce"),
        // Gold
        AugmentInfo(id: "knightlyMajesty", name: "Knightly Majesty", tier: .gold, archetype: .pieceEvolution,
                    cardText: "Queen permanently gains Knight movement.",
                    rules: "Your Queen can also move like a Knight, in addition to her normal moves.",
                    howItPlays: "The Queen adds every L-shaped jump to her reach."),
        AugmentInfo(id: "ricochetBishops", name: "Ricochet Bishops", tier: .gold, archetype: .pieceEvolution,
                    cardText: "Bishops bounce once off the board edges.",
                    rules: "Your Bishops can bounce once off the a-file or h-file edge in a single move.",
                    howItPlays: "Diagonals continue past the edge as if mirrored. One bounce per move."),
        AugmentInfo(id: "phantomCavalry", name: "Phantom Cavalry", tier: .gold, archetype: .boardControl,
                    cardText: "Knights leave Ghosts that block their square.",
                    rules: "Your Knight leaves a Ghost on the square it moves from, until your opponent's next turn is over. Nothing can enter or slide through it. Knights jump over it. A Sanctuary gets no Ghost.",
                    howItPlays: "Jump a Knight to wall off a Rook's file for a turn."),
        AugmentInfo(id: "heirApparent", name: "Heir Apparent", tier: .gold, archetype: .pieceEvolution,
                    cardText: "Two pawns promote early, on the 6th rank.",
                    rules: "Two random surviving pawns become Heirs and promote as soon as they reach the 6th rank (the 3rd rank for Black).",
                    howItPlays: "A crowned pawn on its start square is three moves from a Queen."),
        AugmentInfo(id: "necromancersToll", name: "Necromancer's Toll", tier: .gold, archetype: .captureTrigger,
                    cardText: "Every 4 captures, raise a fallen piece.",
                    rules: "Every 4 captures, your most valuable captured Rook, Bishop or Knight returns to your back rank, or your 2nd if that is full. If none can return yet, it waits.",
                    howItPlays: "Trade actively: every fourth capture can bring a piece home.",
                    shortName: "Necro Toll"),
        AugmentInfo(id: "vanguardSwap", name: "Vanguard Swap", tier: .gold, archetype: .tempoEconomy,
                    cardText: "Every 4 turns, swap two adjacent pieces.",
                    rules: "Spend your turn swapping two of your pieces of different kinds that stand side by side, not diagonally. No pawn may land on the 1st or 8th rank. Ready again 4 turns later.",
                    howItPlays: "Swap a Rook behind a pinned piece to break the pin."),
        // Prismatic
        AugmentInfo(id: "ascendedMonarch", name: "Ascended Monarch", tier: .prismatic, archetype: .pieceEvolution,
                    cardText: "King moves up to 2 squares; immune to Pawns.",
                    rules: "Your King can move up to 2 squares in any direction and is never in check from Pawns.",
                    howItPlays: "Your King joins the attack without fearing pawn storms."),
        AugmentInfo(id: "sixfoldCheck", name: "Sixfold Check", tier: .prismatic, archetype: .alternateWinCondition,
                    cardText: "Deliver 6 checks to win instantly.",
                    rules: "Delivering 6 total checks to the enemy King wins the match.",
                    howItPlays: "Every check counts toward six, even ones they escape."),
        AugmentInfo(id: "recombobulator", name: "Recombobulator", tier: .prismatic, archetype: .riskReward,
                    cardText: "Minors become Rooks, rarely a Queen. +1 pawn.",
                    rules: "Each of your Knights and Bishops becomes a random stronger piece: a Rook or, rarely, a Queen, at most one Queen. You also gain a pawn on your 2nd rank, if it has room.",
                    howItPlays: "Roll the dice on your minors: mostly Rooks, maybe one Queen.",
                    shortName: "Recombob"),
        AugmentInfo(id: "doubleTime", name: "Double Time", tier: .prismatic, archetype: .tempoEconomy,
                    cardText: "Every 5th turn of yours, you may move twice.",
                    rules: "Counted from your pick, every 5th turn of yours you may move twice, even with one piece. If you are in check, the first move must end it.",
                    howItPlays: "Open a line with the first move, then use it with the second."),
        AugmentInfo(id: "shatteredBoard", name: "Shattered Board", tier: .prismatic, archetype: .boardControl,
                    cardText: "Edge squares fall away, three times in total.",
                    rules: "Every 3 full turns, 4 mirrored edge squares become Voids, three times in total. Pieces there are destroyed; a King jumps to the nearest free square. It picks a safe square if there is one.",
                    howItPlays: "Cracks warn you a turn early. Clear the edges in time."),
        AugmentInfo(id: "glassCannon", name: "Glass Cannon", tier: .prismatic, archetype: .riskReward,
                    cardText: "Sacrifice Knights; shield Rooks and Bishops.",
                    rules: "Your Knights are sacrificed. The Rooks and Bishops you have now each gain a capture shield, which grows back 6 of your turns after it breaks.",
                    howItPlays: "Give up your Knights for shielded Rooks and Bishops."),
    ]

    public static func info(_ id: String) -> AugmentInfo? { all.first { $0.id == id } }
    public static func info(_ id: AugmentID) -> AugmentInfo? { info(id.rawValue) }

    public static func filtered(tier: AugmentTier?, archetype: AugmentArchetype?, query: String = "") -> [AugmentInfo] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return all.filter { a in
            (tier == nil || a.tier == tier)
                && (archetype == nil || a.archetype == archetype)
                && (q.isEmpty || a.name.lowercased().contains(q) || a.cardText.lowercased().contains(q))
        }
    }

    /// The augment featured on the Play tab; rotates once a day.
    public static func spotlight(dayIndex: Int) -> AugmentInfo {
        all[((dayIndex % all.count) + all.count) % all.count]
    }
}
