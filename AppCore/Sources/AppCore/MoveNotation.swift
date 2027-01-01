// Moves as text, for the list and the VoiceOver of a review.

import ChessCore

public struct MoveText: Equatable, Sendable {
    public var text: String
    /// Spelled out for VoiceOver.
    public var spoken: String
    /// Cards that made the move possible; the list shows their icons.
    public var cards: [AugmentID] = []
    /// The same turn for someone who cannot read notation; empty when it moved no piece in the usual way.
    public var steps: [MoveStep] = []
    public var call: MoveCall?

    /// In plain words, such as "Knight takes Pawn on e5, check".
    public var plain: String {
        guard !steps.isEmpty else { return text.trimmingCharacters(in: ["+", "#"]) + (call.map { ", \($0.word)" } ?? "") }
        return steps.map(\.plain).joined(separator: ", then ") + (call.map { ", \($0.word)" } ?? "")
    }
}

/// What a turn did to the other King.
public enum MoveCall: Equatable, Sendable {
    case check, checkmate

    public var word: String { self == .check ? "check" : "checkmate" }
}

/// One step of a turn, to be shown with pictures of the pieces.
public struct MoveStep: Equatable, Sendable {
    public let piece: PieceKind
    /// Where it went, such as "f3".
    public let square: String
    /// What stood there or was taken on the way.
    public let taken: PieceKind?
    /// A shield held it off.
    public let isBlocked: Bool
    public let isCastling: Bool
    /// What a Pawn became.
    public let promotion: PieceKind?

    public var takes: Bool { taken != nil }

    public var plain: String {
        if isCastling { return "King castles" }
        if isBlocked { return "\(piece.spokenName) blocked by a shield on \(square)" }
        return piece.spokenName + (taken.map { " takes \($0.spokenName) on " } ?? " to ") + square
            + (promotion.map { ", becomes a \($0.spokenName)" } ?? "")
    }
}

enum MoveNotation {
    // MARK: - Turns

    /// Which of these squares hold a piece that could have made that step instead.
    typealias FindRivals = (_ others: [Square], _ step: Int) -> [Square]

    /// One played action. `after` is the state it led to.
    static func turn(_ action: Action, by mover: PlayerColor, before: MatchState, after: MatchState,
                     isMate: Bool, engine: ChessEngine) -> MoveText {
        turn(action, by: mover, before: before, after: after, isMate: isMate, engine: engine) { others, step in
            engine.legalOrigins(among: others, step: step, of: action, by: mover, in: before)
        }
    }

    static func turn(_ action: Action, by mover: PlayerColor, before: MatchState, after: MatchState,
                     isMate: Bool, engine: ChessEngine, findRivals: FindRivals) -> MoveText {
        let name = { (id: AugmentID) in engine.catalog.definition(id)?.name ?? id.rawValue }
        let isCheck = engine.isInCheck(after, mover.opponent)
        let suffix = isMate ? "#" : isCheck ? "+" : ""
        let call = isMate ? ", checkmate" : isCheck ? ", check" : ""

        if case .ability(let ability) = action {
            let squares = ability.squares.map(\.name)
            let isSwap = ability.source == VanguardSwap.id
            return MoveText(
                text: ([isSwap ? "Swap" : name(ability.source)] + (squares.isEmpty ? [] : [squares.joined(separator: "–")]))
                    .joined(separator: " ") + suffix,
                spoken: ([name(ability.source)] + (squares.isEmpty ? [] : [squares.joined(separator: " and ")]))
                    .joined(separator: ", ") + call,
                cards: [ability.source], call: isMate ? .checkmate : isCheck ? .check : nil)
        }

        let events = after.lastEvents
        var cards = events.compactMap(\.move.origin.augmentID)
        if case .multiMove(let multi) = action { cards.append(multi.source) }
        cards = cards.enumerated().filter { cards.firstIndex(of: $0.element) == $0.offset }.map(\.element)

        var texts: [String] = [], spoken: [String] = []
        for (step, event) in events.enumerated() {
            let isLast = step == events.count - 1
            let rivals = rivals(of: event, step: step, events: events, before: before, find: findRivals)
            texts.append(text(event, rivals: rivals, suffix: isLast ? suffix : ""))
            spoken.append(speech(event, rivals: rivals))
        }
        let with = cards.isEmpty ? "" : ", with " + cards.map(name).joined(separator: " and ")
        return MoveText(text: texts.joined(separator: " · "), spoken: spoken.joined(separator: ", then ") + call + with,
                        cards: cards, steps: events.map(step), call: isMate ? .checkmate : isCheck ? .check : nil)
    }

    private static func step(_ event: StepEvent) -> MoveStep {
        MoveStep(piece: event.pieceKind, square: event.move.to.name, taken: event.captured?.kind, isBlocked: event.shieldAbsorbed,
                 isCastling: castling(event.move) != nil, promotion: event.shieldAbsorbed ? nil : event.move.promotion)
    }

