// What the boards draw for the cards that change squares, pieces and turns. The match state never
// changes here: a previewed first step is a drawing matter only.

import ChessCore

extension SquareView {
    /// This square falls with the next collapse.
    public var isCracked: Bool { overlays.contains(.cracking) }

    public var isHeir: Bool { piece?.kind == .pawn && status?.isHeir == true }

    /// Turns until a broken Glass Cannon shield is back; nil while it is whole.
    public var shieldTurnsLeft: Int? {
        guard piece != nil else { return nil }
        return badges.first { $0.source == GlassCannon.id }?.text.flatMap { Int($0) }
    }

    /// The gold ring. Heirs have a crown and broken shields a number instead.
    public var hasRing: Bool {
        piece != nil && ((status?.shield ?? 0) > 0
            || badges.contains { $0.source != HeirApparent.id && $0.source != GlassCannon.id })
    }
}

extension MatchController {
    /// The first Double Time step while it is only previewed.
    public var drawnStep: StepEvent? {
        guard previewedStep != nil, let input = twoStep, input.source == DoubleTime.id else { return nil }
        return input.firstStep
    }

    /// The squares with `drawnStep` played on them; nil when nothing is previewed.
    public var previewSquares: [SquareView]? {
        guard let step = drawnStep else { return nil }
        var squares = projection.squares
        if !step.shieldAbsorbed, step.captured != nil {
            Self.clear(&squares[(step.capturedOn ?? step.move.to).index])
        }
        // Lift both before setting either down: a castling King and Rook can trade squares.
        let rook = previewedRook.map { ($0.to, squares[$0.from.index]) }
        if let from = previewedRook?.from { Self.clear(&squares[from.index]) }
        var mover = squares[step.move.from.index]
        Self.clear(&squares[step.move.from.index])
        if let kind = step.move.promotion { mover.piece?.kind = kind }
        Self.place(mover, on: &squares[step.landedOn.index])
        if let (to, view) = rook { Self.place(view, on: &squares[to.index]) }
        return squares
    }

    private static func clear(_ view: inout SquareView) {
        view.piece = nil
        view.status = nil
        view.badges = []
        view.overlays.removeAll { $0 == .kingCapturable }
    }

    private static func place(_ source: SquareView, on view: inout SquareView) {
        view.piece = source.piece
        view.status = source.status
        view.badges = source.badges
    }

    /// Abilities one tap may play. A swap needs its two squares chosen first.
    public func tapAbilities(for color: PlayerColor) -> [AbilityActivation] {
        hud(for: color).abilities.filter { $0.source != VanguardSwap.id }
    }

    /// The pieces to mark in swap mode: all usable ones, then the neighbours of the chosen one.
    public var swapMarks: [Square] {
        guard let input = swapInput else { return [] }
        return input.chosen == nil ? input.usableSquares : input.partners
    }
}

extension MoveHint {
    public var confirmTitle: String {
        switch action {
        case .multiMove(let pair):
            pair.source == DoubleTime.id ? "Play both moves?" : "Move both pawns?"
        case .ability(let ability) where ability.source == VanguardSwap.id:
            "Swap these pieces?"
        case .move(let step) where step.flag == .quickCastle:
            "Castle?"
        default:
            "Move to \(to.name.uppercased())?"
        }
    }
}

public enum BoardSpeech {
    /// The lasting marks on the board. Empty in a match without these cards.
    public static func marks(_ squares: [SquareView]) -> String {
        var parts: [String] = []
        let cracked = squares.filter(\.isCracked).map(\.square.name)
        if !cracked.isEmpty { parts.append("Cracked: " + cracked.joined(separator: ", ")) }
        for view in squares where view.isHeir { parts.append("Heir on \(view.square.name)") }
        for view in squares {
            guard let left = view.shieldTurnsLeft else { continue }
            parts.append("Shield on \(view.square.name) back in \(left) \(left == 1 ? "turn" : "turns")")
        }
        return parts.joined(separator: ". ")
    }

    /// Who is in check and from where.
    public static func checks(_ checks: [CheckView], isMate: Bool) -> String {
        checks.map { check in
            let from = check.attackers.map(\.name).joined(separator: " and ")
            return "\(isMate ? "Checkmate" : "Check"). \(check.color == .white ? "White" : "Black") king on \(check.king.name)"
                + (from.isEmpty ? "" : ", attacked from \(from)")
        }
        .joined(separator: ". ")
    }

    /// `whose`: "Your" or "Elena's".
    public static func sixfold(_ whose: String, _ progress: HUDProgress) -> String {
        "\(whose) Sixfold flower: \(progress.value) of \(progress.goal) checks"
    }

    public static func swap(_ squares: [Square]) -> String? {
        squares.isEmpty ? nil : "Can be swapped: " + squares.map(\.name).joined(separator: ", ")
    }
}
