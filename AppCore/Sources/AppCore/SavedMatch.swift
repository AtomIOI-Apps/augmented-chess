// The running local match, kept in a file of its own so that it is still there after the app was
// closed or killed, and so that a damaged match file can never cost the profile or the history.

import ChessCore
import Foundation
import Observation

/// What is stored of a `MatchSetup`. Enums are plain text, so an unknown value is a value to
/// handle, not a file that cannot be read.
public struct StoredSetup: Codable, Equatable, Sendable {
    let id: UUID
    let mode: String
    var botID: String?
    /// Finds a stand-in when a later roster no longer has the bot.
    var botRating: Int?
    let opponentName: String
    let playerName: String
    let timeControl: TimeControl
    let draftStyle: String
    let playedWhite: Bool
    let augmentsEnabled: Bool
    var opponentPicture: String?

    init(_ setup: MatchSetup) {
        id = setup.id
        mode = setup.mode.rawValue
        botID = setup.opponent?.id
        botRating = setup.opponent?.rating
        opponentName = setup.opponentName
        playerName = setup.playerName
        timeControl = setup.timeControl
        draftStyle = setup.draftStyle.rawValue
        playedWhite = setup.playedWhite
        augmentsEnabled = setup.augmentsEnabled
        opponentPicture = setup.opponentPicture?.rawValue
    }

    /// Nil when the mode is unknown. The opponent of a bot match is always a bot.
    var setup: MatchSetup? {
        guard let mode = GameMode(rawValue: mode) else { return nil }
        var bot: BotProfile?
        if mode != .duel {
            bot = botID.flatMap(BotRoster.bot(id:)) ?? botRating.map(BotRoster.closest(to:)) ?? BotRoster.lowest
        }
        var setup = MatchSetup(
            id: id, mode: mode, opponent: bot, opponentName: opponentName, playerName: playerName,
            timeControl: timeControl, draftStyle: DraftStyle(rawValue: draftStyle) ?? .classic,
            playedWhite: playedWhite, augmentsEnabled: augmentsEnabled)
        setup.opponentPicture = opponentPicture.flatMap(ProfilePicture.init(rawValue:))
        return setup
    }
}

/// A card turn that is half put together. Double Time needs no mode: its preview is enough.
struct SavedInput: Codable, Equatable, Sendable {
    /// "twin", "swap" or nil.
    var mode: String?
    /// The previewed first step of a two-step turn.
    var firstStep: Move?
    /// The first piece of a swap.
    var chosen: Square?

    static let twin = "twin", swap = "swap"
}

/// One local match with everything needed to go on with it.
public struct SavedMatch: Codable, Equatable, Sendable {
    static let currentFormat = 1

    var format = SavedMatch.currentFormat
    /// Which cards and rules the match was begun with; it is finished with the same.
    var rulesNumber: Int
    var setup: StoredSetup
    /// Holds config and log too: when its shape changes, the match is played again from those.
    var state: MatchState
    var turnElapsedMs = 0
    var draftElapsedMs = 0
    /// Without the time the app was closed or in the background.
    var playedSeconds: Double = 0
    var savedAt = Date()
    /// A resignation or an agreed draw, which are not in the log. No winner with a reason is a draw.
    var manualWinner: PlayerColor?
    var manualReason: String?
    var input: SavedInput?
    var effects: EffectMemory.Saved?
    /// The match was on the screen. Set by the store.
    var isOpen = false
    /// Where the player was in the review of this finished match; nil on its result screen.
    public internal(set) var reviewStep: Int?
    /// Openings since the clocks last ran: more than one means that opening it may be what crashes.
    var launchAttempts = 0

    init(rulesNumber: Int, setup: StoredSetup, state: MatchState) {
        self.rulesNumber = rulesNumber
        self.setup = setup
        self.state = state
    }

