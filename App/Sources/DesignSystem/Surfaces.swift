import SwiftUI

/// Warm parchment ground with a soft light pool at the top.
struct ParchmentBackground: View {
    var glow: Color = Color(hex: 0xFFFEFA)

    var body: some View {
        ZStack {
            Palette.parchment
            RadialGradient(colors: [glow, glow.opacity(0)], center: .top, startRadius: 0, endRadius: 560)
            LinearGradient(colors: [.clear, Palette.parchmentDeep.opacity(0.8)], startPoint: .center, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}

enum CardTone {
    case ivory, gold, silver, prismatic, sage

    var fill: LinearGradient {
        let c: [Color]
        switch self {
        case .ivory: c = [Color(hex: 0xFEFCF8), Color(hex: 0xF9F5EC)]
        case .gold: c = [Color(hex: 0xFFFBEF), Color(hex: 0xF8ECCD)]
        case .silver: c = [Color(hex: 0xFBFBF9), Color(hex: 0xEFEDEA)]
        case .prismatic: c = [Color(hex: 0xFCF0F7), Color(hex: 0xEEEDFB), Color(hex: 0xE9F6F1), Color(hex: 0xFBF4E4)]
        case .sage: c = [Color(hex: 0xF5F9F3), Color(hex: 0xE5EEE3)]
        }
        return LinearGradient(colors: c, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var border: Color {
        switch self {
        case .ivory: Palette.hairline
        case .gold: Color(hex: 0xDFC27F)
        case .silver: Color(hex: 0xD6D2C9)
        case .prismatic: Color(hex: 0xE1D6EC)
        case .sage: Color(hex: 0xB9CBB9)
        }
    }
}

struct CardSurface: ViewModifier {
    var tone: CardTone = .ivory
    var radius: CGFloat = 22
    var highlighted = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                shape.fill(tone.fill)
                    .overlay {
                        shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0)],
                                                          startPoint: .top, endPoint: .center), lineWidth: 1.5)
                            .padding(0.5)
                    }
                    .overlay {
                        if highlighted {
                            shape.strokeBorder(Gradients.goldRim, lineWidth: 2)
                        } else {
                            shape.strokeBorder(tone.border, lineWidth: 1)
                        }
                    }
                    .shadow(color: (highlighted ? Palette.gold : Palette.shadow).opacity(highlighted ? 0.28 : 0.09),
                            radius: highlighted ? 16 : 12, y: highlighted ? 8 : 6)
            }
    }
}

extension View {
    func cardSurface(_ tone: CardTone = .ivory, radius: CGFloat = 22, highlighted: Bool = false) -> some View {
        modifier(CardSurface(tone: tone, radius: radius, highlighted: highlighted))
    }

    /// Fades content into the parchment under the status bar on screens without a nav bar.
    func statusBarFade() -> some View {
        overlay(alignment: .top) {
            Color.clear
                .frame(height: 24)
                .background(
                    LinearGradient(stops: [
                        .init(color: Palette.parchmentTop, location: 0),
                        .init(color: Palette.parchmentTop.opacity(0.96), location: 0.72),
                        .init(color: Palette.parchmentTop.opacity(0), location: 1),
                    ], startPoint: .top, endPoint: .bottom),
                    ignoresSafeAreaEdges: .top
                )
                .allowsHitTesting(false)
        }
    }

    /// Fades scrolled content into the parchment behind and below the floating tab bar.
    func bottomBarFade(visible: Bool = true) -> some View {
        overlay(alignment: .bottom) {
            Color.clear
                .frame(height: 26)
                .background(
                    LinearGradient(stops: [
                        .init(color: Palette.parchmentDeep.opacity(0), location: 0),
                        .init(color: Palette.parchmentDeep.opacity(0.94), location: 0.30),
                        .init(color: Palette.parchmentDeep, location: 1),
                    ], startPoint: .top, endPoint: .bottom),
                    ignoresSafeAreaEdges: .bottom
                )
                .opacity(visible ? 1 : 0)
                .allowsHitTesting(false)
        }
    }
}

/// Slow diagonal shimmer for Prismatic cards.
struct PrismaticSheen: View {
    @State private var phase: CGFloat = -1

    var body: some View {
        GeometryReader { g in
            LinearGradient(colors: [.white.opacity(0), .white.opacity(0.55), Color(hex: 0xF4D9F0).opacity(0.35), .white.opacity(0)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: g.size.width * 0.6)
                .rotationEffect(.degrees(18))
                .offset(x: phase * g.size.width * 1.6)
                .blendMode(.softLight)
        }
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.easeInOut(duration: 3.6).repeatForever(autoreverses: false).delay(Double.random(in: 0...1.5))) {
                phase = 1
            }
        }
    }
}
