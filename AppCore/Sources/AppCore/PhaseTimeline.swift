/// Named phases and main-actor stalls on one clock, reported relative to a "tap" instant.
/// Pure bookkeeping behind the app's `-flowTiming` launch argument.
public struct PhaseTimeline: Sendable {
    public typealias Instant = ContinuousClock.Instant

    /// Identifies a phase that was opened with `begin` and still has to be closed.
    public struct Token: Equatable, Sendable {
        fileprivate let id: Int
    }

    private struct Span: Sendable {
        let id: Int
        let name: String
        let start: Instant
        /// nil while the phase is still running.
        var end: Instant?
        /// Sum of the measured calls (differs from end - start once calls are merged).
        var busy: Duration
        var count = 1
        /// Suspends or runs off the main actor, so the report adds how long the main actor was blocked meanwhile.
        let isAsync: Bool
    }

    private struct Stall: Sendable {
        let start: Instant
        let end: Instant
    }

    private var spans: [Span] = []
    private var stalls: [Stall] = []
    private var nextID = 0

    public init() {}

    /// Opens an async or off-main phase.
    public mutating func begin(_ name: String, at start: Instant) -> Token {
        nextID += 1
        spans.append(Span(id: nextID, name: name, start: start, end: nil, busy: .zero, isAsync: true))
        return Token(id: nextID)
    }

    public mutating func end(_ token: Token, at end: Instant) {
        guard let i = spans.firstIndex(where: { $0.id == token.id }), spans[i].end == nil else { return }
        spans[i].end = end
        spans[i].busy = spans[i].start.duration(to: end)
    }

    /// Adds one synchronous call. Calls with the same name merge into a sum and a count.
    public mutating func add(_ name: String, from start: Instant, to end: Instant) {
        let busy = start.duration(to: end)
        if let i = spans.firstIndex(where: { !$0.isAsync && $0.name == name }) {
            spans[i].busy += busy
            spans[i].count += 1
            spans[i].end = end
            return
        }
        nextID += 1
        spans.append(Span(id: nextID, name: name, start: start, end: end, busy: busy, isAsync: false))
    }

    /// The main actor could not run between these instants.
    public mutating func addStall(from start: Instant, to end: Instant) {
        guard start < end else { return }
        stalls.append(Stall(start: start, end: end))
    }

    /// Drops finished phases and all stalls, so the next tap doesn't repeat the previous report.
    public mutating func removeFinished() {
        spans.removeAll { $0.end != nil }
        stalls.removeAll()
    }

    /// Space-separated entries, all in ms, positions relative to `tap` (negative = before it):
    /// - `blocked=<ms>` main actor blocked between tap and now, `preblocked=<ms>` before the tap
    /// - `<phase>=<ms>@<start>` in start order, `x<n>` when n calls were merged, `open` while running,
    ///   `,main<ms>` on async phases: how long the main actor was blocked during the phase (by anything)
    /// - `stall=<ms>@<start>` the longest stalls, in time order
    public func report(tap: Instant, now: Instant, maxStalls: Int = 6) -> String {
        var parts = ["blocked=\(Self.ms(blocked(from: tap, to: now)))"]
        let before = stalls.filter { $0.start < tap }
            .reduce(Duration.zero) { $0 + $1.start.duration(to: min($1.end, tap)) }
        parts.append("preblocked=\(Self.ms(before))")

        for span in spans.sorted(by: { ($0.start, $0.id) < ($1.start, $1.id) }) {
            var part = "\(span.name)=\(span.end == nil ? "open" : String(Self.ms(span.busy)))"
            part += "@\(Self.ms(tap.duration(to: span.start)))"
            if span.count > 1 { part += "x\(span.count)" }
            if span.isAsync { part += ",main\(Self.ms(blocked(from: span.start, to: span.end ?? now)))" }
            parts.append(part)
        }

        let longest = stalls
            .sorted { $0.start.duration(to: $0.end) > $1.start.duration(to: $1.end) }
            .prefix(maxStalls)
            .sorted { $0.start < $1.start }
        parts += longest.map {
            "stall=\(Self.ms($0.start.duration(to: $0.end)))@\(Self.ms(tap.duration(to: $0.start)))"
        }
        return parts.joined(separator: " ")
    }

    private func blocked(from start: Instant, to end: Instant) -> Duration {
        stalls.reduce(.zero) { sum, stall in
            let from = max(stall.start, start), to = min(stall.end, end)
            return from < to ? sum + from.duration(to: to) : sum
        }
    }

    public static func ms(_ duration: Duration) -> Int {
        let c = duration.components
        return Int(c.seconds) * 1000 + Int(c.attoseconds / 1_000_000_000_000_000)
    }
}
