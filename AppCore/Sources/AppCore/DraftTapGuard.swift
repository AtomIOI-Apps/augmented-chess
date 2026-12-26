import Foundation

/// Decides whether a tap on a draft card is meant for it. A card takes a tap only when the draft has been
/// on screen for a moment and the player has stopped tapping, so tapping through the "You vs" card or a
/// last move can never pick. Pure timing: every time is in seconds of one running clock.
public struct DraftTapGuard: Equatable, Sendable {
    /// How long the draft must have been on screen.
    public static let visibleFor: TimeInterval = 0.6
    /// How long the screen must have been left alone.
    public static let quietFor: TimeInterval = 0.4
    private static let rounding: TimeInterval = 1e-6

    private var shownAt: TimeInterval?
    private var lastTap: TimeInterval?

    public init() {}

    /// The draft came on screen, or a new player's cards did (Same phone).
    public mutating func show(at now: TimeInterval) { shownAt = now }

    public func isArmed(at now: TimeInterval) -> Bool {
        guard let shownAt, now - shownAt >= Self.visibleFor - Self.rounding else { return false }
        return lastTap.map { now - $0 >= Self.quietFor - Self.rounding } ?? true
    }

    /// Counts a tap anywhere on the draft. True when a card or a Reroll button may act on it.
    @discardableResult
    public mutating func tap(at now: TimeInterval) -> Bool {
        defer { lastTap = now }
        return isArmed(at: now)
    }
}
