import SwiftUI
import AppCore
import ChessCore

/// A move in pictures: the piece, the square it went to, and what happened there.
struct MovePicture: View {
    let text: MoveText
    let mover: PlayerColor?
    let theme: PieceTheme
    let size: CGFloat
    let isLast: Bool

    init(text: MoveText, mover: PlayerColor?, theme: PieceTheme, size: CGFloat, isLast: Bool) {
        (self.text, self.mover, self.theme, self.size, self.isLast) = (text, mover, theme, size, isLast)
    }

    init(move: LiveMove, theme: PieceTheme, size: CGFloat, isLast: Bool) {
        self.init(text: move.text, mover: move.mover, theme: theme, size: size, isLast: isLast)
    }

    var body: some View {
        HStack(spacing: 2) {
            if text.steps.isEmpty {
                Text(text.plain)
            } else {
                ForEach(Array(text.steps.enumerated()), id: \.offset) { index, step in
                    if index > 0 { sign("arrow.right") }
                    picture(step)
                }
                if let call = text.call {
                    Text(call.word)
                        .font(.system(size: size * 0.8, weight: .bold))
                        .foregroundStyle(Palette.loss)
                }
            }
            ForEach(Array(text.cards.enumerated()), id: \.offset) { _, id in
                if let info = AugmentLibrary.info(id) { AugmentArt(info: info).frame(width: size + 1, height: size + 1) }
            }
        }
        .font(.system(size: size, weight: isLast ? .bold : .medium).monospacedDigit())
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .fixedSize()
    }

    @ViewBuilder
    private func picture(_ step: MoveStep) -> some View {
        piece(step.piece, mover)
        if step.isCastling {
            piece(.rook, mover)
            Text("castles")
        } else {
            if step.takes { sign("xmark") }
            Text(step.square)
            if step.isBlocked { sign("shield.fill") }
            if let promotion = step.promotion {
                sign("arrow.right")
                piece(promotion, mover)
            }
        }
    }

    private func piece(_ kind: PieceKind, _ color: PlayerColor?) -> some View {
        ChessPiece2DView(kind: kind, color: color ?? .white, pieceTheme: theme).frame(width: size + 4, height: size + 4)
    }

    private func sign(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: size * 0.6, weight: .bold)).foregroundStyle(Palette.ink2)
    }
}

/// A move in words, beside the piece that made it.
private struct MoveSentence: View {
    let move: LiveMove
    let theme: PieceTheme
    let isLast: Bool

    var body: some View {
        HStack(spacing: 5) {
            if let step = move.text.steps.first {
                ChessPiece2DView(kind: step.piece, color: move.mover ?? .white, pieceTheme: theme).frame(width: 24, height: 24)
            }
            Text(move.text.plain)
                .font(.system(size: 14, weight: isLast ? .bold : .medium).monospacedDigit())
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(move.text.cards.enumerated()), id: \.offset) { _, id in
                if let info = AugmentLibrary.info(id) { AugmentArt(info: info).frame(width: 20, height: 20) }
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
        .background {
            if isLast { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(hex: 0xD5E3D5)) }
        }
    }
}

/// Every move of the match so far, a turn in each row.
struct MoveListSheet: View {
    let controller: MatchController
    let theme: PieceTheme

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let moves = controller.moves
        let rows = LiveMoveRow.rows(moves)
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { row in
                            rowView(row, last: moves.last?.id)
                                .id(row.id)
                            Divider().overlay(Palette.divider)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 20)
                }
                .overlay {
                    if rows.isEmpty {
                        Text("No moves yet").font(.subheadline).foregroundStyle(Palette.ink2)
                    }
                }
                .safeAreaInset(edge: .top, spacing: 0) { players }
                .onAppear { if let last = rows.last?.id { proxy.scrollTo(last, anchor: .bottom) } }
                .onChange(of: moves.last?.id) { _, _ in
                    if let last = rows.last?.id { withAnimation { proxy.scrollTo(last, anchor: .bottom) } }
                }
            }
            .background(ParchmentBackground())
            .navigationTitle("Moves")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("movesDone")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.light)
        .accessibilityIdentifier("moveList")
    }

    private var players: some View {
        HStack(spacing: 8) {
            Color.clear.frame(width: 26, height: 1)
            ForEach(PlayerColor.allCases, id: \.self) { color in
                HStack(spacing: 6) {
                    Circle()
                        .fill(color == .white ? Color.white : Color(hex: 0x3A3633))
                        .overlay(Circle().strokeBorder(Palette.ink2, lineWidth: 1))
                        .frame(width: 12, height: 12)
                    Text(controller.playerName(for: color)).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(Palette.ink2)
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(Palette.goldTint)
    }

    @ViewBuilder
    private func rowView(_ row: LiveMoveRow, last: Int?) -> some View {
        if let draft = row.draft {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(Palette.goldInk).frame(width: 34)
                Text(draft.text.text)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.goldInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 8)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(draft.text.spoken)
        } else {
            HStack(spacing: 8) {
                Text("\(row.number).")
                    .font(.system(size: 15).monospacedDigit())
                    .foregroundStyle(Palette.ink2)
                    .frame(width: 26, alignment: .leading)
                cell(row.white, last: last)
                cell(row.black, last: last)
            }
            .frame(minHeight: 40)
        }
    }

    private func cell(_ move: LiveMove?, last: Int?) -> some View {
        ZStack(alignment: .leading) {
            Color.clear
            if let move {
                MoveSentence(move: move, theme: theme, isLast: move.id == last)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(move.text.spoken)
                    .accessibilityIdentifier("move-\(move.id)")
            }
        }
        .frame(maxWidth: .infinity)
    }
}
