import SwiftUI
import AppCore
import ChessCore

/// SILVER / GOLD / PRISMATIC capsule.
struct TierBadge: View {
    let tier: AugmentTier
    var small = false

    var body: some View {
        Text(tier.badge)
            .font(.system(size: small ? 9.5 : 11, weight: .bold))
            .tracking(0.8)
            .foregroundStyle(ink)
            .padding(.horizontal, small ? 7 : 10)
            .padding(.vertical, small ? 3 : 4.5)
            .background(Capsule().fill(fill))
            .overlay(Capsule().strokeBorder(border, lineWidth: 1))
            .shadow(color: Palette.shadow.opacity(0.08), radius: 2, y: 1)
    }

    private var ink: Color {
        switch tier {
        case .silver: Palette.silverInk
        case .gold: Palette.goldInk
        case .prismatic: Color(hex: 0x5E5B7A)
        }
    }

    private var fill: LinearGradient {
        switch tier {
        case .silver: LinearGradient(colors: [Color(hex: 0xF6F7F8), Color(hex: 0xE1E4E8)], startPoint: .top, endPoint: .bottom)
        case .gold: LinearGradient(colors: [Color(hex: 0xFBEFD0), Color(hex: 0xF1DBA4)], startPoint: .top, endPoint: .bottom)
        case .prismatic: Gradients.prismatic
        }
    }

    private var border: Color {
        switch tier {
        case .silver: Color(hex: 0xC9CDD2)
        case .gold: Color(hex: 0xDDBF7E)
        case .prismatic: Color(hex: 0xE3D8EC)
        }
    }
}

struct HexagonShape: Shape {
    func path(in r: CGRect) -> Path {
        let pts: [(CGFloat, CGFloat)] = [(0.5, 0.075), (0.875, 0.3), (0.875, 0.7), (0.5, 0.925), (0.125, 0.7), (0.125, 0.3)]
        var p = Path()
        for (i, (x, y)) in pts.enumerated() {
            let pt = CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }
}

/// Small faceted gem marking a draft stage's tier.
struct TierGem: View {
    let tier: AugmentTier
    var size: CGFloat = 17

    var body: some View {
        ZStack {
            HexagonShape().fill(fill)
            Path { p in
                p.move(to: CGPoint(x: size * 0.5, y: size * 0.075)); p.addLine(to: CGPoint(x: size * 0.5, y: size * 0.925))
                p.move(to: CGPoint(x: size * 0.125, y: size * 0.3)); p.addLine(to: CGPoint(x: size * 0.875, y: size * 0.7))
                p.move(to: CGPoint(x: size * 0.875, y: size * 0.3)); p.addLine(to: CGPoint(x: size * 0.125, y: size * 0.7))
            }
            .stroke(Color.white.opacity(0.5), lineWidth: 0.6)
            HexagonShape().stroke(edge, lineWidth: 0.8)
        }
        .frame(width: size, height: size)
        .accessibilityLabel(tier.description)
    }

    private var fill: LinearGradient {
        switch tier {
        case .silver: LinearGradient(colors: [Color(hex: 0xF4F5F7), Color(hex: 0xA9AEB5)], startPoint: .top, endPoint: .bottom)
        case .gold: LinearGradient(colors: [Color(hex: 0xFCE3A0), Color(hex: 0xC89338)], startPoint: .top, endPoint: .bottom)
        case .prismatic: LinearGradient(colors: [Color(hex: 0xF7C9E2), Color(hex: 0xC9CFF7), Color(hex: 0xBDEBDD), Color(hex: 0xF8E6B8)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private var edge: Color {
        switch tier {
        case .silver: Color(hex: 0x8D939A)
        case .gold: Color(hex: 0xA97F38)
        case .prismatic: Color(hex: 0xB3A9C9)
        }
    }
}

/// Victory / Defeat / Draw pill.
struct ResultPill: View {
    let result: MatchResult

    var body: some View {
        Text(result.title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, 13)
            .padding(.vertical, 6)
            .background(Capsule().fill(fill))
    }

    private var ink: Color {
        switch result {
        case .win: Color(hex: 0x47694F)
        case .loss: Palette.loss
        case .draw: Color(hex: 0x7A7466)
        }
    }

    private var fill: Color {
        switch result {
        case .win: Color(hex: 0xDEE9DD)
        case .loss: Palette.lossTint
        case .draw: Color(hex: 0xECE8DD)
        }
    }
}

/// Gold "Lv. 14" pill under avatars.
struct LevelPill: View {
    let level: Int
    var size: CGFloat = 11

    var body: some View {
        Text("Lv. \(level)")
            .font(.system(size: size, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, size * 0.75)
            .padding(.vertical, size * 0.22)
            .background(Capsule().fill(LinearGradient(colors: [Color(hex: 0xD8B061), Color(hex: 0xB58A3E)], startPoint: .top, endPoint: .bottom)))
            .overlay(Capsule().strokeBorder(Color(hex: 0xF2DDA8), lineWidth: 1))
            .shadow(color: Palette.goldDeep.opacity(0.3), radius: 3, y: 2)
    }
}

/// "↑ +18" / "−12" rating change chip.
struct DeltaChip: View {
    let delta: Int
    /// Colours the chip while `delta` is still counting up from 0; nil = the sign of `delta`.
    var sign: Int? = nil

    var body: some View {
        Text(Format.deltaChip(delta))
            .font(.system(size: 15, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle((sign ?? delta) >= 0 ? Color(hex: 0x3F7A52) : Palette.loss)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill((sign ?? delta) >= 0 ? Color(hex: 0xD4E9D6) : Palette.lossTint))
    }
}

/// Five strength pips for bots.
struct StrengthPips: View {
    let filled: Int

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { i in
                Capsule().fill(i < filled ? Palette.sage500 : Color(hex: 0xE2DDD0)).frame(width: 12, height: 4)
            }
        }
        .accessibilityLabel("Strength \(filled) of 5")
    }
}