    /// Only these are needed to go on: the rest has a harmless default.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(Int.self, forKey: .format)
        rulesNumber = try c.decode(Int.self, forKey: .rulesNumber)
        setup = try c.decode(StoredSetup.self, forKey: .setup)
        guard format <= Self.currentFormat, setup.setup != nil, let catalog = AugmentCatalog.forRules(rulesNumber) else {
            throw Unreadable()
        }
        let rebuilt = { (error: any Error) throws -> MatchState in
            guard let parts = try? c.decode(Parts.self, forKey: .state) else { throw error }
            return try ChessEngine(catalog: catalog).replay(config: parts.config, log: parts.log)
        }
        do {
            let exact = try c.decode(MatchState.self, forKey: .state)
            state = Self.fits(exact, catalog) ? exact : try rebuilt(Unreadable())
        } catch {
            state = try rebuilt(error)
        }
        guard Self.fits(state, catalog) else { throw Unreadable() }
        func value<T: Decodable>(_ key: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil }
        turnElapsedMs = max(0, value(.turnElapsedMs) ?? 0)
        draftElapsedMs = max(0, value(.draftElapsedMs) ?? 0)
        playedSeconds = max(0, value(.playedSeconds) ?? 0)
        savedAt = value(.savedAt) ?? Date()
        manualWinner = value(.manualWinner)
        manualReason = value(.manualReason)
        input = value(.input)
        effects = value(.effects)
        isOpen = value(.isOpen) ?? false
        reviewStep = value(.reviewStep)
        launchAttempts = value(.launchAttempts) ?? 0
    }

    private struct Unreadable: Error {}
    private struct Parts: Decodable {
        let config: MatchConfig
        let log: [LogEntry]
    }

    /// The engine and the screens index into these without asking.
    private static func fits(_ state: MatchState, _ catalog: AugmentCatalog) -> Bool {
        guard state.position.board.count == 64, state.tiles.count == 64, state.players.count == 2 else { return false }
        var cards = state.players.flatMap { $0.augments.map(\.id) }
        for picked in state.draftHistory {
            guard picked.picks.count == 2 else { return false }
            cards += picked.picks.compactMap { $0 }
        }
        if let draft = state.draft {
            guard draft.players.count == 2 else { return false }
            for player in draft.players {
                cards += player.offers.map(\.current) + player.deck + (player.pick.map { [$0] } ?? [])
            }
        }
        guard cards.allSatisfy({ catalog.definition($0) != nil }) else { return false }
        return state.isOver || PlayerColor.allCases.allSatisfy { state.position.kingSquare(of: $0) != nil }
    }

    var manualOutcome: ManualOutcome? {
        guard let manualReason else { return nil }
        let reason = EndReason(rawValue: manualReason) ?? (manualWinner == nil ? .drawAgreed : .resignation)
        return ManualOutcome(winner: manualWinner, reason: reason)
    }

    /// The match, ready to be shown. Its effects stay as short or as calm as they were.
    @MainActor
    public func makeController(settings: GameSettings) -> MatchController {
        if let effects { EffectMemory.shared.restore(effects, for: id) }
        return MatchController(saved: self, settings: settings)
    }

    public var isFinished: Bool { manualReason != nil || state.isOver }
    public var id: UUID { setup.id }
    /// The setup it was started with. Checked when the file was read.
    public var matchSetup: MatchSetup {
        setup.setup ?? MatchSetup(id: setup.id, mode: .casual, opponent: BotRoster.lowest, opponentName: setup.opponentName,
                                  playerName: setup.playerName, timeControl: setup.timeControl, draftStyle: .classic,
                                  playedWhite: setup.playedWhite, augmentsEnabled: setup.augmentsEnabled)
    }
}

/// What the Play tab says about the match that waits there.
public struct SavedMatchSummary: Equatable, Sendable {
    public let title: String
    public let turn: String
    /// Under the question whether a new match may replace it.
    public let replaceMessage: String

    init(_ match: SavedMatch) {
        let setup = match.matchSetup
        let twoPlayers = setup.opponentKind == .samePhone
        let names = { (color: PlayerColor) in color == setup.humanColor ? setup.playerName : setup.opponentName }
        title = "Match vs \(setup.opponentName)"
        if let draft = match.state.draft {
            let picker = PlayerColor.allCases.first { !draft[$0].locked } ?? .white
            turn = twoPlayers ? "\(names(picker)) picks a card." : "Pick your card."
        } else {
            let side = match.state.sideToMove
            turn = !twoPlayers && side == setup.humanColor ? "Your turn." : "\(names(side))'s turn."
        }
        replaceMessage = setup.mode == .ranked
            ? "Your match vs \(setup.opponentName) will count as a resignation."
            : "Your match vs \(setup.opponentName) will be dropped."
    }
}

/// Holds the one local match and its file. It writes at once and on the main actor: a write that is
/// still queued is lost when the app is killed.
@MainActor
@Observable
public final class SavedMatchStore {
    public enum Status: Equatable, Sendable {
        /// No match, or it is on the screen right now.
        case none
        case waiting(SavedMatchSummary)
        /// The file cannot be continued; with the opponent's name if that much could be read.
        case unreadable(opponentName: String?)
    }

