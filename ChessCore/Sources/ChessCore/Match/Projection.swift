// UI-facing read model. Hides hidden information (opponent's draft offers and pending pick).

public struct PieceBadge: Hashable, Sendable, Codable {
    public var pieceID: PieceID
    public var source: AugmentID
    public var icon: String
    public var text: String?
    public init(pieceID: PieceID, source: AugmentID, icon: String, text: String? = nil) {
        self.pieceID = pieceID
        self.source = source
        self.icon = icon
        self.text = text
    }
}

public enum SquareOverlay: Hashable, Sendable, Codable {
    case lastMoveFrom
    case lastMoveTo
    case shieldBlocked
    /// A King standing here can be captured by the opponent right now (ruling 10 warning).
    case kingCapturable
    /// The square falls away soon (Shattered Board warning).
    case cracking
    case tile(TileKind, expiresAtTurn: Int?)
}

public struct SquareView: Hashable, Sendable, Codable {
    public var square: Square
    public var piece: Piece?
    public var tile: TileState
    public var status: PieceStatus?
    public var badges: [PieceBadge]
    public var overlays: [SquareOverlay]
}

public struct MoveHint: Hashable, Sendable, Codable {
    public var action: Action
    public var to: Square
    /// Classic dot vs augment-tinted dot.
    public var origin: MoveOrigin
    public var isCapture: Bool
    public var capturesKing: Bool
    public var promotion: PieceKind?

    public init(
        action: Action, to: Square, origin: MoveOrigin, isCapture: Bool, capturesKing: Bool, promotion: PieceKind? = nil
    ) {
        self.action = action
        self.to = to
        self.origin = origin
        self.isCapture = isCapture
        self.capturesKing = capturesKing
        self.promotion = promotion
    }
}

/// A card's counter as numbers, e.g. 3 of 6 checks.
public struct HUDProgress: Hashable, Sendable, Codable {
    public var value: Int
    public var goal: Int
    public init(value: Int, goal: Int) {
        self.value = value
        self.goal = goal
    }
}

public struct AugmentPill: Hashable, Sendable, Codable {
    public var id: AugmentID
    public var name: String
    public var tier: AugmentTier
    public var summary: String
    public var counterText: String?
    public var progress: HUDProgress?
    public var cooldown: Int
    public var usesRemaining: Int?
}

public struct PlayerHUD: Hashable, Sendable, Codable {
    public var color: PlayerColor
    public var clockMs: Int?
    public var clockRunning: Bool
    public var pills: [AugmentPill]
    public var bonusRerolls: Int
    public var captured: [PieceKind]
    public var kingCapturable: Bool
    public var abilities: [AbilityActivation]
}

public struct DraftOfferView: Hashable, Sendable, Codable {
    public var slot: Int
    public var definition: AugmentDefinition
    public var canReroll: Bool
}

public struct DraftView: Hashable, Sendable, Codable {
    public var stage: Int
    public var tier: AugmentTier
    public var offers: [DraftOfferView]
    public var locked: Bool
    public var myPick: AugmentID?
    public var opponentLocked: Bool
    public var timeRemainingMs: Int
}

/// A King in check and the squares of the pieces that give it.
public struct CheckView: Hashable, Sendable, Codable {
    public var king: Square
    public var color: PlayerColor
    /// Sorted; can be empty where a card gives check from no square.
    public var attackers: [Square]
    public init(king: Square, color: PlayerColor, attackers: [Square]) {
        (self.king, self.color, self.attackers) = (king, color, attackers)
    }
}

public struct MatchProjection: Hashable, Sendable, Codable {
    public var viewer: PlayerColor
    public var phase: MatchPhaseKind
    public var outcome: MatchOutcome?
    public var sideToMove: PlayerColor
    public var squares: [SquareView]
    public var players: [PlayerHUD]
    public var draft: DraftView?
    public var kingCaptureBlocked: Bool
    public var fullTurnsCompleted: Int
    /// `MatchState.lastEffects`; the same for both viewers.
    public var effects: [GameEffect]
    /// One for every King in check.
    public var checks: [CheckView] = []
}

public enum MatchPhaseKind: String, Hashable, Sendable, Codable {
    case draft, play, over
}

