import SwiftUI
import AppCore

/// One option of the game as an object to handle: a tap or a flick to the left turns it to the next
/// choice, a flick to the right to the one before.
struct OptionToken<Choice: Hashable, Face: View>: View {
    let id: String
    let name: String
    let choices: [Choice]
    @Binding var pick: Choice
    let title: (Choice) -> String
    @ViewBuilder let face: (Choice) -> Face

    /// Steps the finger has made in the drag that is running.
    @State private var steps = 0
    /// For the tick in the hand, which a change from elsewhere does not give.
    @State private var turns = 0
    @Environment(\.hapticsOn) private var hapticsOn
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.sound) private var sound
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var place: Int { choices.firstIndex(of: pick) ?? 0 }

    var body: some View {
        VStack(spacing: 3) {
            face(pick).frame(height: 48)
            Text(title(pick))
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .contentTransition(.opacity)
            HStack(spacing: 3) {
                ForEach(choices, id: \.self) { choice in
                    Capsule()
                        .fill(choice == pick ? Palette.sage600 : Color(hex: 0xDDD5C2))
                        .frame(width: choice == pick ? 10 : 4, height: 4)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        // A flick that ends on the object is not a tap as well.
        .simultaneousGesture(DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                let now = Int((-value.translation.width / 30).rounded(.towardZero))
                guard now != steps else { return }
                turn(now - steps)
                steps = now
            }
            .onEnded { _ in steps = 0 }
            .exclusively(before: TapGesture().onEnded { turn(1) }))
        .allowsHitTesting(isEnabled)
        .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.75), trigger: turns) { _, _ in hapticsOn }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(title(pick))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { turn(1) }
        .accessibilityAction(named: "Previous") { turn(-1) }
        .accessibilityIdentifier("option-\(id)")
    }

    private func turn(_ by: Int) {
        guard isEnabled, !choices.isEmpty else { return }
        let count = choices.count
        sound?.play(.tap)
        turns += 1
        withAnimation(reduceMotion ? Motion.fade : Motion.settle) {
            pick = choices[((place + by) % count + count) % count]
        }
    }
}

// MARK: - Faces

/// An object with a face for every value. A new value turns it over, as often as the value changes.
struct Flipping<Value: Equatable, Face: View>: View {
    let value: Value
    @ViewBuilder let face: (Value) -> Face

    /// Every face so far; the last one is on top once the object is at rest.
    @State private var faces: [Value]
    @State private var turned: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(value: Value, @ViewBuilder face: @escaping (Value) -> Face) {
        self.value = value
        self.face = face
        _faces = State(initialValue: [value])
    }

    var body: some View {
        FlippingBody(turned: turned, faces: faces, face: face)
            .onChange(of: value) { _, value in
                guard value != faces.last else { return }
                if reduceMotion {
                    faces = [value]
                    turned = 0
                } else {
                    faces.append(value)
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.66)) { turned = Double(faces.count - 1) }
                }
            }
    }
}

private struct FlippingBody<Value, Face: View>: View, Animatable {
    /// Half turns since the object was first seen.
    var turned: Double
    let faces: [Value]
    let face: (Value) -> Face

    var animatableData: Double {
        get { turned }
        set { turned = newValue }
    }

    var body: some View {
        let place: Int = min(faces.count - 1, max(0, Int(turned.rounded())))
        // 0 with a face to the viewer, a half when the object is seen from its edge.
        let part: Double = turned - Double(place)
        let lift: Double = sin(min(1, abs(part)) * Double.pi)
        face(faces[place])
            .rotation3DEffect(.degrees(part * 180), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .scaleEffect(CGFloat(1 + 0.12 * lift))
            .offset(y: CGFloat(-7 * lift))
            .shadow(color: Palette.shadow.opacity(0.28), radius: 3, y: 3)
    }
}

/// A playing card: a gleaming augment, or plain chess.
struct GameKindFace: View {
    let kind: GameKind

    var body: some View {
        Flipping(value: kind) { kind in
            let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
            ZStack {
                if kind == .augmented {
                    shape.fill(Gradients.prismatic)
                    Image("aug-shatteredBoard").resizable().scaledToFit().padding(3)
                } else {
                    shape.fill(Palette.goldTint)
                    Image("icon-knight").renderingMode(.template).resizable().scaledToFit()
                        .foregroundStyle(Palette.sage700)
                        .padding(5)
                }
            }
            .frame(width: 35, height: 46)
            .overlay(shape.strokeBorder(Gradients.goldRim, lineWidth: 1.5))
            .rotationEffect(.degrees(kind == .augmented ? -6 : 5))
        }
    }
}

/// The gems of the three drafts, in their order: the first on top.
struct DraftFace: View {
    let style: DraftStyle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            ForEach(Array(style.tiers.enumerated()), id: \.offset) { i, tier in
                TierGem(tier: tier, size: 25)
                    .id(tier)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.2).combined(with: .opacity))
                    .animation(reduceMotion ? Motion.fade : Motion.pop.delay(Double(i) * 0.07), value: tier)
                    .offset(x: [0, -12.5, 12.5][min(i, 2)], y: [-10, 10.5, 10.5][min(i, 2)])
            }
        }
        .frame(width: 52, height: 48)
        .shadow(color: Palette.shadow.opacity(0.2), radius: 2, y: 2)
    }
}

