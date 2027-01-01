import AppCore
import SwiftUI

/// The gold coin with the number of checks.
struct SixfoldCoin: View {
    let value: Int
    let side: CGFloat

    var body: some View {
        Text("\(value)")
            .font(.system(size: side * 0.64, weight: .bold))
            .foregroundStyle(Color(hex: 0x33280F))
            .frame(width: side, height: side)
            .background(Circle().fill(LinearGradient(colors: [Color(hex: 0xFBE7AE), Color(hex: 0xD3A852)], startPoint: .top, endPoint: .bottom))
                .padding(side * 0.02))
            .overlay(Circle().strokeBorder(Color(hex: 0xFFF7DF), lineWidth: side * 0.045))
    }
}

/// The Sixfold flower beside the flat board: the same stone, petals and number as on the table in 3D.
struct SixfoldFlowerView: View {
    let count: Int

    var body: some View {
        GeometryReader { geo in
            let radius = min(geo.size.width, geo.size.height) / 2
            // 0.112 is the stone's radius in 3D.
            let unit = radius / 0.112
            ZStack {
                Circle().fill(Self.color([0.80, 0.735, 0.61]))
                    .shadow(color: Palette.shadow.opacity(0.35), radius: 5, y: 3)
                Circle().fill(Self.color([0.785, 0.615, 0.22])).frame(width: 2 * 0.104 * unit)
                Circle().fill(Self.color([0.165, 0.235, 0.19])).frame(width: 2 * 0.099 * unit)
                ForEach(0..<6, id: \.self) { i in
                    let isLit = i < count
                    FlatPetal()
                        .fill(isLit ? Self.color(SixfoldEffects.hues[i]) : Self.color(SixfoldEffects.unlit).opacity(0.55))
                        .overlay(FlatPetal().stroke(.white.opacity(isLit ? 0.6 : 0.15), lineWidth: 1))
                        .frame(width: 0.062 * unit, height: (isLit ? 0.092 : 0.076) * unit)
                        .frame(height: 0.188 * unit, alignment: .center)
                        .offset(y: -(isLit ? 0.046 : 0.038) * unit)
                        .rotationEffect(.degrees(Double(i) * 60))
                }
                SixfoldCoin(value: count, side: 0.0613 * unit)
                    .id(count)
                    .transition(.opacity)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            // The move that lights a petal lands first.
            .animation(.easeInOut(duration: 0.25).delay(0.2), value: count)
        }
        .allowsHitTesting(false)
    }

    private static func color(_ c: SIMD3<Float>) -> Color {
        Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z))
    }
}

/// A petal whose foot is at the bottom.
struct FlatPetal: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let foot = CGPoint(x: rect.midX, y: rect.maxY), tip = CGPoint(x: rect.midX, y: rect.minY)
        path.move(to: foot)
        path.addCurve(to: tip, control1: CGPoint(x: rect.minX - rect.width * 0.12, y: rect.midY + rect.height * 0.1),
                      control2: CGPoint(x: rect.minX, y: rect.minY))
        path.addCurve(to: foot, control1: CGPoint(x: rect.maxX, y: rect.minY),
                      control2: CGPoint(x: rect.maxX + rect.width * 0.12, y: rect.midY + rect.height * 0.1))
        return path
    }
}
