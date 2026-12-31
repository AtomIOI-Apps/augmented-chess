import Foundation
import Observation
import ChessCore

/// A pawn move that reaches the last rank and needs the player to choose a piece.
public struct PendingPromotion: Equatable, Sendable {
    public let from: Square
    public let to: Square
    /// Offered kinds, in `PieceKind.promotionChoices` order.
    public let choices: [PieceKind]
    /// The legal moves behind the choices (one per kind, more if an augment duplicates a move).
    public let hints: [MoveHint]

    public init(from: Square, to: Square, choices: [PieceKind], hints: [MoveHint]) {
        self.from = from
        self.to = to
        self.choices = choices
        self.hints = hints
    }
}

/// A result that did not come from the rules engine (resignation, agreed draw).
public struct ManualOutcome: Equatable, Sendable {
    public let winner: PlayerColor?
    public let reason: EndReason

    public init(winner: PlayerColor?, reason: EndReason) {
        self.winner = winner
        self.reason = reason
    }
}

/// Everything the board needs to animate the last played action.
public struct MoveAnimationBatch: Equatable, Sendable {
    /// Increases by one for every applied play action; use it as an animation trigger.
    public let sequence: Int
    public let events: [StepEvent]
    public let mover: PlayerColor?
    /// The action left the mover's opponent in check (drives the check sound).
    public let givesCheck: Bool

    public init(sequence: Int, events: [StepEvent], mover: PlayerColor?, givesCheck: Bool = false) {
        self.sequence = sequence
        self.events = events
        self.mover = mover
        self.givesCheck = givesCheck
    }
}

/// Everything the bot needs to choose its next action, copied out of the controller.
public struct BotSearchRequest: Sendable {
    public let state: MatchState
    public let color: PlayerColor
    public let strength: Int
    public let skill: BotSkill
    public let engine: ChessEngine
    /// UI tests only: replies that win over the search.
    var scenario: MatchScenario?
}

/// Owns one live match: the engine state, the human's input (tap-tap moves, promotion,
/// confirm-move, draft picks), the bot opponent, clocks, and
/// recording the result. UI-free so it is fully testable on Linux.
@MainActor
@Observable
public final class MatchController {
    // MARK: Configuration

    public let setup: MatchSetup
    public let engine: ChessEngine
    /// Moves on by the time the app spent in the background.
    public private(set) var startTime: Date
    public private(set) var settings: GameSettings

    // MARK: Engine state

    /// Settable inside the module so tests can hand a match its augments.
    public internal(set) var state: MatchState {
        didSet {
            doubleTimeCache = nil
            swapCache = nil
            noteMoves(from: oldValue)
        }
    }
    /// See LiveMoves.swift.
    var liveMoves = LiveMoves()
    public internal(set) var projection: MatchProjection

    // MARK: Input state

    public internal(set) var selectedSquare: Square?
    public private(set) var moveHints: [MoveHint] = []
    public private(set) var pendingPromotion: PendingPromotion?
    public internal(set) var pendingConfirmMove: MoveHint?

    // Card input (see MatchController+Cards.swift).

    /// Twin Step's pairs while that mode is on.
    var twinStepPairs: [MultiMove]?
    /// The previewed first step of either two-step mode.
    var previewedStep: StepEvent?
    /// Where the Rook goes when `previewedStep` castles.
    var previewedRook: (from: Square, to: Square)?
    /// The legal swaps while the swap mode is on.
    var swapMoves: [AbilityActivation]?
    /// Listed once per state: listing on every view update costs too much.
    @ObservationIgnored var doubleTimeCache: [MultiMove]?
    @ObservationIgnored var swapCache: [AbilityActivation]?

    // MARK: Animation

    public internal(set) var lastStepEvents: [StepEvent] = []
    public internal(set) var moveSequence: Int = 0
    public internal(set) var lastActionMover: PlayerColor?
    public internal(set) var lastGivesCheck = false
    /// Counts taps that tried to move the selected piece somewhere it can't go (drives the "nope" sound).
    public internal(set) var rejectedTaps = 0
    /// Why the last tap was refused, if it was because of the King. The next tap replaces it.
    public private(set) var moveNotice: MoveNotice?
    @ObservationIgnored private var noticeCount = 0

