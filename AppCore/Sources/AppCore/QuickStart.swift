import Foundation

/// Which side the player wants in a casual game.
public enum SidePreference: String, Codable, CaseIterable, Sendable {
    case white, random, black
    public var title: String { rawValue.capitalized }
}

/// Remembered casual setup: the last bot, clock, draft style and side.
public struct CasualPrefs: Codable, Equatable, Sendable {
    public var botID: String = BotRoster.lowest.id
    public var timeControl: TimeControl = .blitz5
    public var draftStyle: DraftStyle = .silverRush
    public var side: SidePreference = .random
    /// Saved with the settings, so one-time steps run once. A save without it is older than version 1.
    public private(set) var version = CasualPrefs.currentVersion

    /// 1: Silver Rush becomes the selected draft style, once.
    private static let currentVersion = 1

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CasualPrefs.blank
        botID = try c.decodeIfPresent(String.self, forKey: .botID) ?? d.botID
        timeControl = try c.decodeIfPresent(TimeControl.self, forKey: .timeControl) ?? d.timeControl
        let saved = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 0
        draftStyle = saved < 1 ? .silverRush
            : (try? c.decodeIfPresent(DraftStyle.self, forKey: .draftStyle)) ?? d.draftStyle
        side = (try? c.decodeIfPresent(SidePreference.self, forKey: .side)) ?? d.side
    }

    private static let blank = CasualPrefs()

    /// The remembered bot, or the lowest roster bot if the id no longer exists.
    public var bot: BotProfile { BotRoster.bot(id: botID) ?? BotRoster.lowest }
}

/// Remembered pass-and-play setup. Blank names fall back at match start.
/// Where a friend duel is played.
public enum DuelPlace: String, Codable, CaseIterable, Sendable {
    case samePhone, online

    public var title: String { self == .samePhone ? "Same phone" : "Online" }
}

public struct DuelPrefs: Codable, Equatable, Sendable {
    public var whiteName: String = ""
    public var blackName: String = ""
    public var timeControl: TimeControl = .blitz5
    public var place: DuelPlace = .samePhone
    /// Online is always timed, so it remembers its own.
    public var onlineTimeControl: TimeControl = .blitz5

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        whiteName = try c.decodeIfPresent(String.self, forKey: .whiteName) ?? ""
        blackName = try c.decodeIfPresent(String.self, forKey: .blackName) ?? ""
        timeControl = try c.decodeIfPresent(TimeControl.self, forKey: .timeControl) ?? .blitz5
        place = (try? c.decodeIfPresent(DuelPlace.self, forKey: .place)) ?? .samePhone
        let online = (try? c.decodeIfPresent(TimeControl.self, forKey: .onlineTimeControl)) ?? .blitz5
        onlineTimeControl = OnlineSession.timeControls.contains(online) ? online : .blitz5
    }

    /// Names shown and used for the match. Blank white uses the profile name (then "Player 1").
    public func names(profileName: String) -> (white: String, black: String) {
        let w = whiteName.trimmingCharacters(in: .whitespaces)
        let b = blackName.trimmingCharacters(in: .whitespaces)
        let fallbackWhite = profileName.trimmingCharacters(in: .whitespaces)
        return (w.isEmpty ? (fallbackWhite.isEmpty ? "Player 1" : fallbackWhite) : w,
                b.isEmpty ? "Player 2" : b)
    }
}

/// Everything the Play hub needs to start any mode with one tap.
public struct QuickStartPrefs: Codable, Equatable, Sendable {
    /// Mode a brand-new player starts in (D9): Casual vs Elena.
    public static let defaultMode: GameMode = .casual

    public var lastMode: GameMode = QuickStartPrefs.defaultMode
    /// One choice for bots and friends, online included.
    public var kind: GameKind = .augmented
    public var casual = CasualPrefs()
    public var duel = DuelPrefs()

    /// The mode the hub opens: a saved mode that is switched off opens as Casual.
    public var hubMode: GameMode { GameMode.playable.contains(lastMode) ? lastMode : .casual }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastMode = (try? c.decodeIfPresent(GameMode.self, forKey: .lastMode)) ?? Self.defaultMode
        kind = (try? c.decodeIfPresent(GameKind.self, forKey: .kind)) ?? .augmented
        casual = (try? c.decodeIfPresent(CasualPrefs.self, forKey: .casual)) ?? CasualPrefs()
        duel = (try? c.decodeIfPresent(DuelPrefs.self, forKey: .duel)) ?? DuelPrefs()
    }
}

