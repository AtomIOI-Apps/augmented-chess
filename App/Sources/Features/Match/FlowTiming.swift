import Foundation

/// Measures tap → playable (intro cover lifted) inside the app, so UI tests can check the
/// Phase 6 budget without XCUITest polling overhead. Only surfaced with `-flowTiming`.
/// The report is "<total> appear=<ms> ready=<ms>": cover on screen, board ready, total = cover lifted.
@MainActor
enum FlowTiming {
    static let enabled = ProcessInfo.processInfo.arguments.contains("-flowTiming")
    private static var tappedAt: ContinuousClock.Instant?
    private static var appearMs: Int?
    private static var readyMs: Int?
    private(set) static var lastReport: String?

    static func markTap() { tappedAt = .now; appearMs = nil; readyMs = nil }
    static func markAppear() { if appearMs == nil { appearMs = sinceTap() } }
    static func markBoardReady() { if readyMs == nil { readyMs = sinceTap() } }

    static func markPlayable() {
        guard let total = sinceTap() else { return }
        lastReport = "\(total) appear=\(appearMs ?? -1) ready=\(readyMs ?? -1)"
        tappedAt = nil
    }

    private static func sinceTap() -> Int? {
        guard let start = tappedAt else { return nil }
        let d = start.duration(to: .now)
        return Int(d.components.seconds) * 1000 + Int(d.components.attoseconds / 1_000_000_000_000_000)
    }
}
