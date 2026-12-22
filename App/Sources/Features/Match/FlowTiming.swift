import Foundation

/// Measures tap → playable (intro cover lifted) inside the app, so UI tests can check the
/// Phase 6 budget without XCUITest polling overhead. Only surfaced with `-flowTiming`.
@MainActor
enum FlowTiming {
    static let enabled = ProcessInfo.processInfo.arguments.contains("-flowTiming")
    private static var tappedAt: ContinuousClock.Instant?
    private(set) static var lastMs: Int?

    static func markTap() { tappedAt = .now }

    static func markPlayable() {
        guard let start = tappedAt else { return }
        let d = start.duration(to: .now)
        lastMs = Int(d.components.seconds) * 1000 + Int(d.components.attoseconds / 1_000_000_000_000_000)
        tappedAt = nil
    }
}
