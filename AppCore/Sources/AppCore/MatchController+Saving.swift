// Taking a local match out of the controller and bringing it back.

import ChessCore
import Foundation

extension MatchController {
    /// Online the referee keeps the match. A scenario deals its cards outside the log.
    var canBeSaved: Bool { remote == nil && setup.opponentKind != .remote && setup.scenario == nil }

    /// The match as it stands, with the time used on this turn or pick.
    func savedMatch(now: Date = Date()) -> SavedMatch {
        var saved = SavedMatch(rulesNumber: rulesNumber, setup: StoredSetup(setup), state: state)
        saved.turnElapsedMs = turnElapsedMs
        saved.draftElapsedMs = draftElapsedMs
        saved.playedSeconds = playedSeconds(at: now)
        saved.savedAt = now
        saved.manualWinner = manualOutcome?.winner
        saved.manualReason = manualOutcome?.reason.rawValue
        saved.input = savedInput
        saved.effects = EffectMemory.shared.saved(for: lastingID)
        return saved
    }

    /// Goes on with a saved match under the rules and cards it was begun with. Nothing is replayed on
    /// the board; the time since it was saved does not count.
    /// - Parameter engine: only tests pass one.
    public convenience init(saved: SavedMatch, settings: GameSettings, engine: ChessEngine? = nil, now: Date = Date()) {
        let engine = engine ?? ChessEngine(catalog: AugmentCatalog.forRules(saved.rulesNumber) ?? .standard)
        self.init(setup: saved.matchSetup, settings: settings, config: saved.state.config, engine: engine,
                  startTime: now.addingTimeInterval(-saved.playedSeconds))
        rulesNumber = saved.rulesNumber
        state = saved.state
        manualOutcome = saved.manualOutcome
        turnElapsedMs = saved.turnElapsedMs
        draftElapsedMs = saved.draftElapsedMs
        refreshProjection()
        if let input = saved.input { resume(input) }
        lastSavedInput = savedInput
    }

    /// Puts a half-finished card turn together again. What is no longer possible is left out.
    private func resume(_ input: SavedInput) {
        guard isHumanTurn else { return }
        if input.mode == SavedInput.twin { beginTwinStep() }
        if input.mode == SavedInput.swap {
            beginSwap()
            if let chosen = input.chosen, swapInput?.usableSquares.contains(chosen) == true { selectedSquare = chosen }
        }
        if let step = input.firstStep, twoStep?.startsPair(step) == true { preview(step) }
    }

    /// What `savedMatch` keeps of the input; nil when no card turn is being put together.
    var savedInput: SavedInput? {
        let mode = twinStepPairs != nil ? SavedInput.twin : swapMoves != nil ? SavedInput.swap : nil
        guard mode != nil || previewedStep != nil else { return nil }
        return SavedInput(mode: mode, firstStep: previewedStep?.move, chosen: swapMoves == nil ? nil : selectedSquare)
    }

    /// Ends every path that changes the match, once its timers and the projection are settled.
    func save() {
        guard let onSave else { return }
        unsavedMs = 0
        lastSavedInput = savedInput
        onSave()
    }

    /// Ends every tap: most of them change nothing worth writing.
    func saveInputIfChanged() {
        if savedInput != lastSavedInput { save() }
    }

    /// The match screen's clock. A longer gap means the app stood still, and that time is nobody's.
    /// Online the referee's clock is right, however long the gap.
    public func runClock(elapsedMs: Int) {
        tick(elapsedMs: remote == nil ? min(elapsedMs, 1000) : elapsedMs)
    }
}
