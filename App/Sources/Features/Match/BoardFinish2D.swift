import SwiftUI
import AppCore
import ChessCore

/// The losing king on the 2D board: stands until the final move lands, then tips over and stays down.
struct FallenKing2D: View {
    let fall: KingFall
    let viewer: PlayerColor
    let theme: PieceTheme
    let side: CGFloat
    /// Seconds until the final move lands.
    let delay: Double

    @State private var degrees: Double = 0
    @State private var slide: CGFloat = 0

    private var column: Int { viewer == .white ? fall.square.file : 7 - fall.square.file }
    private var row: Int { viewer == .white ? 7 - fall.square.rank : fall.square.rank }

    /// Screen side it falls to; a fall along the file goes towards the middle of the board.
    private var direction: Double {
        guard fall.fileStep != 0 else { return column < 4 ? 1 : -1 }
        return Double(viewer == .white ? fall.fileStep : -fall.fileStep)
    }

    var body: some View {
        ChessPiece2DView(kind: fall.king.kind, color: fall.king.color, pieceTheme: theme)
            .frame(width: side * 0.9, height: side * 0.9)
            .rotationEffect(.degrees(degrees * direction), anchor: .bottom)
            .offset(x: slide * CGFloat(direction))
            .position(x: (CGFloat(column) + 0.5) * side, y: (CGFloat(row) + 0.5) * side)
            .task { await topple() }
    }

    @MainActor
    private func topple() async {
        try? await Task.sleep(for: .seconds(delay))
        for (index, frame) in KingFall.keyframes.enumerated() {
            guard !Task.isCancelled else { return }
            let animation: Animation = index == 1 ? .easeOut(duration: frame.duration) : .easeIn(duration: frame.duration)
            withAnimation(animation) {
                degrees = frame.degrees
                slide = side * 0.3
            }
            try? await Task.sleep(for: .seconds(frame.duration))
        }
    }
}

/// The 2D board's camera: leans 1.5% towards a checked king, closes in on a losing one.
struct BoardCamera2D: ViewModifier {
    let snapshot: BoardSnapshot

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 1
    @State private var focus = UnitPoint.center

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale, anchor: focus)
            .task(id: snapshot.batch.sequence) { await nudge() }
            .onChange(of: snapshot.finish) { _, finish in
                guard let finish, !reduceMotion else {
                    scale = 1
                    return
                }
                focus = anchor(finish.square)
                withAnimation(.easeInOut(duration: FinishSequence.dollyDuration)) { scale = 1.12 }
            }
    }

    private func anchor(_ square: Square) -> UnitPoint {
        let white = snapshot.viewer == .white
        let column = white ? square.file : 7 - square.file
        let row = white ? 7 - square.rank : square.rank
        return UnitPoint(x: (Double(column) + 0.5) / 8, y: (Double(row) + 0.5) / 8)
    }

    @MainActor
    private func nudge() async {
        guard snapshot.batch.givesCheck, snapshot.finish == nil, !reduceMotion else { return }
        let threatened = snapshot.projection.squares.first { $0.overlays.contains(.kingCapturable) }
        guard let square = threatened?.square else { return }
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        focus = anchor(square)
        withAnimation(.easeInOut(duration: 0.25)) { scale = 1.015 }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 0.25)) { scale = 1 }
    }
}
