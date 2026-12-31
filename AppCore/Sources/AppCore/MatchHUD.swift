// Where the parts of the match screen stand and what its top bar and menu say. The views only draw it.

import ChessCore
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The places of the match screen's parts, in points from the top left corner of the whole screen.
public struct MatchLayout: Equatable, Sendable {
    public static let toastMaxWidth: Double = 300
    /// Between two of the player's cards.
    public static let cardGap: Double = 6

    /// The whole screen.
    public let size: CGSize
    /// Both players, their clocks and the turn.
    public let bar: CGRect
    /// The path of the match. On a tall phone right under the bar; a short one has room only beside the
    /// menu button, where it makes way for the actions.
    public let path: CGRect
    /// The other player's cards; nil on a short phone, where they stand beside what that player has taken.
    public let foeCards: CGRect?
    /// Under each player in the bar, what that player has taken.
    public let topCaptures: CGRect
    public let bottomCaptures: CGRect
    /// The round button that opens the match menu.
    public let menuButton: CGRect
    /// The row beside the menu button for actions; higher ones grow upwards from its bottom edge.
    public let actions: CGRect
    /// The player's own cards, between the board and the actions.
    public let cards: CGRect
    /// The round button that brings the 3D camera back to the seat: over the cards' right end, or on a short phone, where
    /// the board reaches down to the cards, under the middle of the bar.
    public let homeButton: CGRect
    /// The flat board. The 3D board fills the screen and stands around the same middle.
    public let flatBoard: CGRect
    /// Lower edge of the online banner.
    public let bannerBottom: Double
    /// Lower edge of the toast.
    public let toastBottom: Double

    public init(size: CGSize, safeTop: Double, safeBottom: Double) {
        self.size = size
        let width = Double(size.width), height = Double(size.height)
        let button = 56.0
        let bottom = height - max(14, safeBottom - 8)
        bar = CGRect(x: 10, y: max(safeTop, 24), width: max(0, width - 20), height: 54)
        menuButton = CGRect(x: width - 16 - button, y: bottom - button, width: button, height: button)
        actions = CGRect(x: 12, y: bottom - button, width: max(0, width - 12 - 84), height: button)
        let side = max(0, width - 24)
        let middle = GardenSeat.Framing.match.boardCentre(size: size) * height
        flatBoard = CGRect(x: 12, y: middle - side / 2, width: side, height: side)
        let isTall = middle - side / 2 - Double(bar.maxY) >= 110
        let cardRow = 26.0, gap = 3.0
        // The other player's Sixfold flower needs 48 above the board.
        let pathRow = isTall ? min(48, middle - side / 2 - Double(bar.maxY) - 2 * gap - cardRow - 48) : 42
        // The middle stays free: on a short phone the other player's Sixfold flower stands there.
        let chip = max(0, (Double(bar.width) - 64) / 2)
        let firstRow = Double(bar.maxY) + (isTall ? gap : 4)
        path = isTall ? CGRect(x: Double(bar.minX), y: firstRow, width: Double(bar.width), height: pathRow)
            : CGRect(x: 12, y: bottom - button + (button - pathRow) / 2, width: max(0, width - 12 - 84), height: pathRow)
        foeCards = isTall ? CGRect(x: Double(bar.minX), y: firstRow + pathRow + gap, width: Double(bar.width), height: cardRow) : nil
        let chipTop = isTall ? firstRow + pathRow + cardRow + 2 * gap : firstRow
        topCaptures = CGRect(x: Double(bar.minX), y: chipTop, width: chip, height: 24)
        bottomCaptures = CGRect(x: Double(bar.maxX) - chip, y: chipTop, width: chip, height: 24)
        let cardsTop = bottom - button - 10 - 84
        cards = CGRect(x: 12, y: cardsTop, width: side, height: 84)
        // Over the cards where a notice has room there, else on them for the short time it is up.
        let overCards = cardsTop - 6, boardEnd = middle + side / 2
        let home = 46.0
        homeButton = cardsTop - 8 - home > boardEnd
            ? CGRect(x: width - 16 - home, y: cardsTop - 8 - home, width: home, height: home)
            : CGRect(x: (width - home) / 2, y: Double(bar.maxY) + 4, width: home, height: home)
        bannerBottom = overCards - 60 > boardEnd ? overCards : bottom - button - 6
        toastBottom = overCards - 34 > boardEnd ? overCards : bottom - button - 18
    }
}