/// A chess clock. Its hand sweeps to the minutes of each player; without a limit the dial is full.
struct ClockFace: View {
    let time: TimeControl

    private var part: Double { time.minutes.map { min(1, Double($0) / 60) } ?? 1 }

    var body: some View {
        ZStack {
            Circle().fill(Color(hex: 0xFFFDF8))
            // Half as wide as its line, so that it fills the dial from the middle.
            Circle()
                .trim(from: 0, to: part)
                .stroke(Palette.sage400, style: StrokeStyle(lineWidth: 17))
                .frame(width: 17, height: 17)
                .rotationEffect(.degrees(-90))
            ForEach(0..<12, id: \.self) { hour in
                Capsule().fill(Palette.outline)
                    .frame(width: hour % 3 == 0 ? 1.6 : 1, height: hour % 3 == 0 ? 4 : 3)
                    .offset(y: -18.5)
                    .rotationEffect(.degrees(Double(hour) * 30))
            }
            Capsule().fill(Palette.sage900)
                .frame(width: 2.6, height: 16)
                .offset(y: -8)
                .rotationEffect(.degrees(part * 360))
                .opacity(time.minutes == nil ? 0 : 1)
            Circle().fill(Palette.gold).frame(width: 6, height: 6)
                .opacity(time.minutes == nil ? 0 : 1)
            Image(systemName: "infinity")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .opacity(time.minutes == nil ? 1 : 0)
        }
        .frame(width: 46, height: 46)
        .overlay(Circle().strokeBorder(Gradients.goldRim, lineWidth: 2.5))
        .shadow(color: Palette.shadow.opacity(0.28), radius: 3, y: 3)
    }
}

/// A coin with the King the player gets, or half of each.
struct SideFace: View {
    let side: SidePreference

    var body: some View {
        Flipping(value: side) { side in
            HStack(spacing: 0) {
                half(white: side != .black, edge: .leading)
                half(white: side == .white, edge: .trailing)
            }
            .modifier(CoinRim())
        }
    }

    private func half(white: Bool, edge: Alignment) -> some View {
        ZStack {
            white ? Palette.sage500 : Palette.goldTint
            KingFigure(white: white)
                .frame(width: 26, height: 32)
        }
        .frame(width: 46, height: 46)
        .frame(width: 23, height: 46, alignment: edge)
        .clipped()
    }
}

/// A flat King in the colour of a side.
struct KingFigure: View {
    let white: Bool

    var body: some View {
        KingShape()
            .fill(white ? Color(hex: 0xFFFDF5) : Color(hex: 0x3A3833))
            .overlay(KingShape().stroke(white ? Palette.sage900 : Palette.goldRim,
                                        style: StrokeStyle(lineWidth: 1.1, lineJoin: .round)))
            .accessibilityHidden(true)
    }
}

private struct KingShape: Shape {
    func path(in r: CGRect) -> Path {
        // The right half from the top of the cross to the foot, in parts of the frame; the left one mirrors it.
        let half: [(CGFloat, CGFloat)] = [
            (0.05, 0.00), (0.05, 0.07), (0.14, 0.07), (0.14, 0.15), (0.05, 0.15), (0.05, 0.22),
            (0.30, 0.27), (0.22, 0.47), (0.29, 0.47), (0.29, 0.54), (0.17, 0.54),
            (0.24, 0.80), (0.36, 0.86), (0.40, 1.00),
        ]
        func point(_ p: (CGFloat, CGFloat), _ side: CGFloat) -> CGPoint {
            CGPoint(x: r.midX + side * p.0 * r.width, y: r.minY + p.1 * r.height)
        }
        return Path { path in
            path.addLines(half.map { point($0, 1) } + half.reversed().map { point($0, -1) })
            path.closeSubpath()
        }
    }
}

/// Whether the board turns to the player whose move it is.
struct TurnBoardFace: View {
    let turns: Bool

    var body: some View {
        Flipping(value: turns) { turns in
            ZStack {
                Circle().fill(turns ? Palette.sage600 : Palette.goldTint)
                Image(systemName: turns ? "arrow.triangle.2.circlepath" : "lock.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(turns ? Color.white : Palette.goldDeep)
            }
            .modifier(CoinRim())
        }
    }
}

private struct CoinRim: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(width: 46, height: 46)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Gradients.goldRim, lineWidth: 2.5))
    }
}
