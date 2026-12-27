import Foundation
import ChessCore

/// Deterministic sample career used for screenshots and previews (`-demo` launch argument).
/// Matches the mockups: Rowan, Gold II · 1,438, Lv. 14, 42 matches (24–15–3).
public enum DemoData {
    /// Mid-afternoon anchor so 12m/1h ago stay in Today and 21h/26h ago stay in Yesterday.
    public static var defaultNow: Date {
        Calendar.current.date(bySettingHour: 15, minute: 30, second: 0, of: Date()) ?? Date()
    }

    public static func profile() -> PlayerProfile {
        var p = PlayerProfile(name: "Rowan", crest: Crest.hooded.asset, rating: 1438)
        p.peakRating = 1452
        p.xp = 13 * PlayerProfile.xpPerLevel + 150
        p.rankedGames = 30
        p.onboarded = true
        return p
    }

    public static func matches(now: Date) -> [MatchRecord] {
        var rng = Lcg(seed: 7)
        let byTier = Dictionary(grouping: AugmentLibrary.all, by: \.tier)
        func pick(_ tiers: [AugmentTier]) -> [String] {
            tiers.map { t in let pool = byTier[t]!; return pool[rng.next(pool.count)].id }
        }

        // Newest four rows are fixed (they appear in the mockups); the rest are generated.
        struct Row { var mode: GameMode; var result: MatchResult; var opponent: String; var bot: String?; var ago: TimeInterval }
        var rows: [Row] = [
            Row(mode: .ranked, result: .win, opponent: "Elena", bot: "elena", ago: 12 * 60),
            Row(mode: .ranked, result: .loss, opponent: "Marcus", bot: "marcus", ago: 3600),
            Row(mode: .duel, result: .draw, opponent: "Morgan", bot: nil, ago: 21 * 3600),
            Row(mode: .casual, result: .win, opponent: "Isla", bot: "isla", ago: 26 * 3600),
        ]
        var results: [MatchResult] = Array(repeating: .win, count: 22) + Array(repeating: .loss, count: 14)
            + Array(repeating: .draw, count: 2)
        var modes: [GameMode] = Array(repeating: .ranked, count: 28) + Array(repeating: .casual, count: 7)
            + Array(repeating: .duel, count: 3)
        rng.shuffle(&results)
        rng.shuffle(&modes)
        let rankedBots = ["elena", "marcus", "bram", "isla", "sora"]
        var ago: TimeInterval = 26 * 3600
        for i in 0..<38 {
            ago += Double(5 + rng.next(14)) * 3600
            let mode = modes[i]
            let bot: String? = mode == .duel ? nil
                : (mode == .ranked ? rankedBots[rng.next(rankedBots.count)] : BotRoster.all[rng.next(BotRoster.all.count)].id)
            let name = bot.flatMap(BotRoster.bot(id:))?.name ?? "Morgan"
            rows.append(Row(mode: mode, result: results[i], opponent: name, bot: bot, ago: ago))
        }

        // Ratings run backwards from today's 1,438 so the newest ranked game lands on it.
        var ratingAfterNext = 1438
        var records: [MatchRecord] = []
        for (i, row) in rows.enumerated() {
            var before: Int? = nil, after: Int? = nil
            if row.mode == .ranked {
                let delta: Int
                switch (i, row.result) {
                case (0, _): delta = 18
                case (1, _): delta = -12
                case (_, .win): delta = 13 + rng.next(8)
                case (_, .loss): delta = -(10 + rng.next(7))
                case (_, .draw): delta = rng.next(5) - 2
                }
                after = ratingAfterNext
                before = ratingAfterNext - delta
                ratingAfterNext = before!
            }
            let tiers: [AugmentTier]
            switch row.mode {
            case .ranked: tiers = i == 1 ? [.gold, .gold, .gold] : [.silver, .gold, .prismatic]
            case .casual: tiers = i == 3 ? [.prismatic, .prismatic, .prismatic] : [DraftStyle.classic, .goldRush, .prismaticChaos][rng.next(3)].tiers
            case .duel: tiers = [.silver, .gold, .prismatic]
            }
            var mine = pick(tiers), theirs = pick(tiers)
            if i == 0 {
                mine = ["forwardMarch", "ricochetBishops", "ascendedMonarch"]
                theirs = ["sanctuaryTiles", "knightlyMajesty", "shatteredBoard"]
            }
            let turns = i == 0 ? 18 : 14 + rng.next(27)
            records.append(MatchRecord(
                id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", i))!,
                date: now.addingTimeInterval(-row.ago), mode: row.mode,
                opponentName: row.opponent, opponentBotID: row.bot, playedWhite: i % 2 == 0,
                result: row.result, ratingBefore: before, ratingAfter: after, turns: turns,
                durationSeconds: i == 0 ? 402 : 240 + rng.next(480),
                endReason: row.result == .draw ? .drawAgreed : (i % 9 == 5 ? .timeout : .checkmate),
                timeControl: row.mode == .duel ? .rapid10 : .blitz5,
                playerAugments: mine, opponentAugments: theirs, stageTiers: tiers))
        }
        return records
    }