extension MatchLayout {
    /// How far everything under the other player's cards moves up in a match without cards.
    public var foeCardsRow: Double { foeCards.map { Double(topCaptures.minY) - Double($0.minY) } ?? 0 }

    /// The place of one card in the row of `count`, which share its width.
    public func card(_ index: Int, of count: Int) -> CGRect {
        let count = max(1, count), index = min(max(0, index), count - 1)
        let width = (Double(cards.width) - Self.cardGap * Double(count - 1)) / Double(count)
        return CGRect(x: Double(cards.minX) + Double(index) * (width + Self.cardGap), y: Double(cards.minY),
                      width: width, height: Double(cards.height))
    }
}

extension MatchLayout {
    /// Middle of the word over a King in check, clear of the bar and the screen's edges.
    public func checkLabel(over king: Square, viewer: PlayerColor, flat: Bool, look: BoardLook = .rest) -> CGPoint {
        let flipped = viewer == .black
        var x: Double, y: Double
        if flat {
            let side = (Double(flatBoard.width) - 14) / 8
            let column = flipped ? 7 - king.file : king.file, row = flipped ? king.rank : 7 - king.rank
            x = Double(flatBoard.minX) + 7 + (Double(column) + 0.5) * side
            y = Double(flatBoard.minY) + 7 + Double(row) * side - 18
        } else {
            let at = GardenSeat.squareCentre(file: king.file, rank: king.rank, flipped: flipped)
            let head = GardenSeat.screenPoint(boardX: at.x, boardZ: at.z, height: 0.2, size: size, look: look) ?? (0.5, 0.3)
            x = head.x * Double(size.width)
            y = head.y * Double(size.height) - 48
        }
        let edge = 76.0
        x = min(max(x, edge), max(edge, Double(size.width) - edge))
        y = max(y, Double(bar.maxY) + 24)
        return CGPoint(x: x, y: y)
    }
}

extension MatchLayout {
    /// The row of cards would lie on the number of the player's own Sixfold flower (iPhone SE).
    /// The flower stays away there and the card alone counts.
    public var hidesOwnFlower: Bool {
        let number = Double(SixfoldEffects.middle) + 0.035
        guard let at = GardenSeat.screenPoint(boardX: 0, boardZ: number, size: size) else { return false }
        return at.y * Double(size.height) > Double(cards.minY)
    }

    /// The player's cards lie on the pieces that player has taken (iPhone SE); the counter names them there.
    public var coversFrontRow: Bool {
        guard let at = GardenSeat.screenPoint(boardX: 0, boardZ: CapturedRow.distance, size: size) else { return false }
        return at.y * Double(size.height) > Double(cards.minY) - 8
    }

    /// The Sixfold flower beside the flat board, or nil where it would be too small to read.
    public func flatFlower(own: Bool) -> CGRect? {
        let square = (Double(flatBoard.width) - 14) / 8
        let room = own ? Double(cards.minY) - Double(flatBoard.maxY)
            : Double(flatBoard.minY) - Double((foeCards ?? bar).maxY)
        // Between the counters of the taken pieces, which leave 64 free.
        let radius = min(0.933 * square, (room - 8) / 2, own || foeCards == nil ? .infinity : 30)
        guard radius >= 20 else { return nil }
        let y = own ? Double(flatBoard.maxY) + 4 + radius : Double(flatBoard.minY) - 4 - radius
        return CGRect(x: Double(flatBoard.midX) - radius, y: y - radius, width: 2 * radius, height: 2 * radius)
    }
}

/// The two lines in the middle of the top bar.
public struct TurnStatus: Equatable, Sendable {
    /// Who is to move, as the person with the phone sees it.
    public enum Mover: Equatable, Sendable {
        case you
        case other(String)
        /// Both play on this phone, so both go by name.
        case samePhone(String, PlayerColor)
    }

    /// Longer names do not fit the middle of the bar.
    static let longestName = 10

