import ChessCore

/// A turn of up to two steps being put together on the board (Twin Step, Double Time). Nothing
/// moves on the board until the turn commits.
public struct TwoStepInput: Equatable, Sendable {
    /// The card behind the turn.
    public let source: AugmentID
    /// The previewed first step, or nil while the player is still picking it. `landedOn` is where
    /// the piece now stands: its start square if a shield absorbed the capture.
    public let firstStep: StepEvent?
    /// Every legal pair on the board the turn started from.
    let pairs: [MultiMove]

    /// The move of the previewed first step.
    public var first: Move? { firstStep?.move }

    /// Moves of the piece on `square` that can be the next step.
    func steps(from square: Square) -> [Move] {
        var out: [Move] = []
        for pair in pairs where pair.steps.count == 2 {
            let move: Move
            if let first {
                guard pair.steps[0] == first else { continue }
                move = pair.steps[1]
            } else {
                move = pair.steps[0]
            }
            if move.from == square, !out.contains(move) { out.append(move) }
        }
        return out
    }

    /// Some second step can follow `move`.
    func startsPair(_ move: Move) -> Bool {
        pairs.contains { $0.steps.count == 2 && $0.steps[0] == move }
    }
}

/// The name from when Twin Step was the only two-step card.
public typealias TwinStepInput = TwoStepInput

/// The Vanguard Swap mode: pick one of the usable pieces, then one of its partners.
public struct SwapInput: Equatable, Sendable {
    /// The chosen piece's square, or nil while none is chosen.
    public let chosen: Square?
    /// Every legal swap, each pair once.
    let swaps: [AbilityActivation]

    /// Squares whose piece can be swapped, in square order.
    public var usableSquares: [Square] {
        Set(swaps.flatMap(\.squares)).sorted { $0.index < $1.index }
    }

    /// Squares the chosen piece can change places with; empty while none is chosen.
    public var partners: [Square] {
        guard let chosen else { return [] }
        return swaps.filter { $0.squares.contains(chosen) }
            .flatMap { $0.squares.filter { $0 != chosen } }
            .sorted { $0.index < $1.index }
    }

    func swap(_ a: Square, _ b: Square) -> AbilityActivation? {
        swaps.first { $0.squares.contains(a) && $0.squares.contains(b) }
    }
}