    // MARK: Flow

    public private(set) var botThinking: Bool = false
    public internal(set) var manualOutcome: ManualOutcome?
    public private(set) var recordedMatch: MatchRecord?
    /// The record has reached the disk, so nothing is lost when the saved match goes.
    @ObservationIgnored private(set) var recordIsOnDisk = false
    /// Set when the human's draft timer expires and auto-picks an augment; cleared on manual draft input.
    public internal(set) var lastAutoPickedAugment: AugmentID?
    /// True while the app is in the background: clocks, draft timers and the bot all stop.
    public private(set) var isPaused: Bool = false

    // MARK: Clocks

    /// Milliseconds the side to move has spent on the current turn (not yet charged to the engine).
    var turnElapsedMs: Int = 0
    /// Milliseconds the active human has spent on the current draft pick.
    var draftElapsedMs: Int = 0

    // MARK: Online (see MatchController+Remote.swift)

    /// Set once for a match against a friend online; nil for bot and same-phone matches.
    @ObservationIgnored var remote: RemoteMatch?
    /// An action is on its way to the referee; input stays locked until it is answered.
    public internal(set) var awaitingReferee = false
    /// The referee has started the clocks.
    var refereeStarted = false
    /// The friend's own draft timer, counted for display.
    var friendDraftElapsedMs = 0

    // MARK: Saving (see MatchController+Saving.swift)

    /// Called after every change of a local match, with everything settled.
    @ObservationIgnored var onSave: (@MainActor () -> Void)?
    /// The rules and cards this match was begun with.
    @ObservationIgnored var rulesNumber = rulesVersion
    /// Clock and draft time not written yet.
    @ObservationIgnored var unsavedMs = 0
    @ObservationIgnored var lastSavedInput: SavedInput?
    @ObservationIgnored private var pausedAt: Date?
    /// At most this much clock time is lost when the app is killed.
    static let saveIntervalMs = 5000

    // MARK: Init

    public convenience init(setup: MatchSetup, settings: GameSettings,
                            engine: ChessEngine = ChessEngine(), startTime: Date = Date()) {
        let config = MatchConfig(
            seed: MatchSeed(setup.seed ?? UInt64.random(in: 1...UInt64.max)),
            rules: .current,
            clock: setup.timeControl.clock,
            draft: setup.effectiveDraftConfig,
            startFEN: setup.scenario?.startFEN,
            augmentPool: setup.scenario?.pool)
        self.init(setup: setup, settings: settings, config: config, engine: engine, startTime: startTime)
    }

    /// Designated initializer; tests use it to start from a custom position or rule set.
    init(setup: MatchSetup, settings: GameSettings, config: MatchConfig,
         engine: ChessEngine = ChessEngine(), startTime: Date = Date()) {
        self.setup = setup
        self.settings = settings
        self.engine = engine
        self.startTime = startTime

        // The default catalog with a valid draft style always succeeds; the fallbacks keep a
        // bad custom config from ever crashing the app.
        var plain = config
        plain.draft = .none
        var initial: MatchState
        if let s = try? engine.newMatch(config) {
            initial = s
        } else if let s = try? engine.newMatch(plain) {
            initial = s
        } else if let s = try? engine.newMatch(.classic()) {
            initial = s
        } else {
            preconditionFailure("ChessEngine.newMatch failed for every fallback config")
        }
        setup.scenario?.deal(into: &initial)
        state = initial
        // White always starts.
        let viewer: PlayerColor = setup.opponentKind == .samePhone ? .white : setup.humanColor
        projection = engine.projection(initial, viewer: viewer)
    }

    // MARK: - Derived: roles

    public var isPassAndPlay: Bool { setup.opponentKind == .samePhone }

    public var isFinished: Bool { manualOutcome != nil || state.isOver }

    /// The human whose input the match is waiting on (the device holder).
    public var activeHumanColor: PlayerColor {
        guard isPassAndPlay else { return setup.humanColor }
        switch state.phase {
        case .draft(let d):
            return PlayerColor.allCases.first { !d[$0].locked } ?? state.sideToMove
        case .play, .over:
            return state.sideToMove
        }
    }

