import SwiftUI

/// The small gold crown that sits above every screen title.
struct CrownShape: Shape {
    func path(in r: CGRect) -> Path {
        let sx = r.width / 28, sy = r.height / 20
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * sx, y: r.minY + y * sy) }
        var path = Path()
        path.move(to: p(2, 16.8))
        path.addLine(to: p(4, 5.6))
        path.addLine(to: p(9.2, 10.6))
        path.addLine(to: p(14, 2))
        path.addLine(to: p(18.8, 10.6))
        path.addLine(to: p(24, 5.6))
        path.addLine(to: p(26, 16.8))
        path.closeSubpath()
        path.addRoundedRect(in: CGRect(x: r.minX + 2 * sx, y: r.minY + 16.4 * sy, width: 24 * sx, height: 3.4 * sy),
                            cornerSize: CGSize(width: sx, height: sy))
        for (x, y, rad) in [(4.0, 5.0, 1.5), (14.0, 1.7, 1.6), (24.0, 5.0, 1.5)] as [(CGFloat, CGFloat, CGFloat)] {
            path.addEllipse(in: CGRect(x: r.minX + (x - rad) * sx, y: r.minY + (y - rad) * sy,
                                       width: 2 * rad * sx, height: 2 * rad * sy))
        }
        return path
    }
}

struct CrownGlyph: View {
    var fill: LinearGradient = Gradients.gold
    var stroke: Color = Color(hex: 0xA97F38)
    var shadow: Color = Palette.goldDeep.opacity(0.25)

    var body: some View {
        CrownShape()
            .fill(fill)
            .overlay(CrownShape().stroke(stroke, lineWidth: 0.6))
            .shadow(color: shadow, radius: 1.5, y: 1)
    }
}

/// Crown with hairlines fading out to both sides.
struct CrownOrnament: View {
    var width: CGFloat = 160
    var crown: CGFloat = 24
    /// One colour for lines and crown; nil keeps the gold.
    var tint: Color? = nil

    private var line: Color { tint ?? Palette.gold }

    var body: some View {
        HStack(alignment: .bottom, spacing: 5) {
            Capsule()
                .fill(LinearGradient(colors: [line.opacity(0), line], startPoint: .leading, endPoint: .trailing))
                .frame(height: 1.3)
                .padding(.bottom, crown * 0.1)
            glyph.frame(width: crown, height: crown * 0.7)
            Capsule()
                .fill(LinearGradient(colors: [line, line.opacity(0)], startPoint: .leading, endPoint: .trailing))
                .frame(height: 1.3)
                .padding(.bottom, crown * 0.1)
        }
        .frame(width: width)
        .accessibilityHidden(true)
    }

    private var glyph: CrownGlyph {
        guard let tint else { return CrownGlyph() }
        return CrownGlyph(fill: Gradients.flat(tint), stroke: tint)
    }
}

private extension Gradients {
    /// A single colour where a gradient is expected.
    static func flat(_ color: Color) -> LinearGradient {
        LinearGradient(colors: [color, color], startPoint: .top, endPoint: .bottom)
    }
}

/// Thin rule with a small diamond in the middle (under the wordmark or ceremony header).
struct DiamondRule: View {
    var width: CGFloat = 150
    var color: Color = Palette.gold
    var diamondFill: LinearGradient = Gradients.gold

    var body: some View {
        HStack(spacing: 6) {
            Capsule().fill(LinearGradient(colors: [color.opacity(0), color], startPoint: .leading, endPoint: .trailing)).frame(height: 1.1)
            Rectangle().fill(diamondFill).frame(width: 7, height: 7).rotationEffect(.degrees(45))
            Capsule().fill(LinearGradient(colors: [color, color.opacity(0)], startPoint: .leading, endPoint: .trailing)).frame(height: 1.1)
        }
        .frame(width: width, height: 10)
        .accessibilityHidden(true)
    }
}

/// "AUGMENTED CHESS" in Cinzel gold with crown and diamond rule.
struct Wordmark: View {
    var size: CGFloat = 21
    /// One colour for dark backgrounds; nil keeps the gold.
    var tint: Color? = nil

    private var textFill: LinearGradient {
        guard let tint else { return Gradients.goldText }
        return Gradients.flat(tint)
    }

    private var diamondFill: LinearGradient {
        guard let tint else { return Gradients.gold }
        return Gradients.flat(tint)
    }

    var body: some View {
        VStack(spacing: 4) {
            CrownOrnament(width: size * 7.4, crown: size * 1.05, tint: tint)
            Text("AUGMENTED CHESS")
                .font(Typo.wordmark(size))
                .tracking(size * 0.06)
                .foregroundStyle(textFill)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            DiamondRule(width: size * 7.2, color: tint ?? Palette.gold, diamondFill: diamondFill)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Augmented Chess")
    }
}

/// Crown ornament + Playfair title (+ optional sage subtitle). Used as the in-content header
/// on tab roots.
struct ScreenTitle: View {
    let title: String
    var subtitle: String? = nil
    var size: CGFloat = 32

    var body: some View {
        VStack(spacing: 2) {
            CrownOrnament(width: size * 5.6, crown: size * 0.8)
            Text(title)
                .font(Typo.title(size))
                .foregroundStyle(LinearGradient(colors: [Color(hex: 0x4A3B26), Palette.titleInk],
                                                startPoint: .top, endPoint: .bottom))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let subtitle {
                Text(subtitle)
                    .font(.system(.title3, weight: .medium))
                    .foregroundStyle(Palette.sage600)
                    .padding(.top, 2)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Compact title for the navigation bar of pushed screens.
struct NavTitle: View {
    let title: String

    var body: some View {
        VStack(spacing: 0) {
            CrownOrnament(width: 120, crown: 17)
            Text(title)
                .font(Typo.title(23))
                .foregroundStyle(Palette.titleInk)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Section header row: "Augment Spotlight ……… All 18".
struct SectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(Typo.section).foregroundStyle(Palette.sage900)
            Spacer()
            trailing
        }
        .padding(.top, 6)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.title = title
        trailing = EmptyView()
    }
}
