import SwiftUI
import UIKit
import AppCore
import ChessCore

/// Crisp 2D Staunton chess piece vector illustration tinted to the active PieceTheme.
/// Normalized to a 45×45 coordinate grid so silhouettes stay sharp at any board size.
struct ChessPiece2DView: View {
    let kind: PieceKind
    let color: PlayerColor
    let pieceTheme: PieceTheme

    var body: some View {
        let palette = PiecePalette(color: color, theme: pieceTheme)

        Canvas { context, size in
            let side = min(size.width, size.height)
            guard side > 0 else { return }
            let originX = (size.width - side) * 0.5
            let originY = (size.height - side) * 0.5
            let k = side / 45.0

            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: originX + x * k, y: originY + y * k)
            }

            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
                CGRect(x: originX + x * k, y: originY + y * k, width: w * k, height: h * k)
            }

            let fillShading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [palette.fillTop, palette.fillBottom]),
                startPoint: pt(16, 6),
                endPoint: pt(30, 41)
            )
            let outerStyle = StrokeStyle(lineWidth: max(1.1, 1.55 * k), lineCap: .round, lineJoin: .round)
            let detailStyle = StrokeStyle(lineWidth: max(0.95, 1.25 * k), lineCap: .round, lineJoin: .round)
            let accentStyle = StrokeStyle(lineWidth: max(1.1, 1.45 * k), lineCap: .round, lineJoin: .round)

            // Soft grounded shadow under the piece silhouette.
            var shadowed = context
            shadowed.addFilter(.shadow(color: palette.dropShadow, radius: max(1.0, 1.4 * k), x: 0, y: max(0.8, 1.1 * k)))

            func drawFilled(_ path: Path, on ctx: GraphicsContext = shadowed) {
                ctx.fill(path, with: fillShading)
                ctx.stroke(path, with: .color(palette.outline), style: outerStyle)
            }

            func drawDetail(_ path: Path, style: StrokeStyle = detailStyle) {
                context.stroke(path, with: .color(palette.detail), style: style)
            }

            func drawCircle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) {
                let p = Path(ellipseIn: rect(cx - r, cy - r, r * 2, r * 2))
                context.fill(p, with: fillShading)
                context.stroke(p, with: .color(palette.outline), style: outerStyle)
            }

            switch kind {
            case .pawn:
                var body = Path()
                body.move(to: pt(11.5, 39.5))
                body.addLine(to: pt(11.5, 36.8))
                body.addCurve(to: pt(16.4, 31.8), control1: pt(11.5, 34.8), control2: pt(14.2, 33.8))
                body.addCurve(to: pt(19.0, 24.4), control1: pt(18.4, 29.8), control2: pt(19.0, 26.8))
                body.addLine(to: pt(26.0, 24.4))
                body.addCurve(to: pt(28.6, 31.8), control1: pt(26.0, 26.8), control2: pt(26.6, 29.8))
                body.addCurve(to: pt(33.5, 36.8), control1: pt(30.8, 33.8), control2: pt(33.5, 34.8))
                body.addLine(to: pt(33.5, 39.5))
                body.closeSubpath()
                drawFilled(body)

                let collar = Path(roundedRect: rect(16.2, 22.0, 12.6, 2.8), cornerRadius: 1.4 * k)
                drawFilled(collar, on: context)

                let head = Path(ellipseIn: rect(22.5 - 4.7, 17.6 - 4.7, 9.4, 9.4))
                drawFilled(head)

                var seam = Path()
                seam.move(to: pt(13.2, 36.8))
                seam.addLine(to: pt(31.8, 36.8))
                drawDetail(seam)

                var neck = Path()
                neck.move(to: pt(17.6, 23.4))
                neck.addLine(to: pt(27.4, 23.4))
                drawDetail(neck)

            case .rook:
                var tower = Path()
                let verts: [(CGFloat, CGFloat)] = [
                    (9.5, 39.5), (9.5, 36.0), (11.5, 34.8), (13.5, 32.0),
                    (14.3, 19.0), (11.5, 16.2), (11.5, 9.5), (16.2, 9.5),
                    (16.2, 13.6), (19.5, 13.6), (19.5, 9.5), (25.5, 9.5),
                    (25.5, 13.6), (28.8, 13.6), (28.8, 9.5), (33.5, 9.5),
                    (33.5, 16.2), (30.7, 19.0), (31.5, 32.0), (33.5, 34.8),
                    (35.5, 36.0), (35.5, 39.5)
                ]
                tower.move(to: pt(verts[0].0, verts[0].1))
                for v in verts.dropFirst() {
                    tower.addLine(to: pt(v.0, v.1))
                }
                tower.closeSubpath()
                drawFilled(tower)

                var seams = Path()
                seams.move(to: pt(12.2, 16.2)); seams.addLine(to: pt(32.8, 16.2))
                seams.move(to: pt(14.8, 19.0)); seams.addLine(to: pt(30.2, 19.0))
                seams.move(to: pt(14.0, 32.0)); seams.addLine(to: pt(31.0, 32.0))
                seams.move(to: pt(11.4, 36.0)); seams.addLine(to: pt(33.6, 36.0))
                drawDetail(seams)

            case .bishop:
                var base = Path()
                base.move(to: pt(9.5, 39.5))
                base.addLine(to: pt(9.5, 36.4))
                base.addCurve(to: pt(16.2, 31.2), control1: pt(11.2, 34.6), control2: pt(14.8, 33.6))
                base.addLine(to: pt(28.8, 31.2))
                base.addCurve(to: pt(35.5, 36.4), control1: pt(30.2, 33.6), control2: pt(33.8, 34.6))
                base.addLine(to: pt(35.5, 39.5))
                base.closeSubpath()
                drawFilled(base)

                var mitre = Path()
                mitre.move(to: pt(16.4, 28.8))
                mitre.addCurve(to: pt(22.5, 10.2), control1: pt(12.2, 24.4), control2: pt(13.6, 15.2))
                mitre.addCurve(to: pt(30.4, 18.8), control1: pt(27.4, 12.8), control2: pt(29.8, 16.0))
                mitre.addLine(to: pt(23.2, 22.4))
                mitre.addLine(to: pt(24.4, 23.8))
                mitre.addLine(to: pt(30.8, 20.8))
                mitre.addCurve(to: pt(28.6, 28.8), control1: pt(31.4, 24.8), control2: pt(30.2, 27.4))
                mitre.closeSubpath()
                drawFilled(mitre)

                let collar = Path(roundedRect: rect(14.6, 28.4, 15.8, 3.0), cornerRadius: 1.5 * k)
                drawFilled(collar, on: context)

                drawCircle(22.5, 7.8, 2.5)

                // Highlight the diagonal mitre cut and base bands so dark bishops read cleanly.
                var slit = Path()
                slit.move(to: pt(29.8, 19.6))
                slit.addLine(to: pt(23.4, 22.8))
                drawDetail(slit, style: accentStyle)

                var bands = Path()
                bands.move(to: pt(16.4, 29.9)); bands.addLine(to: pt(28.6, 29.9))
                bands.move(to: pt(11.4, 36.4)); bands.addLine(to: pt(33.6, 36.4))
                drawDetail(bands)

            case .knight:
                var horse = Path()
                horse.move(to: pt(9.5, 39.5))
                horse.addLine(to: pt(9.5, 36.0))
                horse.addLine(to: pt(11.2, 35.0))
                horse.addCurve(to: pt(21.6, 22.8), control1: pt(14.5, 30.5), control2: pt(20.8, 27.0))
                horse.addCurve(to: pt(12.8, 25.8), control1: pt(18.4, 22.4), control2: pt(15.5, 24.8))
                horse.addCurve(to: pt(8.8, 21.8), control1: pt(10.0, 26.2), control2: pt(8.2, 24.2))
                horse.addCurve(to: pt(17.5, 10.8), control1: pt(10.4, 18.0), control2: pt(14.4, 13.8))
                horse.addLine(to: pt(17.8, 6.4))
                horse.addLine(to: pt(21.8, 9.6))
                horse.addCurve(to: pt(35.4, 24.8), control1: pt(29.2, 9.4), control2: pt(35.2, 14.8))
                horse.addCurve(to: pt(33.8, 35.0), control1: pt(35.6, 30.2), control2: pt(34.4, 33.4))
                horse.addLine(to: pt(35.5, 36.0))
                horse.addLine(to: pt(35.5, 39.5))
                horse.closeSubpath()
                drawFilled(horse)

                var mane = Path()
                mane.move(to: pt(24.6, 12.2))
                mane.addCurve(to: pt(31.0, 32.8), control1: pt(31.0, 14.4), control2: pt(32.4, 21.5))
                drawDetail(mane, style: accentStyle)

                var baseLine = Path()
                baseLine.move(to: pt(11.4, 36.0))
                baseLine.addLine(to: pt(33.6, 36.0))
                drawDetail(baseLine)

                // Eye & nostril
                let eye = Path(ellipseIn: rect(16.8 - 1.3, 15.8 - 1.3, 2.6, 2.6))
                context.fill(eye, with: .color(palette.detail))
                let nostril = Path(ellipseIn: rect(11.4 - 0.9, 22.5 - 0.9, 1.8, 1.8))
                context.fill(nostril, with: .color(palette.detail))

            case .queen:
                var crown = Path()
                let verts: [(CGFloat, CGFloat)] = [
                    (10.0, 39.5), (10.0, 36.2), (11.5, 34.4), (11.8, 30.5),
                    (7.6, 15.2), (13.4, 24.2), (14.6, 11.8), (18.6, 23.6),
                    (22.5, 10.2), (26.4, 23.6), (30.4, 11.8), (31.6, 24.2),
                    (37.4, 15.2), (33.2, 30.5), (33.5, 34.4), (35.0, 36.2),
                    (35.0, 39.5)
                ]
                crown.move(to: pt(verts[0].0, verts[0].1))
                for v in verts.dropFirst() {
                    crown.addLine(to: pt(v.0, v.1))
                }
                crown.closeSubpath()
                drawFilled(crown)

                let orbs: [(CGFloat, CGFloat)] = [
                    (7.2, 13.4), (14.3, 9.8), (22.5, 8.2), (30.7, 9.8), (37.8, 13.4)
                ]
                for (ox, oy) in orbs {
                    drawCircle(ox, oy, 2.1)
                }

                var bands = Path()
                bands.move(to: pt(12.2, 30.6))
                bands.addQuadCurve(to: pt(32.8, 30.6), control: pt(22.5, 28.4))
                bands.move(to: pt(11.8, 33.8))
                bands.addQuadCurve(to: pt(33.2, 33.8), control: pt(22.5, 31.8))
                bands.move(to: pt(11.2, 36.6))
                bands.addQuadCurve(to: pt(33.8, 36.6), control: pt(22.5, 34.8))
                drawDetail(bands)

            case .king:
                // Unified royal cross (single clean contour, no interior overlap seams).
                var cross = Path()
                let crossVerts: [(CGFloat, CGFloat)] = [
                    (20.9, 4.4), (24.1, 4.4), (24.1, 6.9), (27.1, 6.9),
                    (27.1, 9.9), (24.1, 9.9), (24.1, 13.4), (20.9, 13.4),
                    (20.9, 9.9), (17.9, 9.9), (17.9, 6.9), (20.9, 6.9)
                ]
                cross.move(to: pt(crossVerts[0].0, crossVerts[0].1))
                for v in crossVerts.dropFirst() {
                    cross.addLine(to: pt(v.0, v.1))
                }
                cross.closeSubpath()
                drawFilled(cross, on: context)

                var crest = Path()
                crest.move(to: pt(18.6, 28.0))
                crest.addCurve(to: pt(22.5, 12.6), control1: pt(18.4, 15.0), control2: pt(20.4, 12.6))
                crest.addCurve(to: pt(26.4, 28.0), control1: pt(24.6, 12.6), control2: pt(26.6, 15.0))
                crest.closeSubpath()
                drawFilled(crest, on: context)

                var body = Path()
                body.move(to: pt(10.0, 39.5))
                body.addLine(to: pt(10.0, 36.2))
                body.addLine(to: pt(11.6, 34.2))
                body.addLine(to: pt(12.4, 30.4))
                body.addCurve(to: pt(15.4, 15.6), control1: pt(7.0, 24.4), control2: pt(7.6, 15.4))
                body.addCurve(to: pt(22.5, 21.8), control1: pt(19.6, 15.8), control2: pt(21.6, 18.8))
                body.addCurve(to: pt(29.6, 15.6), control1: pt(23.4, 18.8), control2: pt(25.4, 15.8))
                body.addCurve(to: pt(32.6, 30.4), control1: pt(37.4, 15.4), control2: pt(38.0, 24.4))
                body.addLine(to: pt(33.4, 34.2))
                body.addLine(to: pt(35.0, 36.2))
                body.addLine(to: pt(35.0, 39.5))
                body.closeSubpath()
                drawFilled(body)

                var details = Path()
                details.move(to: pt(22.5, 21.6))
                details.addLine(to: pt(22.5, 30.2))
                details.move(to: pt(12.6, 30.4))
                details.addQuadCurve(to: pt(32.4, 30.4), control: pt(22.5, 28.2))
                details.move(to: pt(11.8, 33.8))
                details.addQuadCurve(to: pt(33.2, 33.8), control: pt(22.5, 31.8))
                details.move(to: pt(11.2, 36.6))
                details.addQuadCurve(to: pt(33.8, 36.6), control: pt(22.5, 34.8))
                drawDetail(details)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

private struct PiecePalette {
    let fillTop: Color
    let fillBottom: Color
    let outline: Color
    let detail: Color
    let dropShadow: Color

    init(color: PlayerColor, theme: PieceTheme) {
        let style = PieceThemeStyle.forTheme(theme)
        let base = color == .white ? style.whiteColor : style.blackColor

        var r: CGFloat = 0.5, g: CGFloat = 0.5, b: CGFloat = 0.5, a: CGFloat = 1
        base.getRed(&r, green: &g, blue: &b, alpha: &a)

        if color == .white {
            fillTop = Color(.sRGB,
                            red: min(1, Double(r) + 0.04),
                            green: min(1, Double(g) + 0.04),
                            blue: min(1, Double(b) + 0.04))
            fillBottom = Color(.sRGB,
                               red: max(0, Double(r) - 0.07),
                               green: max(0, Double(g) - 0.07),
                               blue: max(0, Double(b) - 0.08))
            outline = theme == .boxwood
                ? Color(hex: 0x2F1B12)
                : Color(hex: 0x231E18)
            detail = outline.opacity(0.9)
            dropShadow = Color.black.opacity(0.28)
        } else {
            fillTop = Color(.sRGB,
                            red: min(1, Double(r) + 0.09),
                            green: min(1, Double(g) + 0.08),
                            blue: min(1, Double(b) + 0.08))
            fillBottom = Color(.sRGB,
                               red: max(0, Double(r) - 0.05),
                               green: max(0, Double(g) - 0.05),
                               blue: max(0, Double(b) - 0.05))
            outline = Color(hex: 0x110F0D)
            detail = theme == .boxwood
                ? Color(hex: 0xF0D9B0, opacity: 0.88)
                : Color(hex: 0xEFE7D5, opacity: 0.88)
            dropShadow = Color.black.opacity(0.32)
        }
    }
}