    /// The side drawn at the bottom of the board.
    public var viewerColor: PlayerColor {
        guard isPassAndPlay else { return setup.humanColor }
        return settings.turnBoardToPlayer ? activeHumanColor : .white
    }

    public var bottomColor: PlayerColor { viewerColor }
    public var topColor: PlayerColor { viewerColor.opponent }

    public var isHumanTurn: Bool {
        !isFinished && state.phase == .play && !isRemoteInputLocked
            && (isPassAndPlay || state.sideToMove == setup.humanColor)
    }

    public var needsBotAction: Bool {
        !isFinished && !isPaused && setup.opponentKind == .bot && engine.actors(state).contains(setup.opponentColor)
    }

    /// The draft the active human can still act on (nil once locked, hidden or finished).
    public var activeDraftView: DraftView? {
        guard !isFinished, projection.phase == .draft,
              let draft = projection.draft, !draft.locked else { return nil }
        return draft
    }

    public func playerName(for color: PlayerColor) -> String {
        color == setup.humanColor ? setup.playerName : setup.opponentName
    }

    public func hud(for color: PlayerColor) -> PlayerHUD { projection.players[color.rawValue] }

    /// Full turns after which the next draft opens (nil when no draft is left).
    public var nextDraftFullTurn: Int? {
        let stages = state.config.draft.stagesAfterFullTurns
        let i = state.nextStageIndex
        return stages.indices.contains(i) ? stages[i] : nil
    }

    /// The last applied play action, bundled for the board animation.
    public var animationBatch: MoveAnimationBatch {
        MoveAnimationBatch(sequence: moveSequence, events: lastStepEvents, mover: lastActionMover,
                           givesCheck: lastGivesCheck)
    }

    // MARK: - Derived: result

    public var winnerColor: PlayerColor? {
        if let manual = manualOutcome { return manual.winner }
        return state.outcome?.winner
    }

    /// Whose opening clips the board plays.
    public var effectAudience: EffectAudience {
        EffectAudience(isOnline: setup.opponentKind == .remote, viewer: isPassAndPlay ? nil : setup.humanColor)
    }
    /// The same for the whole match, also after a rejoin (which sets the match up anew).
    public var lastingID: UUID { remote?.recordID ?? setup.id }

    public var endReason: EndReason? {
        if let manual = manualOutcome { return manual.reason }
        return engine.countingSixthCheck(state).outcome.map { Self.endReason(for: $0.reason) }
    }

    /// The king that topples when the match ended by checkmate or king capture; nil for every other ending.
    public var kingFall: KingFall? {
        guard endReason?.fellsKing == true, let winner = winnerColor else { return nil }
        return KingFall.find(loser: winner.opponent, events: lastStepEvents, squares: projection.squares)
    }

    /// Result from the point of view of `setup.humanColor`.
    public var matchResult: MatchResult? {
        guard isFinished else { return nil }
        guard let winner = winnerColor else { return .draw }
        return winner == setup.humanColor ? .win : .loss
    }

    static func endReason(for reason: OutcomeReason) -> EndReason {
        switch reason {
        case .kingCaptured: .kingCaptured
        case .checkmate: .checkmate
        case .stalemate, .noLegalAction: .stalemate
        case .timeout: .timeout
        case .timeoutInsufficientMaterial: .timeoutDraw
        case .maxPlies: .moveLimit
        case .threefoldRepetition: .repetition
        case .fiftyMoveRule: .fiftyMoves
        case .insufficientMaterial: .insufficientMaterial
        case .augmentWin: .sixfoldCheck
        }
    }

    // MARK: - Derived: clocks

    /// Remaining time for `color` including the time the running side has already used
    /// this turn; nil for untimed matches.
    public func liveClockMs(for color: PlayerColor) -> Int? {
        guard let base = state[player: color].clockMs else { return nil }
        guard state.phase == .play, !isFinished,
              state.sideToMove == color else { return base }
        return max(0, base - turnElapsedMs)
    }

