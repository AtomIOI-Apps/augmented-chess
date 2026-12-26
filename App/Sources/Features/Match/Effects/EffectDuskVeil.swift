import AppCore
import Observation
import SwiftUI

/// What the match screen has to know of the effects: how dark or warm the garden behind the board
/// is, 0...1, and whether a clip still plays.
@MainActor
@Observable
final class EffectVeilState {
    var dusk: Double = 0
    var warm: Double = 0
    /// The part a card's loop shows now.
    var loopMoment: EffectMoment?
    @ObservationIgnored var isBusy: () -> Bool = { false }
}

/// Lies between the garden and the 3D board. The bars and buttons stay bright.
struct EffectDuskVeil: View {
    let state: EffectVeilState

    var body: some View {
        ZStack {
            EllipticalGradient(colors: [Color(red: 1, green: 0.722, blue: 0.302), Color(red: 0.851, green: 0.541, blue: 0.173)],
                               center: UnitPoint(x: 0.4, y: 0.42), startRadiusFraction: 0, endRadiusFraction: 0.8)
                .blendMode(.multiply)
                .opacity(state.warm * 0.22)
            EllipticalGradient(colors: [Color(red: 0.114, green: 0.094, blue: 0.251).opacity(0.8), Color(red: 0.071, green: 0.051, blue: 0.188)],
                               center: UnitPoint(x: 0.5, y: 0.48), startRadiusFraction: 0, endRadiusFraction: 0.75)
                .opacity(state.dusk * 0.39)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
