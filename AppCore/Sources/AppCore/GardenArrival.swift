import Foundation

// How the player gets from the Play tab to the board: when the garden flight starts, is skipped and
// lands, and when the "You vs" card may lift. Pure timing; the app only draws it.

/// How a match opens from the Play tab.
public enum MatchArrival: Equatable, Sendable {
    /// The camera flies through the gate to the chess table, then the card pops in.
    case flight
    /// Reduce Motion: the card fades in over the last garden frame.
    case crossFade
    /// UI tests: the card is up at once and the board loads right away.
    case instant

    /// Automated launches (`-uiTest...`, `-flowTiming`) skip the flight unless `-uiTestFlight` asks for it.
    public static func choose(arguments: [String], reduceMotion: Bool) -> MatchArrival {
        let automated = arguments.contains { $0.hasPrefix("-uiTest") || $0 == "-flowTiming" }
        if automated && !arguments.contains("-uiTestFlight") { return .instant }
        return reduceMotion ? .crossFade : .flight
    }
}

/// One trip from the tap on Play to the card. The Play tab and the match share it, so both draw the
/// same camera at the same moment.
public struct GardenFlightPlan: Equatable, Sendable {
    /// The controls leave the screen in this time.
    public static let controlsExit: TimeInterval = 0.42
    /// The match takes over once the controls are gone.
    public static let coverDelay: TimeInterval = 0.45
    /// Taps this soon belong to the tap on Play itself.
    static let skipGuard: TimeInterval = 0.1

    public let arrival: MatchArrival
    public let tappedAt: Date
    /// When the idle clock (petals) read zero.
    public let idleStart: Date
    public private(set) var skippedAt: Date?

    /// - Parameter idle: what the garden's idle clock reads at the tap, so the petals carry on.
    public init(arrival: MatchArrival, tappedAt: Date, idle: TimeInterval) {
        self.arrival = arrival
        self.tappedAt = tappedAt
        idleStart = tappedAt.addingTimeInterval(-idle)
    }

    /// Zero without a flight.
    public var length: TimeInterval { arrival == .flight ? GardenFlight.duration : 0 }

    /// Start of the drawn camera path; a skip moves it back so the path is over. `nil` without a flight.
    public var flightStart: Date? {
        guard arrival == .flight else { return nil }
        return skippedAt?.addingTimeInterval(-GardenFlight.duration) ?? tappedAt
    }

    public var landsAt: Date { skippedAt ?? tappedAt.addingTimeInterval(length) }

    public func hasLanded(at date: Date) -> Bool { date >= landsAt }

    /// The same trip, landed at `date`. Unchanged right after the tap, or once it has landed.
    public func skipping(at date: Date) -> GardenFlightPlan {
        guard date.timeIntervalSince(tappedAt) > Self.skipGuard, !hasLanded(at: date) else { return self }
        var skipped = self
        skipped.skippedAt = date
        return skipped
    }

    /// Seconds until the match should cover the Play tab.
    public func coverWait(at date: Date) -> TimeInterval {
        guard arrival == .flight, skippedAt == nil else { return 0 }
        return max(0, tappedAt.addingTimeInterval(Self.coverDelay).timeIntervalSince(date))
    }
}

/// When the "You vs" card pops in, lets the board load and lifts. Times count from the landing.
public enum MatchIntroTiming {
    /// Length of the card's entrance after a flight or cross-fade.
    public static let cardEntrance: TimeInterval = 0.32
    /// Building the board blocks the main thread, so it waits until the card stands still.
    public static let boardDelay: TimeInterval = 0.4
    /// How long the card stays up at least.
    public static let readableFloor: TimeInterval = 1.8

    /// The cover fades to the board in this time.
    public static let coverLift: TimeInterval = 0.35

    /// Gives up on the board. After a flight the board starts later, and the garden holds the screen.
    public static func backstop(heldBoard: Bool) -> TimeInterval { heldBoard ? 8 : 2.5 }

    public static func canLift(elapsed: TimeInterval, boardReady: Bool, floor: TimeInterval,
                               heldBoard: Bool) -> Bool {
        (boardReady && elapsed >= floor) || elapsed >= backstop(heldBoard: heldBoard)
    }
}
