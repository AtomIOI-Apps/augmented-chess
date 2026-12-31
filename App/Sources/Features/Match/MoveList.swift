import SwiftUI
import AppCore
import ChessCore

/// The latest moves of a running match in one line; a tap opens all of them.
struct MoveStrip: View {
    let controller: MatchController
    let onOpen: () -> Void

    /// More than anyone scrolls back here; the full list has the rest.
    private static let shown = 40

    var body: some View {
        let moves = Array(controller.moves.suffix(Self.shown))
        HStack(spacing: 0) {
            if moves.isEmpty {
                Text("No moves yet")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.ink2)
                    .padding(.leading, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                line(moves)
            }
            Button(action: onOpen) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.sage700)
                    .frame(width: 38)
                    .frame(maxHeight: .infinity)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                    .padding(.vertical, -2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("All moves")
            .accessibilityValue(controller.moves.last.map { "Last move: \($0.text.spoken)" } ?? "No moves yet")
            .accessibilityIdentifier("moveStripOpen")
            .accessibilityShowsLargeContentViewer { Label("All moves", systemImage: "list.bullet") }
        }
        .background(HUDGlass(radius: 14))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("moveStrip")
    }

    private func line(_ moves: [LiveMove]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(Array(moves.enumerated()), id: \.element.id) { index, move in
                        HStack(spacing: 4) {
                            if let number = number(at: index, in: moves) {
                                Text(number).foregroundStyle(Palette.ink2)
                            }
                            MoveLabel(move: move, size: 13, isLast: index == moves.count - 1)
                        }
                        .id(move.id)
                    }
                }
                .font(.system(size: 13).monospacedDigit())
                .lineLimit(1)
                .padding(.leading, 12)
                .padding(.trailing, 4)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture(perform: onOpen)
            }
            .defaultScrollAnchor(.trailing, for: .initialOffset)
            .onChange(of: moves.last?.id) { _, last in
                guard let last else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last, anchor: .trailing) }
            }
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14, style: .continuous))
        // VoiceOver reads the button beside it, which names the last move.
        .accessibilityHidden(true)
    }

    private func number(at index: Int, in moves: [LiveMove]) -> String? {
        let move = moves[index]
        guard let mover = move.mover else { return nil }
        if mover == .black, index > 0, moves[index - 1].mover == .white, moves[index - 1].number == move.number { return nil }
        return mover == .white ? "\(move.number)." : "\(move.number)…"
    }
}

/// One move, or the cards of a draft.
private struct MoveLabel: View {
    let move: LiveMove
    let size: CGFloat
    let isLast: Bool

    var body: some View {
        HStack(spacing: 3) {
            if move.isDraft {
                Image(systemName: "sparkles").font(.system(size: size - 2, weight: .semibold)).foregroundStyle(Palette.goldInk)
            } else {
                Text(move.text.text)
                    .font(.system(size: size, weight: isLast ? .bold : .medium).monospacedDigit())
                    .foregroundStyle(Palette.ink)
            }
            // Both players may draft the same card.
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