    /// Small deterministic generator so demo data is identical on every run.
    struct Lcg {
        var state: UInt64
        init(seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
        mutating func next(_ upper: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(upper))
        }
        mutating func shuffle<T>(_ a: inout [T]) {
            guard a.count > 1 else { return }
            for i in stride(from: a.count - 1, to: 0, by: -1) { a.swapAt(i, next(i + 1)) }
        }
    }
}

extension AppStore {
    /// Adds a deterministic archived game at index 0 for UI tests (`-demo -uiTestReview`).
    public func addUITestReviewGame() {
        let id = UUID(uuidString: "00000000-0000-0000-0000-000000000024")!
        let bot = BotRoster.bot(id: "elena") ?? BotRoster.lowest
        let setup = MatchSetup(
            mode: .casual,
            opponent: bot,
            opponentName: bot.name,
            playerName: profile.name,
            timeControl: .untimed,
            draftStyle: .classic,
            playedWhite: true,
            seed: 24
        )
        let engine = ChessEngine()
        let config = MatchConfig(
            seed: MatchSeed(24),
            rules: .current,
            clock: setup.timeControl.clock,
            draft: setup.effectiveDraftConfig,
            startFEN: nil,
            augmentPool: nil
        )
        var state = try! engine.newMatch(config)
        var plies = 0
        let player = BotPlayer(strength: 1, engine: engine)
        while !state.isOver && plies < 24 {
            let color = engine.legalActions(state, for: state.sideToMove).isEmpty
                ? state.sideToMove.opponent
                : state.sideToMove
            let wasDraft = state.draft != nil
            guard let action = player.chooseAction(in: state, for: color),
                  (try? engine.apply(action, by: color, to: &state)) != nil else { break }
            if !wasDraft { plies += 1 }
        }
        archive.save(
            ArchivedGame(
                rulesNumber: rulesVersion,
                setup: StoredSetup(setup),
                online: nil,
                config: config,
                log: state.log
            ),
            id: id
        )
        removeMatch(id: id)
        _ = record(MatchRecord(
            id: id,
            date: now(),
            mode: .casual,
            opponentName: bot.name,
            opponentBotID: bot.id,
            playedWhite: true,
            result: .win,
            ratingBefore: nil,
            ratingAfter: nil,
            turns: state.fullTurnsCompleted,
            durationSeconds: 120,
            endReason: .resignation,
            timeControl: .untimed,
            playerAugments: state[player: .white].augments.map(\.id.rawValue),
            opponentAugments: state[player: .black].augments.map(\.id.rawValue),
            stageTiers: state.tierPattern
        ))
    }
}