    /// Time left on the active human's draft timer.
    public var liveDraftRemainingMs: Int {
        guard state.draft != nil, let draft = projection.draft else { return state.rules.draftTimeLimitMs }
        // Once the active player has locked in (or timed out) there is nothing left to count down.
        return draft.locked ? 0 : max(0, draft.timeRemainingMs - draftElapsedMs)
    }

    // MARK: - Settings

    public func updateSettings(_ newSettings: GameSettings) {
        settings = newSettings
        if !newSettings.confirmMoves { pendingConfirmMove = nil }
        refreshProjection()
    }

    // MARK: - Board input

    public func tapSquare(_ square: Square) {
        guard isHumanTurn, pendingPromotion == nil else { return }
        handleTap(square)
        saveInputIfChanged()
    }

    private func handleTap(_ square: Square) {
        moveNotice = nil

        if let pending = pendingConfirmMove {
            if pending.to == square {
                confirmPendingMove()
                return
            }
            pendingConfirmMove = nil
        }

        if let swapInput { return tapInSwap(square, swapInput) }

        let input = twoStep
        if let from = selectedSquare {
            let targets = moveHints.filter { $0.to == square }
            if !targets.isEmpty {
                chooseDestination(targets, from: from, to: square)
                return
            }
            if square == from {
                // Tapping the previewed piece a second time takes its step back.
                if input?.source == DoubleTime.id, input?.firstStep?.landedOn == square {
                    takeBackFirstStep()
                } else {
                    deselect()
                }
                return
            }
        }

        // Once a step is previewed (always with Twin Step) only the pairs say what may move, and
        // from where: the previewed piece may stand on a square the board still shows empty.
        let byPairs = input.map { $0.source == TwinStep.id || $0.firstStep != nil } ?? false
        let isMine = state.position[square]?.color == state.sideToMove
        let hints = byPairs ? input.map { twoStepHints(from: square, in: $0) } ?? []
            : isMine ? engine.moveHints(state, from: square) : []

        // Tapping the first piece again takes its step back (a highlighted target wins above).
        if hints.isEmpty, let input, let step = input.firstStep,
           step.move.from == square || (input.source == DoubleTime.id && step.landedOn == square) {
            takeBackFirstStep()
            return
        }

        // With standard endings a piece that cannot go anywhere is not selected.
        if byPairs || state.rules.isStandard ? !hints.isEmpty : isMine {
            selectedSquare = square
            moveHints = hints
            return
        }
        if let reason = refusalReason(square, input) {
            noticeCount += 1
            moveNotice = MoveNotice(reason, number: noticeCount)
        }
        if selectedSquare != nil { rejectedTaps += 1 }
        deselect()
    }

    /// Why nothing happens on a tap on `square`; nil if it is not because of the King.
    private func refusalReason(_ square: Square, _ input: TwoStepInput?) -> MoveNotice.Reason? {
        let first = input.flatMap { input in input.first.map { (source: input.source, move: $0) } }
        if let from = selectedSquare, let refusal = engine.refusal(state, after: first, from: from, to: square) {
            return input != nil && first == nil && refusal == .staysInCheck ? .firstStep : .move(refusal)
        }
        guard engine.isHeldByKing(state, after: first, square) else { return nil }
        // A previewed first step has already answered the check.
        return .pieceHeld(inCheck: first == nil && engine.isInCheck(state, state.sideToMove))
    }

    public func choosePromotion(_ kind: PieceKind) {
        guard let pending = pendingPromotion,
              let hint = Self.preferred(pending.hints.filter { $0.promotion == kind }) else { return }
        pendingPromotion = nil
        stage(hint)
        saveInputIfChanged()
    }

    public func cancelPromotion() {
        pendingPromotion = nil
    }

    public func confirmPendingMove() {
        guard isHumanTurn, let hint = pendingConfirmMove else { return }
        pendingConfirmMove = nil
        commitHuman(hint.action)
    }

    public func cancelPendingMove() {
        pendingConfirmMove = nil
    }

    public func activateAbility(_ ability: AbilityActivation) {
        guard isHumanTurn else { return }
        commitHuman(.ability(ability))
    }

    // MARK: - Draft input