    private static func text(_ event: StepEvent, rivals: [Square], suffix: String) -> String {
        let move = event.move
        if let castling = castling(move) { return (castling.isLong ? "O-O-O" : "O-O") + suffix }
        let takes = event.captured != nil || event.shieldAbsorbed
        var out = event.pieceKind == .pawn ? "" : event.pieceKind.fenLetter.uppercased()
        out += origin(move, isPawn: event.pieceKind == .pawn, takes: takes, rivals: rivals)
        out += (takes ? "x" : "") + move.to.name
        // A pawn that bounced off a shield is still a pawn.
        if let promotion = move.promotion, !event.shieldAbsorbed { out += "=" + promotion.fenLetter.uppercased() }
        return out + suffix + (event.shieldAbsorbed ? " blocked" : "")
    }

    /// Where the piece came from, as far as the text needs it.
    private static func origin(_ move: Move, isPawn: Bool, takes: Bool, rivals: [Square]) -> String {
        let from = move.from
        let file = String(from.name.prefix(1)), rank = String(from.name.suffix(1))
        let sharesFile = rivals.contains { $0.file == from.file }
        if isPawn {
            // Straight ahead the square says it all, as in plain chess.
            guard takes || (!rivals.isEmpty && from.file != move.to.file) else { return "" }
            return sharesFile ? from.name : file
        }
        if rivals.isEmpty { return "" }
        if !sharesFile { return file }
        return rivals.contains { $0.rank == from.rank } ? from.name : rank
    }

    private static func speech(_ event: StepEvent, rivals: [Square]) -> String {
        let move = event.move
        if let castling = castling(move) { return castling.isLong ? "Castles queenside" : "Castles kingside" }
        var out = event.pieceKind.spokenName
        if !rivals.isEmpty { out += " on \(move.from.name)" }
        out += (event.captured != nil || event.shieldAbsorbed ? " takes " : " to ") + move.to.name
        if move.flag == .enPassant { out += " en passant" }
        if event.shieldAbsorbed { return out + ", blocked by a shield" }
        if let promotion = move.promotion { out += ", promotes to \(promotion.spokenName)" }
        return out
    }

    private static func castling(_ move: Move) -> (isLong: Bool, Void)? {
        switch move.flag {
        case .castleKingside: (false, ())
        case .castleQueenside: (true, ())
        // `to` is the Rook's square.
        case .quickCastle: (move.to.file < move.from.file, ())
        case .normal, .doublePush, .enPassant: nil
        }
    }

    /// Where other pieces of the same kind stand that could legally have gone to the same square.
    private static func rivals(of event: StepEvent, step: Int, events: [StepEvent], before: MatchState,
                               find: FindRivals) -> [Square] {
        let kind = event.pieceKind
        guard kind != .king else { return [] }
        // As the board stood for this step.
        func kindOn(_ square: Square) -> PieceKind? {
            if step > 0, let earlier = events[..<step].last(where: { $0.landedOn == square }) {
                return earlier.shieldAbsorbed ? earlier.pieceKind : earlier.move.promotion ?? earlier.pieceKind
            }
            return before.position[square].flatMap { $0.color == event.mover ? $0.kind : nil }
        }
        // Judging a move is costly, so only where a rival stands.
        let others = Square.all.filter { $0 != event.move.from && kindOn($0) == kind }
        return others.isEmpty ? [] : find(others, step)
    }

    // MARK: - Drafts and the end

    /// `names`: who picked, indexed like `DraftRecord.picks`. `first` is named first.
    static func draft(_ draft: DraftRecord, names: [String], first: PlayerColor, engine: ChessEngine) -> MoveText {
        let picks = [first, first.opponent].map { color in
            (who: names[color.rawValue],
             card: draft.picks[color.rawValue].map { engine.catalog.definition($0)?.name ?? $0.rawValue })
        }
        return MoveText(text: (["Draft"] + picks.map { "\($0.who): \($0.card ?? "no card")" }).joined(separator: " · "),
                        spoken: (["Draft"] + picks.map { "\($0.who), \($0.card ?? "no card")" }).joined(separator: ". "))
    }

    /// How the game ended, from its record.
    static func end(_ record: MatchRecord) -> MoveText {
        let won: PlayerColor = record.playedWhite == (record.result == .win) ? .white : .black
        let loser = won == .white ? "Black" : "White"
        let text = switch record.endReason {
        case .kingCaptured: "King captured"
        case .sixfoldCheck: "Sixfold Check"
        case .timeout: "Time ran out"
        case .resignation: "\(loser) resigned"
        case .drawAgreed: "Draw agreed"
        case .stalemate: "Stalemate"
        case .moveLimit: "Move limit reached"
        case .checkmate: "Checkmate"
        case .repetition: "Draw by repetition"
        case .fiftyMoves: "Draw by the 50-move rule"
        case .insufficientMaterial: "Draw, not enough pieces"
        case .timeoutDraw: "Time ran out, draw"
        case .abandoned: "\(loser) left the game"
        }
        return MoveText(text: text, spoken: text)
    }
}

extension PieceKind {
    var spokenName: String {
        switch self {
        case .pawn: "Pawn"
        case .knight: "Knight"
        case .bishop: "Bishop"
        case .rook: "Rook"
        case .queen: "Queen"
        case .king: "King"
        }
    }
}
