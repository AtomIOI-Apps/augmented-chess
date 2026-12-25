import Observation
import SwiftUI

/// `-fxReport`: what the effects of the 3D board do, as text for UI tests. Nil in every other launch.
@MainActor
@Observable
final class EffectReport {
    static let shared = ProcessInfo.processInfo.arguments.contains("-fxReport") ? EffectReport() : nil

    /// "board=1 starts=1 looks=own.flankGuard clips= played=own.flankGuard:pick@0.80":
    /// each clip that is over with the seconds it was on the board.
    private(set) var text = "board=0"
    @ObservationIgnored private var board = 0
    @ObservationIgnored private var starts = 0
    @ObservationIgnored private var looks: [String] = []
    @ObservationIgnored private var clips: [String] = []
    @ObservationIgnored private var since: [String: Date] = [:]
    @ObservationIgnored private var played: [String] = []

    /// A new 3D board: its effects have yet to start.
    func boardBuilt() {
        board += 1
        starts = 0
        (looks, clips, since, played) = ([], [], [:], [])
        write()
    }

    func effectsStarted() {
        starts += 1
        write()
    }

    func drew(looks: [String], clips: [String]) {
        guard looks != self.looks || clips != self.clips else { return }
        for clip in clips where since[clip] == nil { since[clip] = .now }
        for (clip, start) in since where !clips.contains(clip) {
            played.append(clip + String(format: "@%.2f", Date.now.timeIntervalSince(start)))
            since[clip] = nil
        }
        (self.looks, self.clips) = (looks, clips)
        write()
    }

    private func write() {
        // The board also draws while SwiftUI updates its view.
        Task {
            let now = "board=\(board) starts=\(starts) looks=\(looks.joined(separator: ",")) "
                + "clips=\(clips.joined(separator: ",")) played=\(played.joined(separator: ","))"
            if text != now { text = now }
        }
    }
}

struct EffectReportProbe: View {
    let report: EffectReport

    var body: some View {
        Text(verbatim: "·")
            .font(.system(size: 1))
            .opacity(0.01)
            .accessibilityLabel(Text(verbatim: report.text))
            .accessibilityIdentifier("effectReport")
    }
}
