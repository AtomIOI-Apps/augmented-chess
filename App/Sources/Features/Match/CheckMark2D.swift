import AppCore
import ChessCore
import SwiftUI

/// The rose briar of a King in check, seen from above on the flat board: the same vine, coil and roses
/// as in 3D, drawn still. `CheckMarks` decides when it stands.
struct CheckMark2D: View {
    let view: CheckView
    let viewer: PlayerColor
    /// The coil goes when a mated King falls out of it.
    var hidesCoil = false
    /// Side of a square.
    let side: CGFloat

    /// Points per unit of the 3D board, where a square is 0.12.
    private var unit: CGFloat { side / 0.12 }

    static func centre(_ square: Square, viewer: PlayerColor, side: CGFloat) -> CGPoint {
        let column = viewer == .white ? square.file : 7 - square.file, row = viewer == .white ? 7 - square.rank : square.rank
        return CGPoint(x: (CGFloat(column) + 0.5) * side, y: (CGFloat(row) + 0.5) * side)
    }

    var body: some View {
        Canvas { context, _ in
            let king = Self.centre(view.king, viewer: viewer, side: side)
            for square in view.attackers where square != view.king {
                vine(&context, from: Self.centre(square, viewer: viewer, side: side), to: king)
            }
            guard !hidesCoil else { return }
            context.stroke(ring(king, 0.054), with: .color(Self.green), lineWidth: 0.014 * unit)
            for i in 0..<8 {
                let angle = CGFloat(i) / 8 * 2 * .pi
                leaf(&context, at: CGPoint(x: king.x + 0.056 * unit * cos(angle), y: king.y + 0.056 * unit * sin(angle)), angle: angle + 0.9, 0.026)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static let green = Color(red: 0.235, green: 0.35, blue: 0.15)
    private static let leafGreen = Color(red: 0.33, green: 0.50, blue: 0.21)

    private func ring(_ middle: CGPoint, _ radius: CGFloat) -> Path {
        let r = radius * unit
        return Path(ellipseIn: CGRect(x: middle.x - r, y: middle.y - r, width: 2 * r, height: 2 * r))
    }

    private func vine(_ context: inout GraphicsContext, from a: CGPoint, to k: CGPoint) {
        let dx = k.x - a.x, dy = k.y - a.y, length = hypot(dx, dy)
        guard length > 0 else { return }
        let end = 0.052 * unit / length, across = CGPoint(x: dy / length, y: -dx / length)
        func point(_ w: CGFloat) -> CGPoint {
            let v = end + (1 - 2 * end) * w, sway = 0.011 * unit * sin(17 * w) * sin(.pi * w)
            return CGPoint(x: a.x + dx * v + across.x * sway, y: a.y + dy * v + across.y * sway)
        }
        var path = Path()
        path.move(to: point(0))
        for i in 1...26 { path.addLine(to: point(CGFloat(i) / 26)) }
        context.stroke(ring(a, 0.054), with: .color(Self.green), lineWidth: 0.0136 * unit)
        context.stroke(path, with: .color(Self.green), style: StrokeStyle(lineWidth: 0.0156 * unit, lineCap: .round, lineJoin: .round))
        let count = max(3, Int((length / unit / 0.055).rounded()))
        for i in 1..<count {
            let turn: CGFloat = i % 2 == 1 ? 1 : -1, p = point(CGFloat(i) / CGFloat(count))
            leaf(&context, at: p, angle: atan2(across.y * turn, across.x * turn) + 0.3 * turn, 0.034)
            guard i % 3 == 1 else { continue }
            let q = CGPoint(x: p.x - across.x * turn * 0.012 * unit, y: p.y - across.y * turn * 0.012 * unit)
            FlatRose.draw(&context, at: q, radius: 0.017 * unit)
        }
    }

    private func leaf(_ context: inout GraphicsContext, at p: CGPoint, angle: CGFloat, _ size: CGFloat) {
        var copy = context
        copy.translateBy(x: p.x, y: p.y)
        copy.rotate(by: .radians(angle + .pi / 2))
        let s = size * unit
        copy.fill(FlatPetal().path(in: CGRect(x: -0.27 * s, y: -s, width: 0.54 * s, height: s)), with: .color(Self.leafGreen))
    }
}

/// The roses that lie over the pieces: one beside a King in check, thirteen on a mated one.
struct CheckRoses2D: View {
    let mark: CheckMark
    let viewer: PlayerColor
    let side: CGFloat
    /// The side on which a mated King falls; nil while he stands.
    let fallsTo: CGFloat?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var open = false

    private var unit: CGFloat { side / 0.12 }

    var body: some View {
        let king = CheckMark2D.centre(mark.view.king, viewer: viewer, side: side)
        ZStack {
            if mark.isMate {
                ForEach(0..<13, id: \.self) { i in
                    let p = place(i)
                    FlatRose(radius: ((fallsTo == nil ? 0.030 : 0.021) - 0.003 * CGFloat(i % 3)) * unit)
                        .scaleEffect(open || reduceMotion ? 1 : 0.01)
                        .animation(.spring(response: 0.3, dampingFraction: 0.6).delay(0.55 + 0.03 * Double(i)), value: open)
                        .position(x: king.x + p.x, y: king.y + p.y)
                }
            } else {
                FlatRose(radius: 0.032 * unit)
                    .position(x: king.x + (king.x > 7 * side ? -0.040 : 0.040) * unit, y: king.y + (king.y < side ? 0.040 : -0.040) * unit)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { open = true }
    }

    private func place(_ i: Int) -> CGPoint {
        let n = CGFloat(i)
        if let fallsTo {
            // Along both sides of him, so that he can still be seen.
            return CGPoint(x: fallsTo * (0.24 + 0.92 * n / 12) * side, y: (0.42 + (i % 2 == 0 ? 0.31 : -0.31) + 0.04 * cos(2.4 * n)) * side)
        }
        let r = (0.045 + 0.012 * CGFloat(i % 3)) * unit
        return CGPoint(x: r * cos(2.4 * n), y: r * sin(2.4 * n))
    }
}

struct FlatRose: View {
    let radius: CGFloat

    var body: some View {
        Canvas { context, size in
            Self.draw(&context, at: CGPoint(x: size.width / 2, y: size.height / 2), radius: radius)
        }
        .frame(width: 2.4 * radius, height: 2.4 * radius)
    }

    static func draw(_ context: inout GraphicsContext, at p: CGPoint, radius: CGFloat) {
        func petals(_ count: Int, _ reach: CGFloat, _ turn: CGFloat, _ color: Color) {
            for i in 0..<count {
                let a = CGFloat(i) / CGFloat(count) * 2 * .pi + turn, r = reach * radius
                let c = CGPoint(x: p.x + 0.52 * r * cos(a), y: p.y + 0.52 * r * sin(a)), q = 0.5 * r
                context.fill(Path(ellipseIn: CGRect(x: c.x - q, y: c.y - q, width: 2 * q, height: 2 * q)), with: .color(color))
            }
        }
        petals(6, 1, 0, Color(red: 0.52, green: 0.035, blue: 0.11))
        petals(5, 0.80, 0.5, Color(red: 0.74, green: 0.075, blue: 0.16))
        petals(4, 0.54, 0.2, Color(red: 0.88, green: 0.20, blue: 0.29))
        petals(3, 0.30, 0.9, Color(red: 0.52, green: 0.035, blue: 0.11))
    }
}