extension PlayerProfile {
    /// Remembered quick-start setup (defaults until the first game).
    public var prefs: QuickStartPrefs {
        get { quickStart ?? QuickStartPrefs() }
        set { quickStart = newValue }
    }
}

/// Builds match setups for the one-tap Play button.
public enum QuickStart {
    /// The setup the Play button starts for `mode`. `coin` decides random sides (injectable for tests).
    public static func setup(for mode: GameMode, prefs: QuickStartPrefs, profile: PlayerProfile,
                             augments: Bool, coin: () -> Bool = { Bool.random() }) -> MatchSetup {
        switch mode {
        case .ranked:
            let bot = BotRoster.closest(to: profile.rating)
            return MatchSetup(mode: .ranked, opponent: bot, opponentName: bot.name, playerName: profile.name,
                              timeControl: .ranked, draftStyle: .classic, playedWhite: coin(),
                              augmentsEnabled: augments)
        case .casual:
            let p = prefs.casual
            let bot = p.bot
            let white: Bool = switch p.side {
            case .white: true
            case .black: false
            case .random: coin()
            }
            let style = p.draftStyle.isAvailable ? p.draftStyle : .classic
            return MatchSetup(mode: .casual, opponent: bot, opponentName: bot.name, playerName: profile.name,
                              timeControl: p.timeControl, draftStyle: style, playedWhite: white,
                              augmentsEnabled: augments && prefs.kind == .augmented)
        case .duel:
            let names = prefs.duel.names(profileName: profile.name)
            return MatchSetup(mode: .duel, opponent: nil, opponentName: names.black, playerName: names.white,
                              timeControl: prefs.duel.timeControl, draftStyle: .classic,
                              augmentsEnabled: augments && prefs.kind == .augmented)
        }
    }

    /// The one-tap follow-up from the result screen: Ranked re-matchmakes at the current
    /// rating, Casual replays the same bot and side, Duel swaps sides.
    public static func next(after finished: MatchSetup, profile: PlayerProfile,
                            coin: () -> Bool = { Bool.random() }) -> MatchSetup {
        switch finished.mode {
        case .ranked:
            var s = setup(for: .ranked, prefs: profile.prefs, profile: profile,
                          augments: finished.augmentsEnabled, coin: coin)
            s.draftStyle = finished.draftStyle
            return s
        case .casual: return finished.rematch(swapSides: false)
        case .duel: return finished.rematch(swapSides: true)
        }
    }

    /// Label for the result screen's primary button.
    public static func nextTitle(for mode: GameMode) -> String {
        mode == .ranked ? "Next Match" : "Rematch"
    }

    /// One-line description of what the Play button will start ("5+3 Blitz · Classic Ladder · Random side").
    public static func summary(for mode: GameMode, prefs: QuickStartPrefs, profile: PlayerProfile) -> String {
        switch mode {
        case .ranked:
            return "\(TimeControl.ranked.longLabel) · Matched near \(profile.rating)"
        case .casual:
            let p = prefs.casual
            let style = p.draftStyle.isAvailable ? p.draftStyle : .classic
            let game = prefs.kind == .classic ? prefs.kind.title : style.title
            return "\(p.timeControl.longLabel) · \(game) · \(p.side.title) side"
        case .duel:
            // The card has the names in its title.
            let time = prefs.duel.timeControl.longLabel
            return prefs.kind == .classic ? "\(time) · \(prefs.kind.title)" : time
        }
    }

    /// Prefs updated from a setup the player just started, so the next tap repeats it.
    public static func remembering(_ setup: MatchSetup, in prefs: QuickStartPrefs) -> QuickStartPrefs {
        // An online match leaves the same-phone duel's remembered setup alone.
        guard !setup.isRemote else { return prefs }
        var p = prefs
        p.lastMode = setup.mode
        if setup.mode != .ranked { p.kind = setup.kind }
        switch setup.mode {
        case .ranked: break
        case .casual:
            if let bot = setup.opponent { p.casual.botID = bot.id }
            p.casual.timeControl = setup.timeControl
            p.casual.draftStyle = setup.draftStyle
        case .duel:
            p.duel.timeControl = setup.timeControl
        }
        return p
    }
}