    public func pickDraft(slot: Int) {
        lastAutoPickedAugment = nil
        humanDraftAction(.draftPick(slot: slot))
    }

    public func rerollDraft(slot: Int) {
        lastAutoPickedAugment = nil
        humanDraftAction(.draftReroll(slot: slot))
    }

    private func humanDraftAction(_ action: Action) {
        guard !isFinished, state.draft != nil else { return }
        if remote != nil { return submit(action) }
        let mover = activeHumanColor
        guard apply(action, by: mover, elapsedMs: draftElapsedMs) else { return }
        draftElapsedMs = 0
        refreshProjection()
        save()
    }

    // MARK: - Clock

    /// Stops (true) or resumes (false) clocks, draft timers and bot turns, e.g. while backgrounded.
    public func setPaused(_ paused: Bool, now: Date = Date()) {
        // The referee's clock runs on whatever this phone does.
        guard remote == nil, paused != isPaused else { return }
        isPaused = paused
        if paused {
            pausedAt = now
            // The app may be killed any time from here.
            save()
        } else if let since = pausedAt {
            startTime += max(0, now.timeIntervalSince(since))
            pausedAt = nil
        }
    }

    /// Without the time in the background.
    func playedSeconds(at now: Date) -> Double {
        max(0, (pausedAt ?? now).timeIntervalSince(startTime))
    }

    /// Advances the running clock (play) or the draft timer by `elapsedMs`. The app calls `runClock`.
    func tick(elapsedMs: Int) {
        if remote != nil { return tickRemote(elapsedMs: elapsedMs) }
        guard elapsedMs > 0, !isPaused, !isFinished, !botThinking else { return }
        switch state.phase {
        case .play:
            let side = state.sideToMove
            guard let remaining = state[player: side].clockMs else { return }
            turnElapsedMs += elapsedMs
            if remaining - turnElapsedMs <= 0 {
                var next = state
                if engine.timeout(side, state: &next) {
                    state = next
                    turnElapsedMs = 0
                    clearSelection()
                    refreshProjection()
                    return save()
                }
            }
        case .draft(let d):
            let color = activeHumanColor
            guard !d[color].locked else { return }
            draftElapsedMs += elapsedMs
            if liveDraftRemainingMs <= 0 {
                var next = state
                if engine.timeout(color, state: &next) {
                    let resolvedDraft = next.draftHistory.count > state.draftHistory.count
                    state = next
                    if resolvedDraft, let picks = next.draftHistory.last?.picks, color.rawValue < picks.count {
                        lastAutoPickedAugment = picks[color.rawValue]
                    } else {
                        lastAutoPickedAugment = next.draft?[color].pick
                    }
                    draftElapsedMs = 0
                    turnElapsedMs = 0
                    clearSelection()
                    refreshProjection()
                    return save()
                }
            }
        case .over:
            return
        }
        unsavedMs += elapsedMs
        if unsavedMs >= Self.saveIntervalMs { save() }
    }

    // MARK: - Bot

    public func setBotThinking(_ thinking: Bool) {
        botThinking = thinking
    }

    /// Plays one bot action (a draft pick/reroll or a move) synchronously. Returns false if the
    /// bot has nothing to do. The app uses the off-main pair below instead.
    @discardableResult
    public func performBotActionIfNeeded() -> Bool {
        guard let request = botSearchRequest() else { return false }
        defer { botThinking = false }
        guard let action = Self.searchBotAction(request) else { return false }
        return applyBotAction(action, for: request)
    }

    /// A value snapshot the bot can search on any thread; nil when the bot has nothing to do.
    public func botSearchRequest() -> BotSearchRequest? {
        guard needsBotAction else { return nil }
        let bot = setup.opponent ?? BotRoster.lowest
        return BotSearchRequest(state: state, color: setup.opponentColor,
                                strength: bot.strength, skill: bot.skill, engine: engine,
                                scenario: setup.scenario)
    }

