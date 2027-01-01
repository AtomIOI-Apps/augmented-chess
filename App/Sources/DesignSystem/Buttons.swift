import SwiftUI
import AppCore

/// Sage capsule with a gold rim: the one primary action per screen.
struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = 56
    /// A darker sage, without the light on top.
    var deep = false
    /// The title grows with the text size of the phone.
    var scales = false
    /// In percent: the system rounds it to whole pixels, too coarse for a factor near 1.
    @ScaledMetric(relativeTo: .headline) private var growth: CGFloat = 100
    @Environment(\.hapticsOn) private var hapticsOn
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.sound) private var sound

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 19 * (scales ? growth / 100 : 1), weight: .semibold))
            .labelStyle(ButtonLabelStyle())
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background {
                Capsule()
                    .fill(deep ? Gradients.sageButtonDeep : Gradients.sageButton)
                    .overlay(Capsule().fill(LinearGradient(colors: [.white.opacity(deep ? 0 : 0.22), .clear], startPoint: .top, endPoint: .center)))
                    .overlay(Capsule().strokeBorder(Gradients.goldRim, lineWidth: 1.5))
                    .shadow(color: Palette.sage700.opacity(configuration.isPressed ? 0.18 : 0.32),
                            radius: configuration.isPressed ? 6 : 11, y: configuration.isPressed ? 3 : 8)
            }
            .opacity(isEnabled ? 1 : 0.5)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.26, dampingFraction: 0.7), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { sound?.play(.tap) }
            }
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.75), trigger: configuration.isPressed) { _, pressed in
                pressed && hapticsOn
            }
    }
}

/// Ivory capsule with a gold hairline ("Watch Replay", "Home").
struct SecondaryButtonStyle: ButtonStyle {
    var height: CGFloat = 52
    var rim: Color = Palette.hairline
    var scales = false
    /// In percent: the system rounds it to whole pixels, too coarse for a factor near 1.
    @ScaledMetric(relativeTo: .headline) private var growth: CGFloat = 100
    @Environment(\.hapticsOn) private var hapticsOn
    @Environment(\.sound) private var sound

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17 * (scales ? growth / 100 : 1), weight: .semibold))
            .labelStyle(ButtonLabelStyle(iconColor: Palette.ink2))
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background {
                Capsule().fill(Color(hex: 0xFFFDF8))
                    .overlay(Capsule().strokeBorder(rim, lineWidth: 1))
                    .shadow(color: Palette.shadow.opacity(0.08), radius: 8, y: 4)
            }
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.26, dampingFraction: 0.7), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { sound?.play(.tap, gain: 0.95) }
            }
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.5), trigger: configuration.isPressed) { _, pressed in
                pressed && hapticsOn
            }
    }
}

/// Muted pill ("Cancel Search").
struct QuietButtonStyle: ButtonStyle {
    @Environment(\.sound) private var sound

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 18, weight: .semibold))
            .labelStyle(ButtonLabelStyle(iconColor: Palette.ink2))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 28)
            .frame(height: 52)
            .background(Capsule().fill(Color(hex: 0xE6E0D2)))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.26, dampingFraction: 0.7), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { sound?.play(.tap, gain: 0.9) }
            }
    }
}

/// Tappable cards: a gentle press-in with a light tap.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    @Environment(\.hapticsOn) private var hapticsOn
    @Environment(\.sound) private var sound

    init(scale: CGFloat = 0.97) { self.scale = scale }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? -0.015 : 0)
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { sound?.play(.tap, gain: 0.85) }
            }
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.45), trigger: configuration.isPressed) { _, pressed in
                pressed && hapticsOn
            }
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
    static func primary(height: CGFloat = 56, deep: Bool = false, scales: Bool = false) -> PrimaryButtonStyle {
        PrimaryButtonStyle(height: height, deep: deep, scales: scales)
    }
}

extension ButtonStyle where Self == SecondaryButtonStyle {
    static var secondary: SecondaryButtonStyle { SecondaryButtonStyle() }
    static var outlined: SecondaryButtonStyle { SecondaryButtonStyle(height: 56, rim: Palette.outline, scales: true) }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

/// Icon + title with the spacing the mockups use.
struct ButtonLabelStyle: LabelStyle {
    var iconColor: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            if let iconColor {
                configuration.icon.foregroundStyle(iconColor)
            } else {
                configuration.icon
            }
            configuration.title
        }
    }
}

/// 46 pt round frosted button (Liquid Glass) with a gold line icon.
struct GlassIconButton: View {
    let systemImage: String
    var tint: Color = Palette.goldDeep
    var size: CGFloat = 46
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            GlassIcon(systemImage: systemImage, tint: tint, size: size)
        }
        .buttonStyle(.pressable)
    }
}

/// The visual of `GlassIconButton`, usable inside a NavigationLink.
struct GlassIcon: View {
    let systemImage: String
    var tint: Color = Palette.goldDeep
    var size: CGFloat = 46

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .glassEffect(.regular.tint(Color.white.opacity(0.45)).interactive(), in: .circle)
            .shadow(color: Palette.shadow.opacity(0.12), radius: 8, y: 5)
            .contentShape(Circle())
    }
}
