import Foundation

/// Which card of a draft is in the middle. The cards stand in a row and are swiped; only the button
/// under them picks, and only a card that has come to rest.
public struct DraftPages: Equatable, Sendable {
    /// The slots of the offers, from left to right.
    public let slots: [Int]
    /// The card that last came to rest in the middle.
    public private(set) var current: Int?
    public private(set) var isMoving = false

    /// Starts at `first`, or at the first card.
    public init(slots: [Int], first: Int? = nil) {
        self.slots = slots
        current = first.flatMap { slots.contains($0) ? $0 : nil } ?? slots.first
    }

    /// The row began to slide.
    public mutating func move() { isMoving = true }

    /// The row came to rest. A slot that is not offered changes nothing.
    public mutating func settled(on slot: Int?) {
        isMoving = false
        show(slot: slot)
    }

    /// A dot or a neighbour was tapped.
    public mutating func show(slot: Int?) {
        if let slot, slots.contains(slot) { current = slot }
    }

    /// The card a tap on "Choose" or "Reroll" is for. The tap counts for the guard either way.
    public func pickable(at now: TimeInterval, guard taps: inout DraftTapGuard) -> Int? {
        let meant = taps.tap(at: now)
        return meant && !isMoving ? current : nil
    }
}