    /// Runs the bot search. Pure and `Sendable`, so callers can run it off the main actor.
    public nonisolated static func searchBotAction(_ request: BotSearchRequest) -> Action? {
        if let pick = request.scenario?.pick(in: request.state, for: request.color) { return pick }
        if let scenario = request.scenario,
           let reply = scenario.reply(in: request.engine.legalActions(
               request.state, for: request.color, includingOptionalMultiMoves: false)) {
            return reply
        }
        return BotPlayer(strength: request.strength, skill: request.skill, engine: request.engine)
            .chooseAction(in: request.state, for: request.color)
    }

    /// Applies a searched action if the match hasn't moved on since `request` was taken
    /// (resign, pause, flag fall or a new state all make it stale).
    @discardableResult
    public func applyBotAction(_ action: Action, for request: BotSearchRequest) -> Bool {
        guard needsBotAction, request.state == state, request.color == setup.opponentColor else { return false }
        let color = request.color
        var elapsed = 0
        if state.phase == .play {
            elapsed = max(400, turnElapsedMs)
            if let remaining = state[player: color].clockMs { elapsed = min(elapsed, max(0, remaining - 1)) }
        }
        guard apply(action, by: color, elapsedMs: elapsed) else { return false }
        refreshProjection()
        save()
        return true
    }

    // MARK: - Ending the match

    public func resign(by color: PlayerColor? = nil) {
        guard !isFinished else { return }
        // Online, the match ends when the referee says so.
        if let remote { return remote.output.resign() }
        let resigning = color ?? (isPassAndPlay ? activeHumanColor : setup.humanColor)
        manualOutcome = ManualOutcome(winner: resigning.opponent, reason: .resignation)
        finishManually()
    }

    public func agreeDraw() {
        guard !isFinished else { return }
        // Online, this is only an offer: the friend answers it.
        if let remote { return remote.output.offerDraw() }
        manualOutcome = ManualOutcome(winner: nil, reason: .drawAgreed)
        finishManually()
    }

    private func finishManually() {
        clearSelection()
        botThinking = false
        refreshProjection()
        save()
    }

    /// Writes the finished match into `store` exactly once: its id is the match's, and the store
    /// takes every id once. Ranked games carry the Elo change.
    @discardableResult
    public func recordIfFinished(into store: AppStore, now: Date = Date()) -> MatchRecord? {
        guard isFinished, recordedMatch == nil,
              let result = matchResult, let reason = endReason else { return nil }

        var before: Int?
        var after: Int?
        if setup.mode == .ranked {
            let rating = store.profile.rating
            let delta = Elo.delta(player: rating, opponent: setup.opponent?.rating ?? rating,
                                  score: result.score, gamesPlayed: store.profile.rankedGames)
            before = rating
            after = rating + delta
        }

        let me = setup.humanColor
        var record = MatchRecord(
            id: lastingID, date: now, mode: setup.mode, opponentName: setup.opponentName,
            opponentBotID: setup.opponent?.id, playedWhite: setup.playedWhite, result: result,
            ratingBefore: before, ratingAfter: after, turns: state.fullTurnsCompleted,
            durationSeconds: max(remoteSecondsPlayed, Int(playedSeconds(at: now))), endReason: reason,
            timeControl: setup.timeControl,
            playerAugments: state[player: me].augments.map(\.id.rawValue),
            opponentAugments: state[player: me.opponent].augments.map(\.id.rawValue),
            stageTiers: setup.kind == .classic ? [] : state.tierPattern, online: remote == nil ? nil : true,
            classic: setup.kind == .classic ? true : nil)
        // The moves first: killed in between, the match is recorded on the next launch. Without them
        // the result still counts. A scenario does not start where its log does.
        if setup.scenario == nil { store.archive.save(archivedGame(), id: record.id) }
        recordIsOnDisk = store.record(record)
        if recordIsOnDisk { store.pruneArchive() }
        // The store is the source of truth for the final rating numbers.
        if let stored = store.matches.first(where: { $0.id == record.id }) { record = stored }
        recordedMatch = record
        return record
    }

    // MARK: - Internals

    private static func preferred(_ hints: [MoveHint]) -> MoveHint? {
        hints.first { $0.origin == .classic } ?? hints.first
    }

