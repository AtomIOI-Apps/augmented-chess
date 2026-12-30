import SwiftUI
import AppCore
import ChessCore

/// Plain grass green behind the 2D board: a little lighter behind the board, deeper at the edges.
struct FlatGround: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: 0x47653A), Color(hex: 0x3D5A32), Color(hex: 0x2B4326)],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [Color(hex: 0x96B264, opacity: 0.22), Color(hex: 0x96B264, opacity: 0)],
                center: UnitPoint(x: 0.5, y: 0.4),
                startRadius: 20,
                endRadius: 430
            )
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// The drawn garden under a 3D board that can be panned and zoomed.
struct MatchGarden: View {
    let framing: GardenSeat.Framing
    let look: BoardLookControl

    var body: some View {
        GardenStill(forMatch: true, framing: framing, look: look.look).equatable()
    }
}

/// Moves the drawn table with the 3D camera when it closes in on the losing king.
struct TableCloseUp: ViewModifier {
    let king: KingFall?
    /// Away from the seat neither camera closes in; both go home instead.
    let look: BoardLookControl
    let viewer: PlayerColor

    func body(content: Content) -> some View {
        let fall = look.isAway ? nil : king
        let motion: Animation? = fall == nil ? nil : .easeInOut(duration: FinishSequence.dollyDuration)
        content
            .modifier(CloseUpEffect(square: fall?.square, flipped: viewer == .black,
                                    fraction: fall == nil ? 0 : FinishSequence.dollyFraction))
            .animation(motion, value: fall)
    }
}

/// Worked out again for every frame, so the table keeps to the 3D board all the way.
private struct CloseUpEffect: GeometryEffect {
    let square: Square?
    let flipped: Bool
    var fraction: Double

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        var transform = ProjectionTransform()
        guard let square, fraction > 0 else { return transform }
        let at = GardenSeat.squareCentre(file: square.file, rank: square.rank, flipped: flipped)
        let move = GardenSeat.closeUp(boardX: at.x, boardZ: at.z, by: fraction, size: size)
        // Row vectors: (x, y, 1) times the matrix.
        transform.m21 = CGFloat(-move.x * move.slope)
        transform.m22 = CGFloat(1 - move.y * move.slope)
        transform.m23 = CGFloat(-move.slope)
        transform.m31 = CGFloat(-move.x * move.level)
        transform.m32 = CGFloat(-move.y * move.level)
        transform.m33 = CGFloat(1 - move.level)
        return transform
    }
}
