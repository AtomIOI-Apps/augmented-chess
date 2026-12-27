import ChessCore

/// The short text shown when a move is refused because of the King.
public struct MoveNotice: Equatable, Sendable {
    enum Reason: Equatable {
        case move(MoveRefusal)
        /// The first move of a two-step turn does not answer the check.
        case firstStep
        /// The tapped piece has moves, but none that keeps the King safe.
        case pieceHeld(inCheck: Bool)
    }

    public let text: String
    /// Differs for every refused tap, so the same text can be shown again.
    public let number: Int

    init(_ reason: Reason, number: Int) {
        self.number = number
        text = switch reason {
        case .move(.staysInCheck): "Your King is in check. Protect it first."
        case .move(.exposesKing): "That would leave your King in check."
        case .move(.kingIntoCheck): "Your King can't move into check."
        case .move(.castling): "You can't castle out of, through or into check."
        case .firstStep: "Your first move must protect your King."
        case .pieceHeld(inCheck: false): "This piece can't move: your King would be in check."
        case .pieceHeld(inCheck: true): "Your King is in check. This piece can't help."
        }
    }
}