    private func chooseDestination(_ targets: [MoveHint], from: Square, to: Square) {
        let promotions = targets.filter { $0.promotion != nil }
        guard !promotions.isEmpty else {
            if let hint = Self.preferred(targets) { stage(hint) }
            return
        }
        if settings.autoQueen {
            if let hint = Self.preferred(promotions.filter { $0.promotion == .queen }) ?? Self.preferred(promotions) {
                stage(hint)
            }
        } else {
            let choices = PieceKind.promotionChoices.filter { kind in promotions.contains { $0.promotion == kind } }
            pendingPromotion = PendingPromotion(from: from, to: to, choices: choices, hints: promotions)
        }
    }

    /// Previews a first step, plays the move, or parks it until the player confirms. In the
    /// Double Time mode a move that starts no pair (a King capture among them) is a normal move.
    func stage(_ hint: MoveHint) {
        if let input = twoStep, input.firstStep == nil, case .move(let move) = hint.action,
           input.source == TwinStep.id || input.startsPair(move) {
            preview(move)
        } else if settings.confirmMoves {
            pendingConfirmMove = hint
        } else {
            commitHuman(hint.action)
        }
    }

    func commitHuman(_ action: Action) {
        if remote != nil { return submit(action) }
        let mover = activeHumanColor
        guard apply(action, by: mover, elapsedMs: turnElapsedMs) else {
            clearSelection()
            return
        }
        refreshProjection()
        save()
    }

    /// Applies `action` to the engine state. On success resets per-turn timers, clears input
    /// state and, for play actions, publishes the step events for animation.
    private func apply(_ action: Action, by color: PlayerColor, elapsedMs: Int) -> Bool {
        var next = state
        do {
            try engine.apply(action, by: color, elapsedMs: elapsedMs, to: &next)
        } catch {
            return false
        }
        state = next
        clearSelection()
        turnElapsedMs = 0
        if !action.isDraftAction {
            // A flag fall resolves before the move, so the old events would be stale.
            if next.outcome?.reason.isFlagFall != true {
                lastStepEvents = next.lastEvents
                lastActionMover = color
                lastGivesCheck = next.outcome == nil && engine.isInCheck(next, color.opponent)
                moveSequence += 1
            }
        }
        if state.phase == .play { draftElapsedMs = 0 }
        return true
    }

    /// Drops all pending input, the card modes included. The Double Time mode follows from the
    /// state, so it is open again as soon as the turn can be played.
    func clearSelection() {
        twinStepPairs = nil
        swapMoves = nil
        previewedStep = nil
        deselect()
    }

    func deselect() {
        selectedSquare = nil
        moveHints = []
        pendingPromotion = nil
        pendingConfirmMove = nil
    }

    func refreshProjection() {
        // A hot-seat draft must show the offers of whoever is picking, whatever the board orientation.
        let viewer: PlayerColor = (isPassAndPlay && state.draft != nil) ? activeHumanColor : viewerColor
        projection = engine.boardProjection(engine.countingSixthCheck(state), viewer: viewer)
    }
}

extension ChessEngine {
    /// The projection the boards draw, with the marks of a swap.
    func boardProjection(_ state: MatchState, viewer: PlayerColor) -> MatchProjection {
        var view = projection(state, viewer: viewer)
        // A swap has no step events to mark its squares from. `squares` is in square order.
        if let swap = state.lastSwap {
            view.squares[swap[0].index].overlays.append(.lastMoveFrom)
            view.squares[swap[1].index].overlays.append(.lastMoveTo)
        }
        return view
    }
}

extension MatchState {
    /// The two squares of the last play action if it was a Vanguard Swap. Read from the log, so it
    /// holds through a draft that follows, and after a rejoin.
    var lastSwap: [Square]? {
        // A flag fall is logged with the action that was never played.
        var unplayed = outcome?.reason.isFlagFall == true
        for entry in log.reversed() {
            guard case .action(_, let action, _) = entry else {
                // A timer the host reported: no action was left unplayed.
                unplayed = false
                continue
            }
            if action.isDraftAction { continue }
            if unplayed {
                unplayed = false
                continue
            }
            guard case .ability(let ability) = action, ability.source == VanguardSwap.id else { return nil }
            return ability.squares
        }
        return nil
    }
}
