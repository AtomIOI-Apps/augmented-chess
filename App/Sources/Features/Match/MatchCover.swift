import SwiftUI
import AppCore

/// A match about to open from the Play tab, and how the player gets there.
struct MatchEntry: Identifiable {
    let setup: MatchSetup
    var flight: GardenFlightPlan
    /// The match goes on from here, without flight and "You vs" card.
    var saved: SavedMatch? = nil
    /// The hub is on the screen: the match fades in over it.
    var fadesIn = false

    var id: UUID { setup.id }
}

/// The match as a full-screen cover without the system's slide: the hub shows through until the match
/// has drawn its first frame, and again while the match fades out.
struct MatchCover: View {
    let entry: MatchEntry
    /// The match has taken the screen; the hub's garden can stop.
    let onCovered: () -> Void
    /// The match starts to fade: the hub should be back at rest underneath.
    let onLeaving: () -> Void
    /// The match is gone; dismiss the cover.
    let onLeft: () -> Void

    private static let fadeOut: TimeInterval = 0.3

    @State private var opacity: Double
    @State private var leaving = false

    init(entry: MatchEntry, onCovered: @escaping () -> Void, onLeaving: @escaping () -> Void,
         onLeft: @escaping () -> Void) {
        self.entry = entry
        self.onCovered = onCovered
        self.onLeaving = onLeaving
        self.onLeft = onLeft
        _opacity = State(initialValue: entry.fadesIn || entry.flight.arrival == .crossFade ? 0 : 1)
    }

    var body: some View {
        MatchView(setup: entry.setup, flight: entry.flight, saved: entry.saved, onExit: { leave() })
            .opacity(opacity)
            .allowsHitTesting(!leaving)
            .onAppear {
                onCovered()
                guard opacity < 1, !leaving else { return }
                withAnimation(.easeOut(duration: MatchIntroTiming.cardEntrance)) { opacity = 1 }
            }
            .presentationBackground(.clear)
    }

    private func leave() {
        guard !leaving else { return }
        leaving = true
        onLeaving()
        withAnimation(.easeOut(duration: Self.fadeOut)) { opacity = 0 }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.fadeOut + 0.02))
            onLeft()
        }
    }
}
