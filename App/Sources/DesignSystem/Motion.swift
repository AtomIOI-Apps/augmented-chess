import SwiftUI

/// Phase 7 motion tokens and the shared entrance modifier. Every animation here falls back to a
/// plain crossfade when Reduce Motion is on.
enum Motion {
    /// Snappy overshoot for stamps, badges and button pops.
    static let pop = Animation.spring(response: 0.32, dampingFraction: 0.62)
    /// Larger moves: screen sections, cards, the intro cover.
    static let hero = Animation.spring(response: 0.5, dampingFraction: 0.78)
    /// Quiet settle with almost no overshoot.
    static let settle = Animation.spring(response: 0.42, dampingFraction: 0.86)
    /// Delay between staggered siblings.
    static let stagger: Double = 0.045
    /// Reduce Motion replacement for all of the above.
    static let fade = Animation.easeOut(duration: 0.2)
}

private struct EntranceModifier: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        let moving = !shown && !reduceMotion
        content
            .opacity(shown ? 1 : 0)
            .offset(y: moving ? 18 : 0)
            .scaleEffect(moving ? 0.97 : 1)
            .onAppear {
                guard !shown else { return }
                let animation = reduceMotion ? Motion.fade : Motion.hero.delay(Double(index) * Motion.stagger)
                withAnimation(animation) { shown = true }
            }
    }
}

extension View {
    /// Rises and fades in on first appear, staggered by `index`. Runs once per view lifetime.
    func entrance(_ index: Int = 0) -> some View {
        modifier(EntranceModifier(index: index))
    }

    /// Picks the Reduce Motion fallback for a decorative animation.
    func motion<V: Equatable>(_ animation: Animation, reduceMotion: Bool, value: V) -> some View {
        self.animation(reduceMotion ? Motion.fade : animation, value: value)
    }
}
