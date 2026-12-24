import Foundation
import Observation

/// The app's persistent state: the player's profile and match history, saved as one JSON
/// file. Small enough to rewrite atomically on every change.
@MainActor
@Observable
public final class AppStore {
    public private(set) var profile: PlayerProfile
    /// Newest first.
    public private(set) var matches: [MatchRecord]

    @ObservationIgnored private let fileURL: URL?
    @ObservationIgnored public var now: () -> Date = { Date() }
    /// Sample career for screenshots; fixed spotlight etc.
    @ObservationIgnored public private(set) var isDemo = false

    struct Snapshot: Codable {
        var version = 1
        var profile: PlayerProfile
        var matches: [MatchRecord]
    }

    /// `fileURL` nil = in-memory (previews, demo, tests).
    public init(fileURL: URL?) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let snap = try? Self.decoder.decode(Snapshot.self, from: data) {
            profile = snap.profile
            matches = snap.matches
        } else {
            profile = PlayerProfile()
            matches = []
        }
    }

    /// Store in Application Support (created if missing).
    public static func live() -> AppStore {
        let fm = FileManager.default
        let dir = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        return AppStore(fileURL: dir.appendingPathComponent("augmented-chess.json"))
    }

    /// In-memory store filled with sample history (screenshots, previews).
    public static func demo(now: Date = DemoData.defaultNow) -> AppStore {
        let s = AppStore(fileURL: nil)
        s.now = { now }
        s.isDemo = true
        s.profile = DemoData.profile()
        s.matches = DemoData.matches(now: now)
        return s
    }

    public var stats: CareerStats { CareerStats(records: matches, profile: profile, now: now()) }

    public func update(_ body: (inout PlayerProfile) -> Void) {
        var p = profile
        body(&p)
        guard p != profile else { return }
        profile = p
        save()
    }

    /// Remembers a setup the player just started, so the Play button repeats it.
    public func remember(_ setup: MatchSetup) {
        update { $0.prefs = QuickStart.remembering(setup, in: $0.prefs) }
    }

    /// Selects the Play hub's mode.
    public func setMode(_ mode: GameMode) {
        update { $0.prefs.lastMode = mode }
    }

    /// Edits the remembered quick-start setup.
    public func updatePrefs(_ change: (inout QuickStartPrefs) -> Void) {
        update { change(&$0.prefs) }
    }

    /// Records a finished game and applies its rating and XP to the profile. A game that is
    /// already listed (an online match seen again after a rejoin) changes nothing.
    public func record(_ match: MatchRecord) {
        guard !matches.contains(where: { $0.id == match.id }) else { return }
        var m = match
        if m.mode == .ranked {
            let opponent = m.opponentBotID.flatMap(BotRoster.bot(id:))?.rating ?? profile.rating
            let delta = Elo.delta(player: profile.rating, opponent: opponent,
                                  score: m.result.score, gamesPlayed: profile.rankedGames)
            m.ratingBefore = profile.rating
            m.ratingAfter = profile.rating + delta
            profile.rating += delta
            profile.peakRating = max(profile.peakRating, profile.rating)
            profile.rankedGames += 1
        }
        profile.xp += PlayerProfile.xp(for: m.result)
        matches.insert(m, at: 0)
        save()
    }

    public func save() {
        guard let fileURL else { return }
        let snap = Snapshot(profile: profile, matches: matches)
        guard let data = try? Self.encoder.encode(snap) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .deferredToDate   // full precision; ISO 8601 drops sub-seconds
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .deferredToDate
        return d
    }()
}
