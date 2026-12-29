import SwiftUI
import UIKit
import AppCore
import ChessCore

/// Dedicated high-contrast 2D top-down chess board driven by the same BoardSnapshot as
/// ChessBoard3DView. Uses crisp Staunton vector silhouettes, exact 1:1 grid tap mapping,
/// and smooth piece-slide animations.
struct ChessBoard2DView: View {
    /// Deal-in order: back ranks first, then pawns, files left to right (16 ms apart, ≈0.5 s).
    static func dealDelay(_ piece: Piece, at square: Square) -> Double {
        let order = (piece.kind == .pawn ? 16 : 0) + (piece.color == .white ? 0 : 8) + (square.index & 7)
        return Double(order) * 0.016
    }

    let snapshot: BoardSnapshot
    let onTap: (Square) -> Void
    var onReady: (() -> Void)? = nil
    /// See `ChessBoard3DView.revealed`: unrevealed at first appear → pieces deal in on reveal.
    var revealed: Bool = true
    /// A restored match shows its pieces where they stand.
    var dealsIn: Bool = true
    var onSettled: (() -> Void)? = nil
    /// Step `i` of `batch` just landed (sounds and haptics fire here). 2D steps move one after the other.
    var onLanded: ((MoveAnimationBatch, Int) -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var checkMarks = CheckMarks()
    /// Pieces are held above the board until the deal-in runs.
    @State private var dealHidden = false
    @State private var dealArmed = false
    @State private var flashingSquares: Set<Int> = []
    @State private var lastBatchSequence: Int = -1
    /// Two-step batches (Twin Step) release one step at a time.
    @State private var stepSequence = -1
    @State private var stepsReleased = 0
    /// The batch still in the air, and the pieces drawn right now.
    @State private var flyingSequence: Int?
    @State private var shownIDs: Set<PieceID> = []
    @State private var flashTasks: [Int: Task<Void, Never>] = [:]
    @State private var landingEpoch = 0

    // Phase 7c motion: selected piece lifts, landing pops, a rejected tap shakes the piece.
    @State private var travelling = false
    /// The step on show as a preview; it must not play again when its turn commits.
    @State private var shownPreview: StepEvent?
    @State private var shakeSquare: Square?
    @State private var shakeOffset: CGFloat = 0
    @State private var lastSelected: Square?
    @State private var lastRejectSequence = 0

    private static let redTint = Color(red: 0.78, green: 0.19, blue: 0.16)
    private static let goldTint = Color(red: 0.83, green: 0.65, blue: 0.22)
    private static let lastMoveTint = Color(red: 0.86, green: 0.63, blue: 0.15)
    private static let sageTint = Color(red: 0.30, green: 0.50, blue: 0.34)
    private static let tealTint = Color(red: 0.18, green: 0.62, blue: 0.60)
    private static let voidTint = Color(red: 0.08, green: 0.08, blue: 0.09)

    private struct PlacedPiece: Identifiable, Equatable {
        let id: PieceID
        let piece: Piece
        let square: Square
        let isLastMoveTo: Bool
        var badge: CardMark? = nil
    }

    var body: some View {
        let boardStyle = BoardThemeStyle.forTheme(snapshot.boardTheme)
        let hintsByTo = buildHintsByTo()
        let placedPieces = buildPlacedPieces()
        let placedIDs = Set(placedPieces.map(\.id))

        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(uiColor: boardStyle.frameColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.16), .clear, Color.black.opacity(0.14)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.32), lineWidth: 1)
                )
                .shadow(color: Palette.shadow.opacity(0.24), radius: 14, y: 6)

            GeometryReader { geo in
                let boardSide = min(geo.size.width, geo.size.height)
                let sqSide = boardSide / 8.0

                ZStack(alignment: .topLeading) {
                    // Layer 1: 8×8 squares, tile overlays, coordinates, and status halos.
                    VStack(spacing: 0) {
                        ForEach(0..<8, id: \.self) { row in
                            HStack(spacing: 0) {
                                ForEach(0..<8, id: \.self) { col in
                                    let sq = square(atCol: col, row: row)
                                    let sqView = snapshot.drawn[sq.index]
                                    squareCell(
                                        sqView: sqView,
                                        col: col,
                                        row: row,
                                        sqSide: sqSide,
                                        boardStyle: boardStyle
                                    )
                                    .frame(width: sqSide, height: sqSide)
                                }
                            }
                        }
                    }

                    // Vine and coil of a King in check: above the squares, under the pieces.
                    ForEach(standingMarks, id: \.view) { mark in
                        CheckMark2D(view: mark.view, viewer: snapshot.viewer, hidesCoil: mark.isMate && snapshot.finish != nil && !reduceMotion, side: sqSide)
                            .transition(.opacity)
                    }

                    // The losing king lies above the squares but under the piece that took it.
                    if let finish = snapshot.finish, !reduceMotion {
                        FallenKing2D(fall: finish, viewer: snapshot.viewer, theme: snapshot.pieceTheme, side: sqSide,
                                     delay: 0.2 * pace + 0.06 * Double(FinishSequence.impactStep(snapshot.batch.events)))
                            .id(snapshot.matchID)
                            .allowsHitTesting(false)
                    }

                    // Layer 2: Animated 2D Staunton pieces keyed by stable PieceID.
                    ZStack(alignment: .topLeading) {
                        ForEach(placedPieces) { item in
                            let pos = gridPosition(for: item.square)
                            ChessPiece2DView(
                                kind: item.piece.kind,
                                color: item.piece.color,
                                pieceTheme: snapshot.pieceTheme
                            )
                            .frame(width: sqSide * 0.90, height: sqSide * 0.90)
                            .overlay(alignment: .topTrailing) {
                                if let badge = item.badge { CardMarkView(mark: badge, side: sqSide * 0.36) }
                            }
                            .scaleEffect(pieceScale(item))
                            .shadow(color: .black.opacity(liftShadow(item) ? 0.35 : 0), radius: 6, y: 5)
                            .offset(x: item.square == shakeSquare ? shakeOffset : 0,
                                    y: item.square == snapshot.selected && !reduceMotion ? -sqSide * 0.08 : 0)
                            .animation(.spring(response: 0.22, dampingFraction: 0.6), value: snapshot.selected)
                            .position(
                                x: (CGFloat(pos.col) + 0.5) * sqSide,
                                y: (CGFloat(pos.row) + 0.5) * sqSide
                            )
                            .offset(y: dealHidden ? -40 : 0)
                            .opacity(dealHidden ? 0 : 1)
                            .animation(Motion.settle.delay(Self.dealDelay(item.piece, at: item.square)), value: dealHidden)
                            .zIndex(item.isLastMoveTo ? 1 : 0)
                            .transition(snapshot.setsPosition ? .identity : .asymmetric(
                                insertion: .scale(scale: 0.25).combined(with: .opacity),
                                removal: removal(of: item.piece)
                            ))
                        }
                    }
                    .frame(width: boardSide, height: boardSide)
                    .animation(snapshot.setsPosition ? nil : .easeInOut(duration: 0.22 * pace), value: placedPieces)
                    .transaction { if snapshot.setsPosition { $0.animation = nil; $0.disablesAnimations = true } }
                    .allowsHitTesting(false)

                    ForEach(standingMarks, id: \.view) { mark in
                        CheckRoses2D(mark: mark, viewer: snapshot.viewer, side: sqSide,
                                     fallsTo: snapshot.finish.flatMap { reduceMotion ? nil : CGFloat(snapshot.viewer == .white ? $0.sideStep : -$0.sideStep) })
                            .transition(.opacity)
                    }

                    ForEach(snapshot.swapMarks, id: \.index) { square in
                        let pos = gridPosition(for: square)
                        CardMarkView(mark: .swap(partner: snapshot.swapChosen), side: sqSide)
                            .position(x: (CGFloat(pos.col) + 0.5) * sqSide, y: (CGFloat(pos.row) + 0.5) * sqSide)
                    }
                    .allowsHitTesting(false)

                    // Layer 3: Legal move dots & capture rings rendered cleanly above pieces.
                    if snapshot.showLegalMoves {
                        ForEach(hintsByTo.keys.sorted(), id: \.index) { targetSquare in
                            if let squareHints = hintsByTo[targetSquare],
                               snapshot.drawn[targetSquare.index].tile.kind != .void {
                                let pos = gridPosition(for: targetSquare)
                                let isCapture = squareHints.contains(where: \.isCapture)
                                let isAugment = squareHints.contains(where: { $0.origin.augmentID != nil })

                                let isOccupied = snapshot.drawn[targetSquare.index].piece != nil

                                moveHintMarker(isCapture: isCapture, isAugment: isAugment,
                                               isOccupied: isOccupied, sqSide: sqSide)
                                    .position(
                                        x: (CGFloat(pos.col) + 0.5) * sqSide,
                                        y: (CGFloat(pos.row) + 0.5) * sqSide
                                    )
                            }
                        }
                        .allowsHitTesting(false)
                    }
                }
                .frame(width: boardSide, height: boardSide)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color(uiColor: boardStyle.trimGold), lineWidth: 1.5)
                )
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture()
                        .onEnded { value in
                            guard !snapshot.inputLocked, sqSide > 0 else { return }
                            let col = min(7, max(0, Int(floor(value.location.x / sqSide))))
                            let row = min(7, max(0, Int(floor(value.location.y / sqSide))))
                            onTap(square(atCol: col, row: row))
                        }
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Chess board")
                .accessibilityValue(snapshot.spokenBoard)
                .accessibilityIdentifier("board2D")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(7)
        }
        .modifier(BoardCamera2D(snapshot: snapshot))
        .aspectRatio(1, contentMode: .fit)
        .onAppear {
            lastBatchSequence = snapshot.batch.sequence
            // A board mounted mid-match shows every step where it ended.
            stepSequence = snapshot.batch.sequence
            stepsReleased = snapshot.batch.events.count
            markChecks()
            checkMarks.settled(at: now)
            if !revealed && dealsIn && !reduceMotion {
                dealArmed = true
                dealHidden = true
                onReady?()
            } else {
                onReady?()
                onSettled?()
            }
        }
        .onChange(of: revealed) { _, value in
            guard value else {
                // Rematch: the intro cover is back up; hold the new pieces for another deal-in.
                if !reduceMotion {
                    dealArmed = true
                    dealHidden = true
                }
                return
            }
            guard dealArmed else {
                onSettled?()
                return
            }
            dealArmed = false
            dealHidden = false
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(850))
                onSettled?()
            }
        }
        .onDisappear {
            for task in flashTasks.values { task.cancel() }
            flashTasks.removeAll()
            flashingSquares.removeAll()
        }
        .onChange(of: snapshot.projection.checks) { _, _ in markChecks() }
        .onChange(of: snapshot.preview, initial: true) { _, step in
            // Kept while a new batch is waiting for `handleBatchEvents`.
            if step != nil || snapshot.batch.sequence == lastBatchSequence { shownPreview = step }
        }
        .onChange(of: snapshot.batch.sequence) { _, seq in
            guard seq != lastBatchSequence else { return }
            lastBatchSequence = seq
            markChecks()
            if snapshot.setsPosition {
                setPositionNow(seq)
            } else {
                handleBatchEvents(snapshot.batch)
            }
        }
        .onChange(of: placedIDs, initial: true) { _, ids in shownIDs = ids }
        .onChange(of: snapshot.rejectSequence) { old, new in
            guard new > old, let square = lastSelected, !reduceMotion else { return }
            shakeNope(square)
        }
        .onChange(of: snapshot.selected, initial: true) { _, selected in
            if selected != nil { lastSelected = selected }
        }
    }

    /// The match-ending move plays at half speed.
    private var pace: Double { snapshot.finish != nil && !reduceMotion ? FinishSequence.slowMotion : 1 }

    /// Taken pieces are knocked out; a taken king is replaced by `FallenKing2D` in the same frame.
    private func removal(of piece: Piece) -> AnyTransition {
        if reduceMotion { return .opacity }
        if piece.kind == .king { return .identity }
        return .modifier(active: KnockOut(on: true), identity: KnockOut(on: false))
    }

    private func liftShadow(_ item: PlacedPiece) -> Bool {
        guard !reduceMotion else { return false }
        return item.square == snapshot.selected || (item.isLastMoveTo && travelling)
    }

    private func pieceScale(_ item: PlacedPiece) -> CGFloat {
        guard !reduceMotion else { return 1 }
        if item.square == snapshot.selected { return 1.08 }
        if item.isLastMoveTo && travelling { return 1.15 }
        return 1
    }

    private func shakeNope(_ square: Square) {
        shakeSquare = square
        Task { @MainActor in
            for dx: CGFloat in [5, -5, 4, -4, 2, 0] {
                withAnimation(.linear(duration: 0.03)) { shakeOffset = dx }
                try? await Task.sleep(for: .milliseconds(30))
            }
            shakeSquare = nil
        }
    }

    // MARK: - Square Cell

    @ViewBuilder
    private func squareCell(
        sqView: SquareView,
        col: Int,
        row: Int,
        sqSide: CGFloat,
        boardStyle: BoardThemeStyle
    ) -> some View {
        let sq = sqView.square
        let isLight = (sq.file + sq.rank) % 2 == 1
        let isVoid = sqView.tile.kind == .void
        let baseColor = isVoid
            ? Self.voidTint.opacity(0.88)
            : Color(uiColor: isLight ? boardStyle.lightSquare : boardStyle.darkSquare)
        let coordColor = Color(uiColor: isLight ? boardStyle.darkSquare : boardStyle.lightSquare)

        let isLastMove = sqView.overlays.contains(.lastMoveFrom) || sqView.overlays.contains(.lastMoveTo)
        let isFlashing = flashingSquares.contains(sq.index)
        let isSelected = snapshot.selected == sq || snapshot.stagedOrigin == sq
        let isPendingTo = snapshot.pendingTo == sq || snapshot.stagedLanding == sq
        let hasHalo = !isVoid && sqView.hasRing

        ZStack {
            baseColor

            if !isVoid {
                if sqView.isCracked { CardMarkView(mark: .crack, side: sqSide) }

                if isFlashing {
                    Self.goldTint.opacity(0.75)
                } else if isSelected {
                    Self.goldTint.opacity(0.46)
                        .overlay(Rectangle().strokeBorder(Self.goldTint.opacity(0.85), lineWidth: 2))
                } else if isPendingTo {
                    Self.goldTint.opacity(0.60)
                        .overlay(Rectangle().strokeBorder(Self.goldTint.opacity(0.95), lineWidth: 2))
                } else if isLastMove {
                    Self.lastMoveTint.opacity(0.40)
                } else if sqView.tile.kind == .sanctuary {
                    Self.tealTint.opacity(0.32)
                } else if sqView.tile.kind == .ghost {
                    Color.white.opacity(0.28)
                }

                if hasHalo {
                    Circle()
                        .strokeBorder(Self.goldTint.opacity(0.78), lineWidth: max(2.0, sqSide * 0.06))
                        .frame(width: sqSide * 0.84, height: sqSide * 0.84)
                }
            }

            if snapshot.showCoordinates && !isVoid {
                let fontSize = max(8.5, min(11.0, sqSide * 0.22))
                if col == 0 {
                    Text("\(sq.rank + 1)")
                        .font(.system(size: fontSize, weight: .bold))
                        .foregroundStyle(coordColor.opacity(0.92))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(.top, 2)
                        .padding(.leading, 3)
                }
                if row == 7 {
                    let fileChar = String(Character(UnicodeScalar(97 + sq.file)!))
                    Text(fileChar)
                        .font(.system(size: fontSize, weight: .bold))
                        .foregroundStyle(coordColor.opacity(0.92))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(.bottom, 1.5)
                        .padding(.trailing, 3)
                }
            }
        }
    }

    // MARK: - Move Hints

    @ViewBuilder
    private func moveHintMarker(isCapture: Bool, isAugment: Bool, isOccupied: Bool, sqSide: CGFloat) -> some View {
        if isCapture {
            Circle()
                .strokeBorder(Self.redTint.opacity(0.80), lineWidth: max(3.0, sqSide * 0.09))
                .frame(width: sqSide * 0.88, height: sqSide * 0.88)
        } else {
            let dotColor = isAugment ? Self.goldTint : Self.sageTint
            ZStack {
                Circle()
                    .fill(dotColor.opacity(isAugment ? 0.78 : 0.62))
                    .overlay(
                        Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
                    )
                    .frame(width: sqSide * 0.30, height: sqSide * 0.30)
                // Around a standing piece (quick castle, the square a first Pawn is leaving).
                if isOccupied {
                    Circle()
                        .strokeBorder(dotColor.opacity(0.95),
                                      style: StrokeStyle(lineWidth: max(2.0, sqSide * 0.07),
                                                         dash: [sqSide * 0.16, sqSide * 0.08]))
                        .frame(width: sqSide * 0.92, height: sqSide * 0.92)
                }
            }
        }
    }

    // MARK: - Coordinate & Data Mapping

    private func square(atCol col: Int, row: Int) -> Square {
        let file = snapshot.viewer == .white ? col : (7 - col)
        let rank = snapshot.viewer == .white ? (7 - row) : row
        return Square(index: rank * 8 + file)
    }

    private func gridPosition(for square: Square) -> (col: Int, row: Int) {
        let col = snapshot.viewer == .white ? square.file : (7 - square.file)
        let row = snapshot.viewer == .white ? (7 - square.rank) : square.rank
        return (col, row)
    }

    private func buildHintsByTo() -> [Square: [MoveHint]] {
        guard snapshot.showLegalMoves else { return [:] }
        var grouped: [Square: [MoveHint]] = [:]
        for hint in snapshot.hints {
            grouped[hint.to, default: []].append(hint)
        }
        return grouped
    }

    /// Before `onAppear` everything is where it ended; a new batch starts with its first step only.
    private var releasedSteps: Int {
        let batch = snapshot.batch
        if lastBatchSequence == -1 { return batch.events.count }
        return batch.sequence == stepSequence ? stepsReleased : min(1, batch.events.count)
    }

    private func buildPlacedPieces() -> [PlacedPiece] {
        let batch = snapshot.batch
        let held = batch.events.dropFirst(releasedSteps)
        var starts: [PieceID: Square] = [:]
        for event in held { starts[event.pieceID] = event.move.from }
        // A piece that arrives with a move (Reinforcements) waits for that move to land.
        let isPending = lastBatchSequence != -1 && batch.sequence != lastBatchSequence && !batch.events.isEmpty
        let holdsArrivals = isPending || flyingSequence == batch.sequence

        var placed = snapshot.drawn
            .compactMap { sqView -> PlacedPiece? in
                guard sqView.tile.kind != .void, let piece = sqView.piece else { return nil }
                // Drawn by `FallenKing2D` instead.
                if !reduceMotion, piece.id == snapshot.finish?.king.id { return nil }
                if holdsArrivals, !shownIDs.contains(piece.id) { return nil }
                return PlacedPiece(
                    id: piece.id,
                    piece: piece,
                    square: starts[piece.id] ?? sqView.square,
                    isLastMoveTo: sqView.overlays.contains(.lastMoveTo),
                    badge: sqView.cardBadge
                )
            }
        // A piece that a later step captures stays until that step starts.
        for event in held where !event.shieldAbsorbed {
            if let victim = event.captured {
                placed.append(PlacedPiece(id: victim.id, piece: victim,
                                          square: event.capturedOn ?? event.move.to, isLastMoveTo: false))
            }
        }
        return placed.sorted { $0.id < $1.id }
    }

    // MARK: - Feedback

    private var now: Double { Date().timeIntervalSinceReferenceDate }

    /// None while a first step is only drawn: the check may not be there any more.
    private var standingMarks: [CheckMark] { snapshot.preview == nil ? checkMarks.shown.filter { $0.ends == nil } : [] }

    private func markChecks() {
        withAnimation(.easeInOut(duration: 0.25)) {
            checkMarks.update(match: snapshot.matchID, batch: snapshot.batch, checks: snapshot.projection.checks,
                              outcome: snapshot.projection.outcome?.reason, at: now)
        }
    }

    private func land(_ batch: MoveAnimationBatch, _ step: Int) {
        withAnimation(.easeInOut(duration: 0.25)) { _ = checkMarks.landed(step: step, at: now) }
        onLanded?(batch, step)
    }

    private func setPositionNow(_ seq: Int) {
        landingEpoch += 1
        checkMarks.settled(at: now)
        for task in flashTasks.values { task.cancel() }
        flashTasks.removeAll()
        var noAnimation = Transaction()
        noAnimation.disablesAnimations = true
        withTransaction(noAnimation) {
            flashingSquares.removeAll()
            stepSequence = seq
            stepsReleased = snapshot.batch.events.count
            flyingSequence = nil
            travelling = false
            shownPreview = nil
        }
    }

    private func handleBatchEvents(_ batch: MoveAnimationBatch) {
        stepSequence = batch.sequence
        stepsReleased = min(1, batch.events.count)
        flyingSequence = batch.events.isEmpty ? nil : batch.sequence
        let firstShown = shownPreview != nil && shownPreview?.move == batch.events.first?.move
        shownPreview = nil
        guard !batch.events.isEmpty else { return }
        for event in batch.events where event.shieldAbsorbed {
            flashShield(at: event.move.to.index)
        }
        if !reduceMotion, !(firstShown && batch.events.count == 1) {
            withAnimation(Motion.pop) { travelling = true }
        }
        let pace = self.pace
        let epoch = landingEpoch
        Task { @MainActor in
            // Pieces glide for 0.22 s, grown and shadowed; they drop back to size as feedback fires.
            // A second step starts once the first has landed.
            for index in batch.events.indices {
                if index == 0, firstShown {
                    if epoch == landingEpoch { land(batch, index) }
                    continue
                }
                if index > 0 {
                    guard stepSequence == batch.sequence else { return }
                    stepsReleased = index + 1
                    if !reduceMotion { withAnimation(Motion.pop) { travelling = true } }
                }
                try? await Task.sleep(for: .seconds(0.2 * pace))
                withAnimation(.spring(response: 0.16, dampingFraction: 0.5)) { travelling = false }
                if epoch == landingEpoch { land(batch, index) }
            }
            if flyingSequence == batch.sequence { flyingSequence = nil }
        }
    }

    private func flashShield(at index: Int) {
        flashTasks[index]?.cancel()
        flashingSquares.insert(index)
        flashTasks[index] = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            flashingSquares.remove(index)
            flashTasks.removeValue(forKey: index)
        }
    }
}

/// 2D capture: the taken piece is knocked aside, tips and fades.
private struct KnockOut: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(on ? 40 : 0))
            .scaleEffect(on ? 0.45 : 1)
            .offset(x: on ? 12 : 0, y: on ? 16 : 0)
            .opacity(on ? 0 : 1)
    }
}