extension ChessEngine {
    public func projection(_ s: MatchState, viewer: PlayerColor) -> MatchProjection {
        var badgesByPiece: [PieceID: [PieceBadge]] = [:]
        for c in PlayerColor.allCases {
            for owned in s[player: c].augments {
                for b in catalog.behavior(owned.id)?.pieceBadges(owner: c, state: s) ?? [] {
                    badgesByPiece[b.pieceID, default: []].append(b)
                }
            }
        }
        var kingDanger: [Bool] = [false, false]
        for c in PlayerColor.allCases where s.position.kingSquare(of: c) != nil {
            kingDanger[c.rawValue] = isInCheck(s, c)
        }
        var cracked: Set<Square> = []
        for c in PlayerColor.allCases {
            for owned in s[player: c].augments {
                cracked.formUnion(catalog.behavior(owned.id)?.crackedSquares(owner: c, state: s) ?? [])
            }
        }
        var squares: [SquareView] = []
        for sq in Square.all {
            let piece = s.position[sq]
            var overlays: [SquareOverlay] = []
            for ev in s.lastEvents {
                if ev.move.from == sq { overlays.append(.lastMoveFrom) }
                if ev.landedOn == sq { overlays.append(ev.shieldAbsorbed ? .shieldBlocked : .lastMoveTo) }
            }
            if let p = piece, p.kind == .king, kingDanger[p.color.rawValue] { overlays.append(.kingCapturable) }
            if cracked.contains(sq) { overlays.append(.cracking) }
            let t = s.tiles[sq.index]
            if t.kind != .normal { overlays.append(.tile(t.kind, expiresAtTurn: t.expiresAtTurn)) }
            squares.append(
                SquareView(
                    square: sq, piece: piece, tile: t, status: piece.flatMap { s.statuses[$0.id] },
                    badges: piece.map { badgesByPiece[$0.id] ?? [] } ?? [], overlays: overlays))
        }
        let players = PlayerColor.allCases.map { c in
            PlayerHUD(
                color: c, clockMs: s[player: c].clockMs,
                clockRunning: s.phase == .play && s.sideToMove == c && s[player: c].clockMs != nil,
                pills: s[player: c].augments.compactMap { owned in
                    guard let b = catalog.behavior(owned.id) else { return nil }
                    return AugmentPill(
                        id: owned.id, name: b.definition.name, tier: b.definition.tier, summary: b.definition.summary,
                        counterText: b.hudCounter(owner: c, state: s),
                        progress: b.hudProgress(owner: c, state: s), cooldown: owned.cooldown,
                        usesRemaining: owned.usesRemaining)
                },
                bonusRerolls: s[player: c].bonusRerolls, captured: s[player: c].captured.map(\.kind),
                kingCapturable: kingDanger[c.rawValue],
                abilities: (s.phase == .play && s.sideToMove == c) ? abilityActions(s, c) : [])
        }
        var draftView: DraftView? = nil
        if let d = s.draft {
            let pd = d[viewer]
            let rerollable = Set(draftActions(d, for: viewer, state: s).compactMap { a -> Int? in
                if case .draftReroll(let i) = a { return i }
                return nil
            })
            draftView = DraftView(
                stage: d.stage, tier: d.tier,
                offers: pd.offers.enumerated().compactMap { i, slot in
                    catalog.definition(slot.current).map { DraftOfferView(slot: i, definition: $0, canReroll: rerollable.contains(i)) }
                },
                locked: pd.locked, myPick: pd.pick, opponentLocked: d[viewer.opponent].locked,
                timeRemainingMs: max(0, s.rules.draftTimeLimitMs - pd.elapsedMs))
        }
        let kind: MatchPhaseKind =
            switch s.phase {
            case .draft: .draft
            case .play: .play
            case .over: .over
            }
        let checks = PlayerColor.allCases.compactMap { c -> CheckView? in
            guard kingDanger[c.rawValue], let king = s.position.kingSquare(of: c) else { return nil }
            return CheckView(king: king, color: c, attackers: attackers(of: king, by: c.opponent, in: s))
        }
        return MatchProjection(
            viewer: viewer, phase: kind, outcome: s.outcome, sideToMove: s.sideToMove, squares: squares,
            players: players, draft: draftView, kingCaptureBlocked: s.kingCaptureBanTurns > 0,
            fullTurnsCompleted: s.fullTurnsCompleted, effects: s.lastEffects, checks: checks)
    }

    /// Legal single-step destinations for the piece on `from` (tap-to-select), classified
    /// classic vs augment-enabled. Multi-step turns and abilities come from `legalActions`.
    public func moveHints(_ s: MatchState, from: Square) -> [MoveHint] {
        legalActions(s, for: s.sideToMove, includingOptionalMultiMoves: false).compactMap { a in
            guard case .move(let m) = a, m.from == from else { return nil }
            // A quick castle targets its own Rook: occupied, but not a capture.
            let isCapture = m.flag == .enPassant || (m.flag != .quickCastle && s.position[m.to] != nil)
            return MoveHint(
                action: a, to: m.to, origin: m.origin, isCapture: isCapture,
                capturesKing: capturesKing(m, in: s), promotion: m.promotion)
        }
    }
}