    public let line1: String
    public let line2: String
    /// Line 1 in full, for VoiceOver.
    public let spoken: String
    /// Your own turn: line 1 is green.
    public let isYourTurn: Bool
    /// The two lines say one thing, how long the friend has to come back.
    public let isFriendAway: Bool

    /// The first state that applies wins.
    public static func of(turn: Int, mover: Mover, finished: Bool = false, offline: Bool = false,
                          friendAway: Bool = false, secondsLeft: Int? = nil, sending: Bool = false,
                          drafting: Bool = false) -> TurnStatus {
        let number = "Turn \(turn)"
        func status(_ line: String, spoken: String? = nil, yours: Bool = false) -> TurnStatus {
            TurnStatus(line1: line, line2: number, spoken: spoken ?? line, isYourTurn: yours, isFriendAway: false)
        }
        if finished { return status("Game over") }
        if offline { return status("Offline", spoken: "Offline. Reconnecting") }
        if friendAway {
            let line = "Reconnecting…", left = secondsLeft.map(OnlineMatchCopy.countdown)
            return TurnStatus(line1: line, line2: left ?? number, spoken: [line, left].compactMap { $0 }.joined(separator: " "),
                              isYourTurn: false, isFriendAway: true)
        }
        if sending { return status("Sending…", spoken: "Sending your move") }
        if drafting { return status("Draft") }
        switch mover {
        case .you:
            return status("Your turn", yours: true)
        case .other(let name):
            return status(name.count > longestName ? "Their turn" : "\(name)'s turn", spoken: "\(name)'s turn")
        case .samePhone(let name, let color):
            let side = color == .white ? "White" : "Black"
            return status("\(name.count > longestName ? side : name)'s turn", spoken: "\(name)'s turn, \(side)")
        }
    }

    /// Line 2 in full.
    public static func turnLabel(_ turn: Int, nextDraft: Int?) -> String {
        ["Turn \(turn)", nextDraft.map { "Next Draft: Turn \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }
}

/// How a player's card is doing, in a word or two.
public enum AugmentStatus {
    /// A card that works by itself, with nothing to count.
    public static let active = "Active"

    public static func text(_ id: AugmentID, counter: String?, progress: HUDProgress?, usable: Bool) -> String {
        if id == SixfoldCheck.id, let progress {
            return "\(progress.value) of \(progress.goal) checks"
        }
        if let counter { return counter }
        return usable ? "Ready" : active
    }
}

/// One line of a player's cards in the match menu.
public enum AugmentRow: Hashable, Sendable {
    /// `stage` counts from 0 and gives the row its name in the UI tests.
    case card(stage: Int, pill: AugmentPill, status: String)
    case nextDraft(stage: Int, turn: Int)
    /// No cards and nothing to come.
    case empty
}

extension MatchController {
    /// The cards of `color`. The next draft is for both, so only one player's list says it.
    public func augmentRows(for color: PlayerColor, showsNextDraft: Bool) -> [AugmentRow] {
        let usable = Set(hud(for: color).abilities.map(\.source))
        var rows: [AugmentRow] = [], hasNext = false
        for (stage, slot) in augmentSlots(for: color).enumerated() {
            switch slot {
            case .owned(let pill):
                let status = AugmentStatus.text(pill.id, counter: pill.counterText, progress: pill.progress,
                                                usable: usable.contains(pill.id))
                rows.append(.card(stage: stage, pill: pill, status: status))
            case .upcoming(_, let turn, _) where showsNextDraft && !hasNext:
                hasNext = true
                rows.append(.nextDraft(stage: stage, turn: turn))
            case .upcoming, .skipped:
                break
            }
        }
        return rows.isEmpty ? [.empty] : rows
    }

    public func ownedAugments(of color: PlayerColor) -> Int {
        augmentSlots(for: color).filter { if case .owned = $0 { true } else { false } }.count
    }

    /// Who is to move, for `TurnStatus`.
    public var statusMover: TurnStatus.Mover {
        let mover = projection.sideToMove
        if isPassAndPlay { return .samePhone(playerName(for: mover), mover) }
        return mover == setup.humanColor ? .you : .other(playerName(for: mover))
    }
}