    enum Content: Equatable {
        case none
        case ready(SavedMatch)
        case unreadable(opponentName: String?)
    }

    /// For the Play tab. It stands still while a match is played, so nothing under the board is drawn again.
    public private(set) var status: Status = .none
    @ObservationIgnored private(set) var content: Content = .none
    /// The match on the screen: only this one may be written.
    @ObservationIgnored private var onScreen: UUID?
    @ObservationIgnored private let fileURL: URL?
    @ObservationIgnored private let history: AppStore

    /// Reads the file and records a match that ended without reaching the history.
    /// `fileURL` nil = in memory (tests, previews, sample data).
    public init(fileURL: URL?, history: AppStore) {
        self.fileURL = fileURL
        self.history = history
        content = Self.read(fileURL)
        settle(keepsOpen: true)
    }

    /// Store in Application Support.
    public static func live(history: AppStore, name: String = "augmented-chess-match.json",
                            emptied: Bool = false) -> SavedMatchStore {
        let fm = FileManager.default
        let dir = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        let url = dir.appendingPathComponent(name)
        if emptied { try? fm.removeItem(at: url) }
        return SavedMatchStore(fileURL: url, history: history)
    }

    /// The store a launch works with. UI tests and sample data never touch the player's match.
    public static func forLaunch(arguments: [String], history: AppStore) -> SavedMatchStore {
        if arguments.contains("-uiTestSavedMatch") {
            let store = live(history: history, name: "uitest-match.json", emptied: arguments.contains("-uiTestSavedMatchReset"))
            // Ranked cannot be started while it is switched off.
            if arguments.contains("-uiTestSavedMatchRanked") { store.leaveRankedMatch() }
            return store
        }
        if arguments.contains("-demo") || arguments.contains(where: { $0.hasPrefix("-uiTest") }) {
            return SavedMatchStore(fileURL: nil, history: history)
        }
        return live(history: history)
    }

    private func leaveRankedMatch() {
        let bot = BotRoster.bot(id: "elena") ?? BotRoster.lowest
        let setup = MatchSetup(mode: .ranked, opponent: bot, opponentName: bot.name, playerName: history.profile.name,
                               timeControl: .ranked, draftStyle: .classic, playedWhite: true, augmentsEnabled: false)
        let controller = MatchController(setup: setup, settings: history.profile.settings)
        open(controller)
        close(controller)
    }

    private struct Header: Decodable {
        struct Setup: Decodable { let opponentName: String? }
        let setup: Setup?
    }

