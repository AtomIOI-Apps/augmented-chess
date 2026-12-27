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
    /// The moves of the newest finished games.
    @ObservationIgnored public let archive: GameArchive
    /// Games of a history this version could not read may be in the archive without a record here.
    @ObservationIgnored private let lacksOldRecords: Bool
    @ObservationIgnored public var now: () -> Date = { Date() }
    /// Sample career for screenshots; fixed spotlight etc.
    @ObservationIgnored public private(set) var isDemo = false

    struct Snapshot: Codable {
        var version = 1
        var profile: PlayerProfile
        var matches: [MatchRecord]
    }

    /// `fileURL` nil = in-memory (previews, demo, tests); `games` nil = the moves are kept in memory.
    public init(fileURL: URL?, games: URL? = nil) {
        self.fileURL = fileURL
        archive = GameArchive(folder: games)
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let snap = try? Self.decoder.decode(Snapshot.self, from: data) {
            profile = snap.profile
            matches = snap.matches
            lacksOldRecords = FileManager.default.fileExists(atPath: Self.unreadableCopy(of: fileURL).path)
        } else {
            lacksOldRecords = fileURL.map { url in
                [url, Self.unreadableCopy(of: url)].contains { FileManager.default.fileExists(atPath: $0.path) }
            } ?? false
            // The next save would write over a file that a later version may still read.
            if let fileURL { Self.keepUnreadable(fileURL) }
            profile = PlayerProfile()
            matches = []
        }
    }

    private static func unreadableCopy(of fileURL: URL) -> URL {
        fileURL.deletingPathExtension().appendingPathExtension("unreadable.json")
    }

    /// Copies the file aside. An earlier copy stays: it is the older, longer history.
    private static func keepUnreadable(_ fileURL: URL) {
        let fm = FileManager.default
        let copy = unreadableCopy(of: fileURL)
        guard fm.fileExists(atPath: fileURL.path), !fm.fileExists(atPath: copy.path) else { return }
        try? fm.copyItem(at: fileURL, to: copy)
    }

    /// Store in Application Support (created if missing).
    public static func live() -> AppStore {
        let fm = FileManager.default
        let dir = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        return AppStore(fileURL: dir.appendingPathComponent("augmented-chess.json"),
                        games: dir.appendingPathComponent("games", isDirectory: true))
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
    /// True when it is on disk.
    @discardableResult
    public func record(_ match: MatchRecord) -> Bool {
        // Known already: only the write may be missing.
        guard !matches.contains(where: { $0.id == match.id }) else { return save() }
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
        return save()
    }

    func removeMatch(id: UUID) {
        matches.removeAll { $0.id == id }
    }

    /// Why this game has no moves to show; nil if it has.
    public func missingMoves(of record: MatchRecord) -> ReviewProblem? {
        if archive.has(record.id) { return nil }
        return matches.prefix(GameArchive.limit).contains { $0.id == record.id } ? .notKept : .tooOld
    }

    /// Only the newest games keep their moves. Call it when the history is on disk.
    func pruneArchive() {
        let newest = Set(matches.prefix(GameArchive.limit).map(\.id))
        let known = Set(matches.map(\.id))
        archive.remove { !newest.contains($0) && (known.contains($0) || !lacksOldRecords) }
    }

    /// True when the data is on disk (always, for a store in memory).
    @discardableResult
    public func save() -> Bool {
        guard let fileURL else { return true }
        let snap = Snapshot(profile: profile, matches: matches)
        guard let data = try? Self.encoder.encode(snap) else { return false }
        return (try? data.write(to: fileURL, options: .atomic)) != nil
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
