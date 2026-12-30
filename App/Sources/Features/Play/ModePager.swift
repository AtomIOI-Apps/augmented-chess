import SwiftUI
import AppCore

/// The mode switch and one card per mode. The cards lie side by side; a swipe or the switch turns them,
/// and the switch's capsule moves along with the cards.
struct ModePager<Card: View>: View {
    @Binding var mode: GameMode
    @ViewBuilder let card: (GameMode) -> Card

    @State private var place = Place()
    @State private var scrolled: GameMode?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Changes with every frame of a swipe. Only the switch reads it.
    @MainActor
    @Observable
    final class Place {
        var position: CGFloat?
    }

    private let modes = GameMode.playable

    init(mode: Binding<GameMode>, @ViewBuilder card: @escaping (GameMode) -> Card) {
        _mode = mode
        self.card = card
        _scrolled = State(initialValue: mode.wrappedValue)
    }

    var body: some View {
        VStack(spacing: 11) {
            PillSegmented(options: modes, selection: Binding(get: { mode }, set: { show($0) }),
                          position: { place.position ?? CGFloat(modes.firstIndex(of: mode) ?? 0) }) { $0.hubTitle }
                .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
                .padding(.horizontal, 14)
                .entrance(1)
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(modes, id: \.self) { item in
                        card(item)
                            .padding(.horizontal, 14)
                            .containerRelativeFrame(.horizontal)
                            .accessibilityHidden(item != mode)
                            .id(item)
                    }
                }
                // All cards are as tall as the tallest, so nothing moves up or down on the way.
                .fixedSize(horizontal: false, vertical: true)
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $scrolled, anchor: .center)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.x / max(1, geometry.containerSize.width)
            } action: { _, position in
                place.position = position
            }
            .entrance(2)
        }
        .onChange(of: scrolled) { _, item in
            if let item, item != mode { mode = item }
        }
        .onChange(of: mode) { _, item in
            if item != scrolled { show(item) }
        }
    }

    private func show(_ item: GameMode) {
        withAnimation(reduceMotion ? nil : Motion.settle) { scrolled = item }
    }
}
