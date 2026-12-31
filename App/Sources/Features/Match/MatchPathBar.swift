import SwiftUI
import AppCore
import ChessCore

/// The match as a path: what was played and drafted on the left, blank turns and the next augment
/// ahead on the right. It moves along by itself; a tap opens the full list of moves.
struct MatchPathBar: View {
    let controller: MatchController
    /// Beside the menu button of a short phone. The blank turns are narrower there, so that the running
    /// turn and the next augment are both in view.
    let isNarrow: Bool
    let onOpen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let path = controller.path
        let lastMove = controller.moves.last?.id
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(path.stops) { stop in
                            section(stop, lastMove: lastMove).id(stop.id)
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onOpen)
                    .motion(Motion.settle, reduceMotion: reduceMotion, value: path)
                }
                .onAppear { follow(path, proxy) }
                .onChange(of: path) { _, path in
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) { follow(path, proxy) }
                }
            }
            Button(action: onOpen) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.sage700)
                    .frame(width: 34)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("All moves")
            .accessibilityValue(controller.moves.last.map { "Last move: \($0.text.spoken)" } ?? "No moves yet")
            .accessibilityIdentifier("matchPathOpen")
            .accessibilityShowsLargeContentViewer { Label("All moves", systemImage: "list.bullet") }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .background(HUDGlass(radius: 14))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("matchPath")
    }

    /// The next augment stands at the right end, so as much of the past as fits is in view with it.
    private func follow(_ path: MatchPath, _ proxy: ScrollViewProxy) {
        guard let lookout = path.lookout else { return }
        proxy.scrollTo(lookout, anchor: .trailing)
    }

    @ViewBuilder
    private func section(_ stop: PathStop, lastMove: Int?) -> some View {
        switch stop.kind {
        case .turn(let number, let white, let black):
            // VoiceOver has the button beside it, which names the last move and opens the list.
            PathTurn(number: number, white: white, black: black, progress: stop.progress, lastMove: lastMove,
                     blank: isNarrow && stop.progress == .ahead ? 15 : 20)
                .accessibilityHidden(true)
        case .draft(let tier, let picks, let turnsLeft):
            PathDraft(tier: tier, picks: picks, turnsLeft: turnsLeft, progress: stop.progress, isNarrow: isNarrow)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(stop.progress == .done ? "\(PathCopy.title(tier)) chosen" : PathCopy.spoken(tier, turnsLeft))
                .accessibilityIdentifier("path-\(stop.id)")
        }
    }
}

/// The line along the foot of a section: green where the match has been, blank where it has not.
private struct PathRail: View {
    let progress: PathProgress

    var body: some View {
        Rectangle()
            .fill(progress == .ahead ? Palette.ink2.opacity(0.16) : progress == .current ? Palette.goldLight : Palette.sage500)
            .frame(height: 3)
    }
}

/// A turn: White's move over Black's, or a blank with its number while it is still ahead.
private struct PathTurn: View {
    let number: Int
    let white: [LiveMove]
    let black: [LiveMove]
    let progress: PathProgress
    let lastMove: Int?
    let blank: CGFloat

    private var isBlank: Bool { white.isEmpty && black.isEmpty }

    var body: some View {
        Group {
            if isBlank {
                Text("\(number)")
                    .font(.system(size: 11, weight: progress == .current ? .bold : .medium).monospacedDigit())
                    .foregroundStyle(progress == .current ? Palette.sage700 : Palette.ink2.opacity(0.55))
                    .frame(width: blank)
            } else {
                HStack(spacing: 3) {
                    Text("\(number)")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(Palette.ink2)
                    VStack(alignment: .leading, spacing: 0) {
                        line(white)
                        line(black)
                    }
                }
                .padding(.horizontal, 5)
            }
        }
        .frame(maxHeight: .infinity)
        .padding(.bottom, 3)
        .background(progress == .current ? Palette.goldTint.opacity(0.9) : .clear)
        .overlay(alignment: .bottom) { PathRail(progress: progress) }
        .overlay(alignment: .trailing) {
            Rectangle().fill(Palette.ink2.opacity(0.12)).frame(width: 1).padding(.vertical, 7)
        }
    }

    /// Always as high as a move, so that White's does not jump when Black answers.
    private func line(_ moves: [LiveMove]) -> some View {
        HStack(spacing: 2) {
            if moves.isEmpty { Text(" ") }
            ForEach(moves) { move in
                HStack(spacing: 2) {
                    Text(move.text.text)
                        .fontWeight(move.id == lastMove ? .bold : .medium)
                    ForEach(move.text.cards, id: \.self) { id in
                        if let info = AugmentLibrary.info(id) { AugmentArt(info: info).frame(width: 13, height: 13) }
                    }
                }
                .padding(.horizontal, 3)
                .background {
                    if move.id == lastMove { RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(hex: 0xCFE0CF)) }
                }
            }
        }
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .fixedSize()
        .frame(height: 16)
    }
}

/// A draft on the way: the two cards once they are chosen, before that the kind and how far it is.
private struct PathDraft: View {
    let tier: AugmentTier?
    let picks: [AugmentID]
    let turnsLeft: Int
    let progress: PathProgress
    let isNarrow: Bool

    var body: some View {
        Group {
            if progress == .done {
                // White's over Black's, like the moves. Both players may draft the same card.
                VStack(spacing: 1) {
                    ForEach(Array(picks.enumerated()), id: \.offset) { _, id in
                        if let info = AugmentLibrary.info(id) { AugmentArt(info: info).frame(width: 17, height: 17) }
                    }
                    if picks.isEmpty { Image(systemName: "sparkles").font(.system(size: 13, weight: .semibold)) }
                }
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 3) {
                        if !isNarrow { Image(systemName: "sparkles").font(.system(size: 9.5, weight: .bold)) }
                        Text(PathCopy.title(tier)).font(.system(size: 11.5, weight: .bold))
                    }
                    Text(PathCopy.countdown(turnsLeft))
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .opacity(0.85)
                        .contentTransition(.numericText(countsDown: true))
                }
                .lineLimit(1)
                .fixedSize()
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, isNarrow ? 5 : 7)
        .frame(maxHeight: .infinity)
        .padding(.bottom, 3)
        .background(ground)
        .overlay(alignment: .bottom) { PathRail(progress: progress) }
        .overlay {
            // The last turn before it: the section lights up.
            if progress != .done, turnsLeft <= 1 { Rectangle().strokeBorder(Palette.gold, lineWidth: 1.5) }
        }
    }

    private var ink: Color {
        switch tier {
        case .gold: Palette.goldInk
        case .prismatic: Color(hex: 0x5E5B7A)
        case .silver, nil: Color(hex: 0x4C525A)
        }
    }

    private var ground: LinearGradient {
        switch tier {
        case .gold:
            LinearGradient(colors: [Color(hex: 0xFBEBC0), Palette.goldPale], startPoint: .top, endPoint: .bottom)
        case .prismatic:
            LinearGradient(colors: [Color(hex: 0xF7C9E2), Color(hex: 0xC9CFF7), Color(hex: 0xBDEBDD), Color(hex: 0xF8E6B8)],
                           startPoint: .leading, endPoint: .trailing)
        case .silver, nil:
            LinearGradient(colors: [Color(hex: 0xF3F5F7), Color(hex: 0xD3D8DE)], startPoint: .top, endPoint: .bottom)
        }
    }
}
