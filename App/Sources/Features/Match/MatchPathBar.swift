import SwiftUI
import AppCore
import ChessCore

/// The match as a walk along a rose hedge: a stone for each turn that was played and the cards drafted
/// on the way, Pawnie on the running turn, and ahead bare ground up to the arch of the next augment. It moves along by itself; a tap opens the full list of moves.
struct MatchPathBar: View {
    let controller: MatchController
    /// Beside the menu button of a short phone. The blank turns are narrower there, so that the running
    /// turn and the next augment are both in view.
    let isNarrow: Bool
    let onOpen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var walk

    var body: some View {
        let path = controller.path
        let lastMove = controller.moves.last?.id
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: isNarrow ? 1.5 : 2) {
                        ForEach(path.stops) { stop in
                            section(stop, lastMove: lastMove).id(stop.id)
                        }
                    }
                    .padding(.horizontal, isNarrow ? 2 : 4)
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
                    .frame(width: 26, height: 34)
                    .background(PathStone(number: 0, colors: PathStone.marble, rim: Palette.gold))
                    .padding(.horizontal, 5)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("All moves")
            .accessibilityValue(controller.moves.last.map { "Last move: \($0.text.spoken)" } ?? "No moves yet")
            .accessibilityIdentifier("matchPathOpen")
            .accessibilityShowsLargeContentViewer { Label("All moves", systemImage: "list.bullet") }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("matchPath")
        .background {
            // Drawn, because an image view that is wider than the bar would count as part of it.
            Canvas { context, size in
                let hedge = context.resolve(Image("path-hedge"))
                let width = size.height * hedge.size.width / max(1, hedge.size.height)
                context.draw(hedge, in: CGRect(x: 0, y: 0, width: max(width, size.width), height: size.height))
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Gradients.goldRim, lineWidth: 1.5)
                .allowsHitTesting(false)
        }
        .shadow(color: Palette.shadow.opacity(0.3), radius: 6, y: 3)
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
                     isNarrow: isNarrow, walk: walk)
                .accessibilityHidden(true)
        case .draft(let tier, let picks, let turnsLeft):
            PathDraft(tier: tier, picks: picks, turnsLeft: turnsLeft, progress: stop.progress, isNarrow: isNarrow)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(stop.progress == .done ? "\(PathCopy.title(tier)) chosen" : PathCopy.spoken(tier, turnsLeft))
                .accessibilityIdentifier("path-\(stop.id)")
        }
    }
}

/// A stepping stone. No two neighbours have the same corners.
private struct PathStone: View {
    static let marble = [Color(hex: 0xFFFDF5), Color(hex: 0xF0E3C0)]

    let number: Int
    let colors: [Color]
    let rim: Color

    var body: some View {
        let shape = Self.shape(number)
        shape
            .fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .top) { shape.stroke(Color.white.opacity(0.8), lineWidth: 1).padding(.horizontal, 1).mask(alignment: .top) { Rectangle().frame(height: 6) } }
            .overlay { shape.strokeBorder(rim, lineWidth: 1) }
            .compositingGroup()
            .shadow(color: Color(hex: 0x14210F, opacity: 0.55), radius: 1.5, y: 1.5)
    }

    static func shape(_ number: Int) -> UnevenRoundedRectangle {
        let r: [CGFloat] = [[10, 8, 11, 7], [8, 11, 8, 10], [11, 9, 7, 10]][number % 3]
        return UnevenRoundedRectangle(topLeadingRadius: r[0], bottomLeadingRadius: r[3], bottomTrailingRadius: r[2],
                                      topTrailingRadius: r[1], style: .continuous)
    }

    /// The stones do not lie in one line.
    static func drop(_ number: Int) -> CGFloat { [0, 1, -1][number % 3] }
}

/// A turn: White's move over Black's on a stone, or bare ground with its number while it is still ahead.
private struct PathTurn: View {
    let number: Int
    let white: [LiveMove]
    let black: [LiveMove]
    let progress: PathProgress
    let lastMove: Int?
    let isNarrow: Bool
    let walk: Namespace.ID

    private var isBlank: Bool { white.isEmpty && black.isEmpty }

