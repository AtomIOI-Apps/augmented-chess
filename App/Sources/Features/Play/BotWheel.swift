import SwiftUI
import AppCore

/// The bots as a wheel lying on its side: it follows the finger, stops on a bot, and the phone ticks
/// for every bot that passes the middle. The one in the middle is the opponent.
struct BotWheel: View {
    let bots: [BotProfile]
    @Binding var pick: String

    @State private var scrolled: String?
    @State private var width = UIScreen.main.bounds.width - 28
    /// The wheel has been where it starts. The places it reports before that are not the player's.
    @State private var ready = false
    @State private var resting = true
    @Environment(\.hapticsOn) private var hapticsOn
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private nonisolated static let seat: CGFloat = 61
    private nonisolated static let gap: CGFloat = 5

    init(bots: [BotProfile], pick: Binding<String>) {
        self.bots = bots
        _pick = pick
        _scrolled = State(initialValue: pick.wrappedValue)
    }

    var body: some View {
        ScrollView(.horizontal) {
            row
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        // Room at both ends, so that the first and the last bot reach the middle too.
        .contentMargins(.horizontal, max(0, (width - Self.seat) / 2), for: .scrollContent)
        .scrollPosition(id: $scrolled, anchor: .center)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onScrollPhaseChange { _, phase in
            if phase == .interacting { ready = true }
            resting = phase == .idle
        }
        .onScrollGeometryChange(for: Int.self) { [count = bots.count] geometry in
            Self.place(in: geometry, of: count)
        } action: { _, place in
            passed(place)
        }
        .onChange(of: pick) { _, id in
            // Picked elsewhere, for example by the player's other phone.
            if resting, scrolled != id { scrolled = id }
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.14),
                                     .init(color: .black, location: 0.86), .init(color: .clear, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
        .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.7), trigger: pick) { _, _ in hapticsOn }
    }

    private var row: some View {
        HStack(spacing: Self.gap) {
            ForEach(bots) { bot in
                Button { show(bot) } label: {
                    Avatar(bot: bot, size: Self.seat - 5, ring: 2.5)
                        .contentShape(Circle())
                }
                .buttonStyle(.pressable)
                // Smaller and paler with the distance from the middle, like the numbers of a wheel.
                .visualEffect { [reduceMotion] content, card in
                    let turn: Double = Self.turn(of: card)
                    let scale: Double = reduceMotion ? 0.86 : 1.0 - 0.36 * turn
                    let opacity: Double = 1.0 - 0.45 * turn
                    return content.scaleEffect(CGFloat(scale)).opacity(opacity)
                }
                .id(bot.id)
                .accessibilityLabel("\(bot.name), \(bot.rating)")
                .accessibilityAddTraits(bot.id == pick ? .isSelected : [])
                .accessibilityIdentifier("bot-\(bot.id)")
            }
        }
        // On the bots alone: the empty seats are no places to stop at.
        .scrollTargetLayout()
        .background(alignment: .leading) { emptySeats(1).offset(x: -2 * (Self.seat + Self.gap)) }
        .background(alignment: .trailing) { emptySeats(-1).offset(x: 2 * (Self.seat + Self.gap)) }
        // Room for the shadows.
        .padding(.top, 3)
        .padding(.bottom, 11)
    }

    /// Before the first bot and after the last one, so that the wheel does not look cut in half there.
    /// `side` is 1 on the left, where the seats grow to the right.
    private func emptySeats(_ side: Int) -> some View {
        HStack(spacing: Self.gap) {
            ForEach(side > 0 ? [0.64, 0.82] : [0.82, 0.64], id: \.self) { scale in
                Circle()
                    .strokeBorder(Palette.goldRim.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                    .frame(width: Self.seat, height: Self.seat)
                    .scaleEffect(scale)
                    .opacity(scale)
            }
        }
        .accessibilityHidden(true)
    }

    /// How far a bot has turned away: 0 in the middle of the wheel, 1 at two seats from it.
    private nonisolated static func turn(of card: GeometryProxy) -> Double {
        let wheel: CGFloat = card.bounds(of: .scrollView(axis: .horizontal))?.width ?? 0
        let middle: CGFloat = card.frame(in: .scrollView(axis: .horizontal)).midX
        return Double(min(1, abs(middle - wheel / 2) / (2 * (seat + gap))))
    }

    /// The bot in the middle, counted from the left.
    private nonisolated static func place(in geometry: ScrollGeometry, of count: Int) -> Int {
        let x: CGFloat = geometry.contentOffset.x + geometry.contentInsets.leading
        let place: CGFloat = (x / (seat + gap)).rounded()
        return min(count - 1, max(0, Int(place)))
    }

    private func passed(_ place: Int) {
        guard bots.indices.contains(place) else { return }
        let id = bots[place].id
        guard ready else {
            ready = id == pick
            return
        }
        guard id != pick else { return }
        withAnimation(reduceMotion ? Motion.fade : Motion.pop) { pick = id }
    }

    private func show(_ bot: BotProfile) {
        ready = true
        withAnimation(reduceMotion ? nil : Motion.settle) { scrolled = bot.id }
    }
}
