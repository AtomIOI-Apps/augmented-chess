import SwiftUI
import AppCore

/// Circular portrait in a gold ring. Bots can show their level under it.
struct Avatar: View {
    enum Content: Hashable {
        case image(String)
        case photo(Data)
        case monogram(String, hue: Double)
    }

    let content: Content
    var size: CGFloat = 52
    var ring: CGFloat = 3
    var level: Int? = nil

    var body: some View {
        inner
            .frame(width: size, height: size)
            .clipShape(Circle())
            .padding(ring)
            .background(Circle().fill(Gradients.goldRim))
            .shadow(color: Palette.goldDeep.opacity(0.25), radius: size * 0.12, y: size * 0.06)
            .overlay(alignment: .bottom) {
                if let level {
                    LevelPill(level: level, size: max(9, size * 0.2)).offset(y: size * 0.16)
                }
            }
    }

    @ViewBuilder private var inner: some View {
        switch content {
        case .image(let name):
            Image(name).resizable().scaledToFill()
        case .photo(let data):
            if let photo = ProfilePhoto.image(data) {
                Image(uiImage: photo).resizable().scaledToFill()
            } else {
                Image(ProfilePicture.standard.asset).resizable().scaledToFill()
            }
        case .monogram(let letter, let hue):
            ZStack {
                LinearGradient(colors: [Color(hue: hue, saturation: 0.22, brightness: 0.86),
                                        Color(hue: hue, saturation: 0.36, brightness: 0.6)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Text(letter)
                    .font(Typo.display(size * 0.46))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.15), radius: 1, y: 1)
            }
        }
    }
}

extension Avatar {
    init(bot: BotProfile, size: CGFloat = 52, ring: CGFloat = 3, showLevel: Bool = false) {
        self.init(content: bot.portrait.map { .image($0) } ?? .monogram(bot.initial, hue: bot.hue),
                  size: size, ring: ring, level: showLevel ? bot.level : nil)
    }

    init(profile: PlayerProfile, size: CGFloat = 52, ring: CGFloat = 3) {
        self.init(content: profile.photo.map { .photo($0) } ?? .image(profile.picture.asset), size: size, ring: ring)
    }

    /// Another person: the picture they chose, or their initial if it is not known.
    init(person name: String, picture: ProfilePicture?, hue: Double, fallback: String = "P",
         size: CGFloat = 52, ring: CGFloat = 3) {
        let initial = String(name.prefix(1)).uppercased()
        self.init(content: picture.map { .image($0.asset) } ?? .monogram(initial.isEmpty ? fallback : initial, hue: hue),
                  size: size, ring: ring)
    }
}

/// Laurel branches framing a crest or victory crown (gold by default).
struct LaurelWreath: View {
    var colors: [Color] = [Color(hex: 0xF6DD9C), Color(hex: 0xD2A552), Color(hex: 0xA97F38)]

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = min(size.width, size.height) * 0.42
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: colors),
                startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: size.width * 0.3, y: size.height))
            for side in [-1.0, 1.0] {
                // Stem: from the bottom up each side, open at the top.
                var stem = Path()
                let a0 = side < 0 ? 100.0 : 80.0
                let a1 = side < 0 ? 232.0 : -52.0
                stem.addArc(center: c, radius: r, startAngle: .degrees(a0), endAngle: .degrees(a1), clockwise: side > 0)
                ctx.stroke(stem, with: shading, style: StrokeStyle(lineWidth: max(1.2, r * 0.018), lineCap: .round))
                let count = 8
                for i in 0..<count {
                    let t = Double(i) / Double(count - 1)
                    let deg = side < 0 ? 106 + t * 122 : 74 - t * 122
                    let a = deg * .pi / 180
                    let pos = CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
                    // Direction of growth along the arc (towards the top).
                    let tangent = side < 0 ? atan2(cos(a), -sin(a)) : atan2(-cos(a), sin(a))
                    let scale = 1 - 0.38 * t
                    let len = r * 0.34 * scale, wid = r * 0.13 * scale
                    for outer in [true, false] {
                        let tilt = (outer ? -1.0 : 1.0) * side * 0.55
                        let leaf = Path(ellipseIn: CGRect(x: 0, y: -wid / 2, width: len, height: wid))
                        let normalShift = (outer ? 1.0 : -1.0) * r * 0.035
                        let nx = cos(a) * normalShift, ny = sin(a) * normalShift
                        let transform = CGAffineTransform(rotationAngle: tangent + tilt)
                            .concatenating(CGAffineTransform(translationX: pos.x + nx, y: pos.y + ny))
                        ctx.fill(leaf.applying(transform), with: shading)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Rank badge art for a rating.
struct RankBadge: View {
    let rank: Rank
    var size: CGFloat = 76

    var body: some View {
        Image(rank.tier.badgeAsset)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .shadow(color: Palette.goldDeep.opacity(0.22), radius: size * 0.08, y: size * 0.05)
            .accessibilityLabel(rank.title)
    }
}

/// Animated sage → gold progress capsule.
struct RatingBar: View {
    let progress: Double
    var height: CGFloat = 12
    @State private var shown = false

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track.shadow(.inner(color: Palette.shadow.opacity(0.16), radius: 1.5, y: 1)))
                Capsule()
                    .fill(Gradients.rating)
                    .overlay(Capsule().fill(LinearGradient(colors: [.white.opacity(0.18), .clear], startPoint: .top, endPoint: .bottom)))
                    .frame(width: max(height, g.size.width * (shown ? min(1, max(0, progress)) : 0)))
            }
        }
        .frame(height: height)
        .onAppear {
            withAnimation(.spring(response: 1.0, dampingFraction: 0.86).delay(0.15)) { shown = true }
        }
        .accessibilityElement()
        .accessibilityValue(Format.percent(progress))
    }
}
