// The sixth check of Sixfold Check that is mate as well. The engine tests for mate first and does not
// count the check any more; the referee compares that count, so it stays as it is. The player went for
// the sixth check, so everything on the screen and in the history shows the card's win.

import ChessCore

extension ChessEngine {
    /// `state` with the check of a mating turn counted if that makes it a Sixfold win; else unchanged.
    func countingSixthCheck(_ state: MatchState) -> MatchState {
        guard state.rules.isStandard, let outcome = state.outcome, outcome.reason == .checkmate, let winner = outcome.winner,
              state.owned(SixfoldCheck.id, by: winner) != nil, let card = catalog.behavior(SixfoldCheck.id),
              // A mate that a draft brought about came after its turn was counted.
              case .action(winner, let action, _)? = state.log.last, !action.isDraftAction else { return state }
        var counted = state
        counted.phase = .play
        card.turnSettled(mover: winner, owner: winner, state: &counted, engine: self)
        return counted.isOver ? counted : state
    }
}