    var body: some View {
        if progress == .current {
            HStack(spacing: 3) {
                VStack(spacing: 0) {
                    Image("pic-pawnie")
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: isNarrow ? 20 : 23, height: isNarrow ? 20 : 23)
                        .clipShape(Circle())
                        .overlay { Circle().strokeBorder(Palette.gold, lineWidth: 1) }
                        // Walks over to the next stone.
                        .matchedGeometryEffect(id: "pawnie", in: walk)
                    Text("\(number)")
                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(Palette.goldInk)
                        .frame(height: 11)
                }
                if !isBlank { lines }
            }
            .padding(.horizontal, 3)
            .frame(height: isNarrow ? 34 : 38)
            .background {
                PathStone(number: number, colors: [Color(hex: 0xFFF6D8), Palette.goldPale], rim: Palette.gold)
                    .shadow(color: Color(hex: 0xFFE69A, opacity: 0.75), radius: 5)
            }
            .padding(.horizontal, 2)
        } else if isBlank {
            Text("\(number)")
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color(hex: 0xF6F2DE, opacity: 0.9))
                .fixedSize()
                .frame(width: isNarrow ? 13.5 : 18, height: 26)
                .background {
                    PathStone.shape(number).fill(Color(hex: 0x223320, opacity: 0.5))
                        .overlay { PathStone.shape(number).strokeBorder(Color(hex: 0xF3EFD9, opacity: 0.16), lineWidth: 1) }
                }
                .offset(y: PathStone.drop(number))
        } else {
            HStack(spacing: 2) {
                Text("\(number)")
                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Palette.goldDeep)
                lines
            }
            .padding(.horizontal, 4)
            .frame(height: isNarrow ? 34 : 36)
            .background(PathStone(number: number, colors: PathStone.marble, rim: Color(hex: 0xC9B487)))
            .offset(y: PathStone.drop(number))
        }
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 0) {
            line(white)
            line(black)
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
        .frame(height: 15.5)
    }
}

/// A draft on the way: medallions of the two cards once they are chosen, before that an arch with the
/// kind of its cards and how far it is.
private struct PathDraft: View {
    let tier: AugmentTier?
    let picks: [AugmentID]
    let turnsLeft: Int
    let progress: PathProgress
    let isNarrow: Bool

    var body: some View {
        if progress == .done {
            // White's over Black's, like the moves. Both players may draft the same card.
            VStack(spacing: 1) {
                ForEach(Array(picks.enumerated()), id: \.offset) { _, id in
                    if let info = AugmentLibrary.info(id) {
                        AugmentArt(info: info)
                            .padding(2)
                            .frame(width: isNarrow ? 18 : 20, height: isNarrow ? 18 : 20)
                            .background(Circle().fill(Palette.goldTint))
                            .overlay { Circle().strokeBorder(rim, lineWidth: 1.5) }
                    }
                }
                if picks.isEmpty { TierGem(tier: tier ?? .silver, size: 20) }
            }
            .padding(.horizontal, 2)
        } else {
            HStack(spacing: -5) {
                if !isNarrow {
                    Image("path-arch")
                        .resizable()
                        .scaledToFit()
                        .frame(height: 42)
                        .background { TierGem(tier: tier ?? .silver, size: 17).offset(y: 5) }
                        .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
                        .zIndex(1)
                }
                sign
            }
            .padding(.leading, isNarrow ? 0 : 2)
            .padding(.trailing, isNarrow ? 1 : 3)
        }
    }

    private var sign: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return VStack(spacing: 0) {
            Text(PathCopy.title(tier)).font(.system(size: isNarrow ? 11 : 11.5, weight: .bold))
            Text(PathCopy.countdown(turnsLeft))
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .opacity(0.88)
                .contentTransition(.numericText(countsDown: true))
        }
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(ink)
        .padding(.horizontal, isNarrow ? 5 : 8)
        .frame(height: 34)
        .background {
            shape.fill(ground)
                .overlay { shape.strokeBorder(rim, lineWidth: 1) }
                // The last turn before it: the sign lights up.
                .shadow(color: turnsLeft <= 1 ? Color(hex: 0xFFF3C4, opacity: 0.95) : .black.opacity(0.35), radius: turnsLeft <= 1 ? 6 : 1.5,
                        y: turnsLeft <= 1 ? 0 : 1)
        }
    }

    private var rim: Color {
        switch tier {
        case .gold: Color(hex: 0xB98A35)
        case .prismatic: Color(hex: 0xB3A9C9)
        case .silver, nil: Color(hex: 0x8D939A)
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
            LinearGradient(colors: [Color(hex: 0xFDF0C8), Color(hex: 0xEBC570)], startPoint: .top, endPoint: .bottom)
        case .prismatic:
            LinearGradient(colors: [Color(hex: 0xF7C9E2), Color(hex: 0xC9CFF7), Color(hex: 0xBDEBDD), Color(hex: 0xF8E6B8)],
                           startPoint: .leading, endPoint: .trailing)
        case .silver, nil:
            LinearGradient(colors: [Color(hex: 0xF3F5F7), Color(hex: 0xD3D8DE)], startPoint: .top, endPoint: .bottom)
        }
    }
}
