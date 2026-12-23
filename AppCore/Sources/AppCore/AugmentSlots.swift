import ChessCore

/// One slot in a player's augment strip: already owned, still ahead, or skipped when a stage had no candidates.
public enum AugmentSlot: Hashable, Sendable {
    case owned(AugmentPill)
    case upcoming(stage: Int, afterFullTurn: Int, tier: AugmentTier?)
    case skipped(stage: Int)
}

extension MatchController {
    /// Returns one slot per configured draft stage for `color`, in stage order.
    /// Plain matches (no draft stages) return `[]`. A draft that is currently open counts as `.upcoming`.
    public func augmentSlots(for color: PlayerColor) -> [AugmentSlot] {
        let stages = state.config.draft.stagesAfterFullTurns
        guard !stages.isEmpty else { return [] }

        let pillsByID = Dictionary(
            hud(for: color).pills.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        return stages.indices.map { i in
            if i < state.draftHistory.count {
                let picks = state.draftHistory[i].picks
                let pick = color.rawValue < picks.count ? picks[color.rawValue] : nil
                if let pick, let pill = pillsByID[pick] {
                    return .owned(pill)
                }
                return .skipped(stage: i + 1)
            }
            let tier = i < state.tierPattern.count ? state.tierPattern[i] : nil
            return .upcoming(stage: i + 1, afterFullTurn: stages[i], tier: tier)
        }
    }
}

extension AugmentLibrary {
    public static func isPlayable(_ id: String) -> Bool {
        AugmentCatalog.standard.definition(AugmentID(rawValue: id))?.enabled == true
    }

    public static var playable: [AugmentInfo] {
        all.filter { isPlayable($0.id) }
    }
}

extension DraftStyle {
    public var isAvailable: Bool {
        if self == .classic { return true }
        if self == .silverRush { return canFillEveryRound }
        var neededByTier: [AugmentTier: Int] = [:]
        for tier in tiers {
            neededByTier[tier, default: 0] += 1
        }
        return neededByTier.allSatisfy { tier, needed in
            let available = Set(
                AugmentCatalog.standard.definitions
                    .filter { $0.enabled && $0.tier == tier }
                    .map(\.id)
            ).count
            return available >= needed
        }
    }

    /// Every round can still offer a full hand after the earlier picks of the same tier. The last
    /// round leaves out augments that need a later draft.
    private var canFillEveryRound: Bool {
        let offers = DraftConfig().offersPerStage
        return tiers.indices.allSatisfy { stage in
            let isLast = stage == tiers.count - 1
            let pool = AugmentCatalog.standard.definitions.filter {
                $0.enabled && $0.tier == tiers[stage] && !(isLast && $0.requiresLaterDraft)
            }
            let owned = tiers[..<stage].filter { $0 == tiers[stage] }.count
            return pool.count - owned >= offers
        }
    }
}
