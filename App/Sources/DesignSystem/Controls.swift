import SwiftUI

/// Recessed parchment track with a sage capsule that springs to the selected option.
struct PillSegmented<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    var compact = false
    /// Place of the capsule in options from the left, for a switch whose pages follow the finger.
    var position: (() -> CGFloat)? = nil
    let title: (Option) -> String

    @Namespace private var ns
    @Environment(\.hapticsOn) private var hapticsOn

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let on = option == selection
                Button {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) { selection = option }
                } label: {
                    label(option)
                        .foregroundStyle(on && position == nil ? Color.white : Palette.ink2)
                        .background {
                            if on, position == nil {
                                SegmentCapsule().matchedGeometryEffect(id: "selection", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressableStyle(scale: 0.96))
                .accessibilityIdentifier("seg-\(title(option))")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .background {
            if let position { SlidingCapsule(position: position(), count: options.count) }
        }
        .overlay {
            if let position {
                HStack(spacing: 0) { ForEach(options, id: \.self) { label($0) } }
                    .litUnderCapsule(position: position(), count: options.count)
            }
        }
        .padding(4)
        .background { SegmentTrack() }
        .sensoryFeedback(.selection, trigger: selection) { _, _ in hapticsOn }
    }

    private func label(_ option: Option) -> some View {
        Text(title(option))
            .font(.system(size: compact ? 14 : 16, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: compact ? 32 : 40)
    }
}

extension View {
    /// White copies of a switch's labels, seen only where the capsule is. So each label stays readable
    /// while the capsule passes under it.
    func litUnderCapsule(position: CGFloat, count: Int) -> some View {
        foregroundStyle(.white)
            .mask { SlidingCapsule(position: position, count: count) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension PillSegmented {
    /// The switch of a screen whose pages can be swiped.
    init(pages model: SwipeModel<Option>, title: @escaping (Option) -> String) {
        self.init(options: model.options, selection: model.binding, position: { model.position }, title: title)
    }
}

/// The recessed track under a switch.
struct SegmentTrack: View {
    var body: some View {
        Capsule()
            .fill(Palette.track.shadow(.inner(color: Palette.shadow.opacity(0.14), radius: 2, y: 1)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.8), lineWidth: 1).blendMode(.plusLighter).opacity(0.5))
    }
}

struct SegmentCapsule: View {
    var body: some View {
        Capsule()
            .fill(Gradients.sageButton)
            .shadow(color: Palette.sage700.opacity(0.32), radius: 4, y: 3)
    }
}

/// The capsule of a switch at any place between its options.
struct SlidingCapsule: View {
    let position: CGFloat
    let count: Int

    var body: some View {
        GeometryReader { g in
            let width = g.size.width / CGFloat(max(1, count))
            SegmentCapsule()
                .frame(width: width)
                .offset(x: min(CGFloat(count - 1), max(0, position)) * width)
        }
    }
}

/// Capsule filter / choice chip.
struct Chip: View {
    let title: String
    var systemImage: String? = nil
    var assetImage: String? = nil
    var selected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let assetImage {
                    Image(assetImage)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 13, height: 13)
                        .foregroundStyle(selected ? Palette.sage700 : Palette.ink2)
                } else if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 13, weight: .medium))
                        .foregroundStyle(selected ? Palette.sage700 : Palette.ink2)
                }
                Text(title)
                    .font(.system(size: 14, weight: selected ? .semibold : .medium))
                    .monospacedDigit()
            }
            .foregroundStyle(selected ? Palette.sage900 : Palette.ink)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Capsule().fill(selected ? Palette.sageTint : Color(hex: 0xFCFAF4)))
            .overlay(Capsule().strokeBorder(selected ? Palette.sage400 : Palette.hairline, lineWidth: selected ? 1.5 : 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Horizontal row that fades out at the trailing edge to hint that it scrolls.
struct FadingScrollRow<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: spacing) { content }
                .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, 18, for: .scrollContent)
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.90),
                                     .init(color: .black.opacity(0), location: 1)],
                             startPoint: .leading, endPoint: .trailing))
    }
}