    private static func read(_ url: URL?) -> Content {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return .none }
        guard let data = try? Data(contentsOf: url) else { return .unreadable(opponentName: nil) }
        if let match = try? JSONDecoder().decode(SavedMatch.self, from: data) { return .ready(match) }
        let header = try? JSONDecoder().decode(Header.self, from: data)
        return .unreadable(opponentName: header?.setup?.opponentName)
    }

    // MARK: - Opening

    /// The match to put back on the screen as the app starts, unless the last tries never got it running.
    /// A finished one comes back too: the player had not left its result yet.
    /// The system can also take the screens of an app that goes on running: then it is the open match.
    public func matchToReopen() -> SavedMatch? {
        if let open = matchStillOpen() { return open }
        guard case .ready(let match) = content, match.isOpen, match.launchAttempts < 2 else { return nil }
        // Without the count on disk a crash would repeat for ever.
        return matchToContinue(mustCount: true)
    }

    /// The match whose screen should be there, as it was last written. A match screen that is built anew
    /// goes on with it instead of starting another one.
    public func matchStillOpen() -> SavedMatch? {
        guard case .ready(let match) = content, match.isOpen, match.id == onScreen else { return nil }
        return match
    }

    /// The hub is there and no match over it: an open one that could not come back waits on Play.
    public func releaseScreen() {
        guard onScreen != nil else { return }
        onScreen = nil
        settle()
        refreshStatus()
    }

    /// The waiting match, about to be put on the screen. The try is counted before the board is built.
    public func matchToContinue() -> SavedMatch? { matchToContinue(mustCount: false) }

    private func matchToContinue(mustCount: Bool) -> SavedMatch? {
        guard onScreen == nil, case .ready(var match) = content, mustCount || !match.isFinished else { return nil }
        match.isOpen = true
        match.launchAttempts += 1
        guard store(match) || !mustCount else { return nil }
        onScreen = match.id
        refreshStatus()
        return match
    }

    /// `controller` plays on the screen: from now on every change is written. Not for online
    /// matches and scenarios.
    public func open(_ controller: MatchController) {
        guard controller.canBeSaved, !controller.isFinished else { return }
        onScreen = controller.setup.id
        controller.onSave = { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.save(controller.savedMatch())
        }
        save(controller.savedMatch())
        refreshStatus()
    }

    /// The clocks run: opening this match works.
    public func clocksRun(in controller: MatchController) {
        guard onScreen == controller.setup.id, case .ready(var match) = content,
              match.id == controller.setup.id, match.launchAttempts > 0 else { return }
        match.launchAttempts = 0
        store(match)
    }

    /// Writes the match that is on the screen. A late call from one that was left does nothing.
    @discardableResult
    func save(_ match: SavedMatch) -> Bool {
        guard match.id == onScreen else { return false }
        var match = match
        match.isOpen = true
        if case .ready(let old) = content {
            if old.id == match.id {
                match.launchAttempts = old.launchAttempts
                match.reviewStep = old.reviewStep
            } else if old.isFinished, !settle() {
                // The old result is only in this file. It goes first.
                return false
            }
        }
        return store(match)
    }

    /// The player leaves the match screen: the match waits, exactly as it is.
    public func close(_ controller: MatchController) {
        controller.onSave = nil
        guard onScreen == controller.setup.id else { return }
        if !controller.isFinished { save(controller.savedMatch()) }
        onScreen = nil
        if case .ready(var match) = content, match.isOpen {
            match.isOpen = false
            store(match)
        }
        settle()
        refreshStatus()
    }

    // MARK: - The end of a match

    /// Records a match that just ended. Its finished state is in the file already and stays there while
    /// the result is on the screen.
    public func finish(_ controller: MatchController, now: Date = Date()) {
        controller.recordIfFinished(into: history, now: now)
        guard controller.recordIsOnDisk, onScreen != controller.setup.id,
              case .ready(let match) = content, match.id == controller.setup.id else { return }
        clear()
    }

    /// The player is at `step` of the review of the finished match on the screen, or back on its result (nil).
    public func noteReview(step: Int?, of controller: MatchController) {
        guard onScreen == controller.setup.id, case .ready(var match) = content, match.id == controller.setup.id,
              match.isFinished, match.reviewStep != step else { return }
        match.reviewStep = step
        store(match)
    }

    /// Records a finished match that is still in the file: the app was killed, or could not write.
    /// The history knows its id, so nothing counts twice. False while the result is not on disk.
    /// - Parameter keepsOpen: a match whose result was on the screen stays for `matchToReopen`.
    @discardableResult
    func settle(keepsOpen: Bool = false) -> Bool {
        defer { refreshStatus() }
        guard case .ready(let match) = content, match.isFinished else { return true }
        let controller = MatchController(saved: match, settings: history.profile.settings, now: match.savedAt)
        controller.recordIfFinished(into: history, now: match.savedAt)
        guard controller.recordIsOnDisk else { return false }
        if !(keepsOpen && match.isOpen && match.launchAttempts < 2) { clear() }
        return true
    }

    /// The player starts another match instead. A ranked match is lost by that; others leave no trace.
    public func giveUp(now: Date = Date()) {
        guard onScreen == nil, case .ready(var match) = content else { return clear() }
        if !match.isFinished {
            let setup = match.matchSetup
            guard setup.mode == .ranked else { return clear() }
            match.manualWinner = setup.opponentColor
            match.manualReason = EndReason.resignation.rawValue
            match.savedAt = now
            match.isOpen = false
            store(match)
        }
        settle()
    }

    /// The player signed out: the next one must not play or record this match.
    public func dropForSignOut() {
        guard onScreen == nil else { return }
        clear()
    }

    /// The player has read that the file cannot be continued.
    public func dropUnreadable() {
        if case .unreadable = content { clear() }
    }

    // MARK: - File

    private func clear() {
        content = .none
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        refreshStatus()
    }

    @discardableResult
    private func store(_ match: SavedMatch) -> Bool {
        content = .ready(match)
        guard let fileURL else { return true }
        guard let data = try? JSONEncoder().encode(match) else { return false }
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        return (try? data.write(to: fileURL, options: options)) != nil
    }

    private func refreshStatus() {
        let next: Status = switch content {
        case .none: .none
        case .ready(let match): match.isFinished || onScreen == match.id ? .none : .waiting(SavedMatchSummary(match))
        case .unreadable(let name): .unreadable(opponentName: name)
        }
        if next != status { status = next }
    }
}
