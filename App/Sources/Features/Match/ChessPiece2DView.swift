import SwiftUI
import AppCore
import ChessCore

/// A flat chess piece in the colours of the piece theme, sharp at any size. The shapes are in `FlatPieceShapes`.
struct ChessPiece2DView: View {
    let kind: PieceKind
    let color: PlayerColor
    let pieceTheme: PieceTheme

    private static let grid: CGFloat = 45

    var body: some View {
        let style = PieceThemeStyle.forTheme(pieceTheme)
        let finish = color == .white ? style.white : style.black
        let layers = Self.layers(of: kind)

        Canvas { context, size in
            let side = min(size.width, size.height)
            guard side > 0 else { return }
            context.translateBy(x: (size.width - side) / 2, y: (size.height - side) / 2)
            context.scaleBy(x: side / Self.grid, y: side / Self.grid)

            // Clear of the file letters.
            context.translateBy(x: 0, y: -0.8)

            func stroke(_ width: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
            func shading(_ colors: [Color]) -> GraphicsContext.Shading {
                .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: 10, y: 8), endPoint: CGPoint(x: 36, y: 38))
            }
            let body = shading(finish.flatBody), trim = shading(finish.flatTrim), outline = GraphicsContext.Shading.color(finish.outline)
            let shapes = layers.filter { $0.role == .body || $0.role == .trim }

            // One silhouette first: only its rim stays in view, so no outline runs through the piece.
            var ground = context
            ground.translateBy(x: 0, y: 0.9)
            for layer in shapes {
                ground.stroke(layer.path, with: .color(.black.opacity(0.10)), style: stroke(2.6))
            }
            for layer in shapes {
                context.fill(layer.path, with: outline)
                context.stroke(layer.path, with: outline, style: stroke(2.5))
            }
            for layer in layers {
                switch layer.role {
                case .body:
                    context.fill(layer.path, with: body)
                case .trim:
                    context.fill(layer.path, with: trim)
                    context.stroke(layer.path, with: outline, style: stroke(0.9))
                case .line:
                    context.stroke(layer.path, with: .color(finish.detail), style: stroke(1.2))
                case .dent:
                    context.stroke(layer.path, with: outline, style: stroke(3.4))
                    context.stroke(layer.path, with: trim, style: stroke(1.6))
                case .eye:
                    context.fill(layer.path, with: .color(finish.eye))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private static var known: [PieceKind: [(role: FlatPieceShapes.Role, path: Path)]] = [:]

    private static func layers(of kind: PieceKind) -> [(role: FlatPieceShapes.Role, path: Path)] {
        if let layers = known[kind] { return layers }
        let layers = FlatPieceShapes.layers(kind).map { (role: $0.role, path: path($0.path)) }
        known[kind] = layers
        return layers
    }

    /// Reads the four commands `ci/pieces/flat.py` writes: M, L, C and Z, all absolute.
    private static func path(_ text: String) -> Path {
        var path = Path(), command: Character = "M", number = "", numbers: [CGFloat] = []
        func point(_ index: Int) -> CGPoint { CGPoint(x: numbers[index], y: numbers[index + 1]) }
        func endNumber() {
            if let value = Double(number) { numbers.append(CGFloat(value)) }
            number = ""
        }
        func endCommand() {
            endNumber()
            switch command {
            case "M" where numbers.count >= 2: path.move(to: point(0))
            case "L" where numbers.count >= 2: path.addLine(to: point(0))
            case "C" where numbers.count >= 6: path.addCurve(to: point(4), control1: point(0), control2: point(2))
            case "Z": path.closeSubpath()
            default: break
            }
            numbers.removeAll()
        }
        for (index, character) in text.enumerated() {
            if character.isLetter {
                if index > 0 { endCommand() }
                command = character
            } else if character == " " {
                endNumber()
            } else {
                number.append(character)
            }
        }
        endCommand()
        return path
    }
}
