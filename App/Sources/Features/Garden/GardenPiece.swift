import SwiftUI

/// Flat chess piece silhouettes for the garden table, in a 200-wide box with the foot at y = 262.
enum GardenPiece {
    case pawn, rook, knight, bishop, queen, king

    static let backRank: [GardenPiece] = [.rook, .knight, .bishop, .queen, .king, .bishop, .knight, .rook]

    /// Overlapping outlines; stroke them all before filling them all.
    var parts: [Path] {
        switch self {
        case .pawn: Self.pawnParts
        case .rook: Self.rookParts
        case .knight: Self.knightParts
        case .bishop: Self.bishopParts
        case .queen: Self.queenParts
        case .king: Self.kingParts
        }
    }

    private static let pawnParts: [Path] = [
        lathe([[20, 118], [22, 125], [17, 140], [22, 185, 44, 215], [50, 240], [50, 262]]),
        circle(100, 92, 36),
    ]

    private static let rookParts: [Path] = [
        lathe([[44, 60], [44, 92], [32, 102], [30, 160, 42, 210], [50, 240], [50, 262]]),
        box(56, 38, 24, 30), box(88, 38, 24, 30), box(120, 38, 24, 30),
    ]

    private static let bishopParts: [Path] = {
        var mitre = Path()
        mitre.move(to: at(100, 28))
        mitre.addQuadCurve(to: at(122, 120), control: at(152, 86))
        mitre.addLine(to: at(78, 120))
        mitre.addQuadCurve(to: at(100, 28), control: at(48, 86))
        return [lathe([[20, 118], [24, 126], [16, 140], [20, 190, 42, 215], [50, 240], [50, 262]]), mitre]
    }()

    private static let kingParts: [Path] = [
        lathe([[36, 62], [24, 108], [30, 116], [18, 130], [22, 190, 44, 215], [50, 240], [50, 262]]),
        box(93, 14, 14, 50), box(80, 25, 40, 13),
    ]

    private static let queenParts: [Path] = {
        var parts = [lathe([[30, 70], [22, 108], [29, 116], [17, 130], [22, 190, 44, 215], [50, 240], [50, 262]])]
        for x in [72.0, 100, 128] {
            var point = Path()
            point.move(to: at(x - 14, 72))
            point.addLine(to: at(x, 34))
            point.addLine(to: at(x + 14, 72))
            point.closeSubpath()
            parts.append(point)
            parts.append(circle(x, 32, 8))
        }
        return parts
    }()

    private static let knightParts: [Path] = {
        var head = Path()
        head.move(to: at(62, 262))
        head.addLine(to: at(62, 240))
        head.addQuadCurve(to: at(82, 180), control: at(70, 205))
        head.addQuadCurve(to: at(86, 146), control: at(92, 158))
        head.addQuadCurve(to: at(50, 160), control: at(66, 152))
        head.addQuadCurve(to: at(32, 146), control: at(34, 162))
        head.addQuadCurve(to: at(58, 100), control: at(34, 128))
        head.addQuadCurve(to: at(86, 58), control: at(64, 74))
        head.addLine(to: at(90, 34))
        head.addLine(to: at(106, 52))
        head.addQuadCurve(to: at(154, 112), control: at(146, 62))
        head.addQuadCurve(to: at(146, 200), control: at(160, 160))
        head.addQuadCurve(to: at(150, 240), control: at(142, 226))
        head.addLine(to: at(150, 262))
        head.closeSubpath()
        return [head]
    }()

    private static func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

    private static func circle(_ x: Double, _ y: Double, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }

    private static func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Path {
        Path(CGRect(x: x, y: y, width: w, height: h))
    }

    /// A turned body. Each entry is the half width and height of the next point, or a curve
    /// (control, then end); the left side mirrors it with straight lines.
    private static func lathe(_ profile: [[Double]]) -> Path {
        var path = Path()
        path.move(to: at(100 + profile[0][0], profile[0][1]))
        for q in profile.dropFirst() {
            if q.count == 2 {
                path.addLine(to: at(100 + q[0], q[1]))
            } else {
                path.addQuadCurve(to: at(100 + q[2], q[3]), control: at(100 + q[0], q[1]))
            }
        }
        for q in profile.reversed() {
            path.addLine(to: at(100 - q[q.count - 2], q[q.count - 1]))
        }
        path.closeSubpath()
        return path
    }
}
