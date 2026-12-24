// A single piece movement (one "step"). Turns are made of one or more steps — see `Action`.

public enum MoveFlag: UInt8, Hashable, Sendable, Codable {
    case normal
    case doublePush
    case enPassant
    case castleKingside
    case castleQueenside
    /// Quick Castling augment. `Move.to` is the ROOK's square, not where the King ends up.
    case quickCastle
}

/// How the piece travels. Decides the Capture-Shield bounce (ruling 5): sliders stop on the last
/// empty square before the target, steppers and jumpers return to their origin.
public enum Motion: UInt8, Hashable, Sendable, Codable {
    case step
    case slide
    case jump
}

/// Classic chess move vs one enabled by an augment. Drives the dual-tint move dots in the UI.
public enum MoveOrigin: Hashable, Sendable, Codable {
    case classic
    case augment(AugmentID)

    public var augmentID: AugmentID? {
        if case .augment(let id) = self { return id }
        return nil
    }
}

public struct Move: Hashable, Sendable, Codable, CustomStringConvertible {
    public var from: Square
    public var to: Square
    public var promotion: PieceKind?
    public var flag: MoveFlag
    public var motion: Motion
    public var origin: MoveOrigin

    public init(
        from: Square, to: Square, promotion: PieceKind? = nil, flag: MoveFlag = .normal,
        motion: Motion = .step, origin: MoveOrigin = .classic
    ) {
        self.from = from
        self.to = to
        self.promotion = promotion
        self.flag = flag
        self.motion = motion
        self.origin = origin
    }

    /// Long algebraic ("e2e4", "e7e8q").
    public var uci: String { from.name + to.name + (promotion.map { String($0.fenLetter) } ?? "") }

    public var description: String {
        switch origin {
        case .classic: uci
        case .augment(let id): "\(uci)[\(id.rawValue)]"
        }
    }

    /// Same physical movement (ignores origin/motion metadata).
    public func sameMovement(as other: Move) -> Bool {
        from == other.from && to == other.to && promotion == other.promotion && flag == other.flag
    }
}
