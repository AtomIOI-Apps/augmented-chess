import SwiftUI
import AppCore
import ChessCore

/// One move, with the cards that made it possible.
private struct MoveLabel: View {
    let move: LiveMove
    let size: CGFloat
    let isLast: Bool

    var body: some View {
        HStack(spacing: 3) {
            Text(move.text.text)
                .font(.system(size: size, weight: isLast ? .bold : .medium).monospacedDigit())
                .foregroundStyle(Palette.ink)
            ForEach(Array(move.text.cards.enumerated()), id: \.offset) { _, id in
                if let info = AugmentLibrary.info(id) { AugmentArt(info: info).frame(width: size + 4, height: size + 4) }
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .background {
            if isLast { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(hex: 0xD5E3D5)) }
        }
    }
}

/// Every move of the match so far, a turn in each row.
struct MoveListSheet: View {
    let controller: MatchController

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
            Color.clear.frame(width: 34, height: 1)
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
                    .frame(width: 34, alignment: .leading)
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
                MoveLabel(move: move, size: 16, isLast: move.id == last)
                    .minimumScaleFactor(0.7)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(move.text.spoken)
                    .accessibilityIdentifier("move-\(move.id)")
            }
        }
        .frame(maxWidth: .infinity)
    }
}
