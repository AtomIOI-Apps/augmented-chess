// Input for the cards that change how a turn is put together: Twin Step, Double Time and
// Vanguard Swap.

import ChessCore

extension MatchController {
    // MARK: - Two-step turns

    /// The two-step turn being put together. Twin Step is opened by the player. Double Time is
    /// open by itself whenever the human to move may move twice.
    public var twoStep: TwoStepInput? {
        if let twinStep { return twinStep }
        guard swapMoves == nil, let pairs = doubleTimePairs else { return nil }
        return TwoStepInput(source: DoubleTime.id, firstStep: previewedStep, pairs: pairs)
    }

    /// Non-nil while the two-Pawn mode is on.
    public var twinStep: TwoStepInput? {
        twinStepPairs.map { TwoStepInput(source: TwinStep.id, firstStep: previewedStep, pairs: $0) }
    }

    private var doubleTimePairs: [MultiMove]? {
        guard isHumanTurn else { return nil }
        let pairs = doubleTimeCache ?? engine.optionalMultiMoves(state, for: state.sideToMove, source: DoubleTime.id)
            .filter { $0.steps.count == 2 }
        doubleTimeCache = pairs
        return pairs.isEmpty ? nil : pairs
    }

    /// The human to move holds an unspent Twin Step and has at least one legal pair.
    public var twinStepAvailable: Bool {
        isHumanTurn
            && !engine.optionalMultiMoves(state, for: state.sideToMove, source: TwinStep.id, limit: 1).isEmpty
    }

    public func beginTwinStep() {
        guard isHumanTurn, twinStepPairs == nil else { return }
        let pairs = engine.optionalMultiMoves(state, for: state.sideToMove, source: TwinStep.id)
        guard !pairs.isEmpty else { return }
        clearSelection()
        twinStepPairs = pairs
        saveInputIfChanged()
    }

    public func cancelTwinStep() {
        guard twinStepPairs != nil else { return }
        clearSelection()
        saveInputIfChanged()
    }

    /// Commits the previewed Double Time step as an ordinary move. Needs no further confirmation.
    public func playJustOneMove() {
        guard isHumanTurn, let input = twoStep, input.source == DoubleTime.id, let first = input.first else { return }
        commitHuman(.move(first))
    }

    /// Undoes the previewed first step; the mode stays open.
    public func takeBackFirstStep() {
        guard previewedStep != nil else { return }
        deselect()
        previewedStep = nil
        saveInputIfChanged()
    }

    func preview(_ move: Move) {
        // Played on a copy: only the step is kept, to show where its piece ends up.
        var probe = state
        guard (try? engine.apply(.move(move), by: state.sideToMove, elapsedMs: 0, to: &probe)) != nil,
              let step = probe.lastEvents.first else { return }
        deselect()
        previewedStep = step
        previewedRook = nil
        switch move.flag {
        case .castleKingside, .castleQueenside, .quickCastle:
            for from in Square.all {
                guard let rook = state.position[from], rook.kind == .rook, rook.color == step.mover,
                      let to = Square.all.first(where: { probe.position[$0]?.id == rook.id }), to != from else { continue }
                previewedRook = (from, to)
            }
        default:
            break
        }
    }

    func twoStepHints(from square: Square, in input: TwoStepInput) -> [MoveHint] {
        let mover = state.sideToMove
        return input.steps(from: square).map { move in
            // The first tap's action is only a carrier for the step; `stage` never commits it.
            let action: Action = input.first.map {
                .multiMove(MultiMove(source: input.source, steps: [$0, move]))
            } ?? .move(move)
            // The board still shows the position before the first step, so a second step may enter
            // a square its own side seems to hold.
            let target = state.position[move.to]
            let isCapture = move.flag == .enPassant || target.map { $0.color != mover } ?? false
            return MoveHint(
                action: action, to: move.to, origin: move.origin, isCapture: isCapture,
                capturesKing: target.map { $0.kind == .king && $0.color != mover } ?? false,
                promotion: move.promotion)
        }
    }

    // MARK: - Vanguard Swap

    private var legalSwaps: [AbilityActivation] {
        guard isHumanTurn else { return [] }
        if let swapCache { return swapCache }
        let mover = state.sideToMove
        var swaps: [AbilityActivation] = []
        // Listing the actions lists every move too: only worth it while the card is ready.
        if let card = state.owned(VanguardSwap.id, by: mover), card.cooldown == 0 {
            swaps = engine.legalActions(state, for: mover, includingOptionalMultiMoves: false).compactMap {
                if case .ability(let ability) = $0, ability.source == VanguardSwap.id { ability } else { nil }
            }
        }
        swapCache = swaps
        return swaps
    }

    /// The human to move holds a ready Vanguard Swap with at least one legal swap.
    public var swapAvailable: Bool { !legalSwaps.isEmpty }

    /// Non-nil while the swap mode is on.
    public var swapInput: SwapInput? {
        swapMoves.map { SwapInput(chosen: selectedSquare, swaps: $0) }
    }

    public func beginSwap() {
        guard swapMoves == nil else { return }
        let swaps = legalSwaps
        guard !swaps.isEmpty else { return }
        clearSelection()
        swapMoves = swaps
        saveInputIfChanged()
    }

    public func cancelSwap() {
        guard swapMoves != nil else { return }
        clearSelection()
        saveInputIfChanged()
    }

    /// A tap while the swap mode is on. A wrong tap leaves the mode and the choice as they are.
    func tapInSwap(_ square: Square, _ input: SwapInput) {
        if let chosen = input.chosen {
            if square == chosen { return deselect() }
            if let swap = input.swap(chosen, square) {
                return stage(MoveHint(
                    action: .ability(swap), to: square, origin: .augment(VanguardSwap.id), isCapture: false,
                    capturesKing: false, promotion: nil))
            }
        }
        if input.usableSquares.contains(square) {
            selectedSquare = square
        } else {
            rejectedTaps += 1
        }
    }
}
