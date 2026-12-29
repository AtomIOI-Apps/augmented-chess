import SwiftUI
import AppCore
import ChessCore

/// The round button at the lower right. Its badge counts the player's cards.
struct MatchMenuButton: View {
    let controller: MatchController
    let action: () -> Void

    @State private var popped = false
    @Environment(\.sound) private var sound
    @Environment(\.haptics) private var haptics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Both players of a shared phone count: the sides swap right after a pick.
    private var picked: Int {
        let players: [PlayerColor] = controller.isPassAndPlay ? [.white, .black] : [controller.bottomColor]
        return players.reduce(0) { $0 + controller.ownedAugments(of: $1) }
    }

    var body: some View {
        let count = controller.ownedAugments(of: controller.bottomColor)
        Button(action: action) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Palette.sage700)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    Circle()
                        .fill(LinearGradient(colors: [Color(hex: 0xFFFDF6), Color(hex: 0xF2EAD6)],
                                             startPoint: .top, endPoint: .bottom))
                        .overlay(Circle().strokeBorder(Palette.goldRim, lineWidth: 1))
                        .shadow(color: Palette.shadow.opacity(0.27), radius: 16, y: 6)
                }
                .overlay(Circle().strokeBorder(Palette.goldLight, lineWidth: 3).opacity(popped ? 1 : 0))
                .overlay(alignment: .topTrailing) {
                    if count > 0 { badge(count) }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.pressable)
        .scaleEffect(popped ? 1.2 : 1)
        .accessibilityLabel("Match menu")
        .accessibilityValue(count == 0 ? "" : count == 1 ? "1 augment" : "\(count) augments")
        .accessibilityIdentifier("matchMenu")
        .accessibilityShowsLargeContentViewer { Label("Match menu", systemImage: "line.3.horizontal") }
        .onChange(of: picked) { old, new in
            guard new > old else { return }
            // Lands as the drafted card arrives from the overlay.
            let delay = reduceMotion ? 0.25 : 0.7
            sound?.schedule([TimedCue(cue: .slotFill, delay: delay)])
            haptics?.schedule([TimedHaptic(cue: .snap, delay: delay)])
            guard !reduceMotion else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(delay))
                withAnimation(Motion.pop) { popped = true }
                try? await Task.sleep(for: .milliseconds(500))
                withAnimation(Motion.settle) { popped = false }
            }
        }
    }

    private func badge(_ count: Int) -> some View {
        Text("\(count)")
            .font(.system(size: 12, weight: .bold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .frame(minWidth: 21)
            .frame(height: 21)
            .background(Capsule().fill(Palette.goldInk))
            .overlay(Capsule().strokeBorder(Color(hex: 0xFFFDF6), lineWidth: 2))
            .offset(x: 3, y: -3)
    }
}

/// What opens after the menu has closed: iOS shows no dialog over an open sheet.
enum MatchMenuChoice {
    case boardSettings, offerDraw, resign, leave
}

/// Everything about a match that is not needed for the next move: the cards, the view and the way out.
struct MatchMenu: View {
    let controller: MatchController
    /// Nil where a draw cannot be offered at all.
    let canOfferDraw: Bool?
    let maxHeight: CGFloat
    let onBoardView: (BoardView) -> Void
    let onChoice: (MatchMenuChoice) -> Void

    @Environment(AppStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var openRow: String?
    @State private var contentHeight: CGFloat = 420

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if AppFeatures.augmentDrafts, controller.setup.augmentsEnabled {
                    cards(of: controller.bottomColor, isBottom: true)
                    cards(of: controller.topColor, isBottom: false)
                }
                boardSwitch
                VStack(spacing: 10) {
                    pair {
                        button("Board settings", id: "menuBoardSettings", .boardSettings)
                        if let canOfferDraw {
                            button("Offer draw", id: "menuOfferDraw", .offerDraw)
                                .disabled(!canOfferDraw)
                                .opacity(canOfferDraw ? 1 : 0.5)
                        }
                    }
                    pair {
                        button("Resign", id: "menuResign", ink: Palette.loss, .resign)
                        button("Leave match", id: "matchClose", .leave)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 26)
            .padding(.bottom, 14)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(ParchmentBackground())
        .presentationDetents([.height(min(contentHeight, maxHeight)), .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.light)
    }

    // MARK: Cards

    private func cards(of color: PlayerColor, isBottom: Bool) -> some View {
        let rows = controller.augmentRows(for: color, showsNextDraft: isBottom)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(heading(color))
                    .font(.headline)
                    .foregroundStyle(Palette.titleInk)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if controller.setup.mode == .ranked, let rank = rank(of: color) {
                    RankBadge(rank: rank, size: 20)
                    Text(rank.title).font(.footnote.weight(.semibold)).foregroundStyle(Palette.ink2)
                }
            }
            VStack(spacing: 0) {
                ForEach(rows, id: \.self) { row in
                    if row != rows.first { Divider().overlay(Palette.divider) }
                    switch row {
                    case .card(let stage, let pill, let status):
                        card(pill, status: status, id: isBottom ? "augmentSlot-\(stage)" : "foeAugment-\(stage)")
                    case .nextDraft(let stage, let turn):
                        line { Text("Next draft") } state: { Text("Turn \(turn)") }
                            .foregroundStyle(Palette.ink2)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("augmentSlot-\(stage)")
                    case .empty:
                        line { Text("None yet") } state: { EmptyView() }
                            .foregroundStyle(Palette.ink2)
                    }
                }
            }
            .padding(.horizontal, 12)
            .cardSurface(radius: 18)
        }
    }

    private func heading(_ color: PlayerColor) -> String {
        !controller.isPassAndPlay && color == controller.setup.humanColor
            ? "Your augments" : "\(controller.playerName(for: color))'s augments"
    }

    private func rank(of color: PlayerColor) -> Rank? {
        color == controller.setup.humanColor ? store.profile.rank : controller.setup.opponent?.rank
    }

    /// A tap opens the full rules below the row, one card at a time.
    private func card(_ pill: AugmentPill, status: String, id: String) -> some View {
        let info = AugmentLibrary.info(pill.id), isOpen = openRow == id
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Motion.settle) { openRow = isOpen ? nil : id }
            } label: {
                line {
                    HStack(spacing: 10) {
                        if let info { AugmentArt(info: info).frame(width: 38, height: 38) }
                        Text(pill.name).multilineTextAlignment(.leading)
                    }
                } state: {
                    Text(status).foregroundStyle(Palette.sage700)
                }
                .foregroundStyle(Palette.ink)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("\(pill.name), \(pill.tier.description) augment")
            .accessibilityValue(status)
            .accessibilityHint(isOpen ? "Hides the rules" : "Shows the rules")
            .accessibilityIdentifier(id)
            if isOpen, let info {
                Text(info.rules)
                    .font(.subheadline)
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
                    .transition(.opacity)
                    .accessibilityIdentifier("augmentRules")
            }
        }
    }

    private func line(@ViewBuilder name: () -> some View, @ViewBuilder state: () -> some View) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            name()
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            state()
                .font(.footnote.weight(.semibold).monospacedDigit())
        }
        .padding(.vertical, 6)
        .frame(minHeight: 50)
    }

    // MARK: Board and buttons

    private var boardSwitch: some View {
        HStack(spacing: 0) {
            boardOption("3D board", .threeD, id: "boardView3D")
            boardOption("2D board", .topDown, id: "boardView2D")
        }
        .padding(4)
        .background(Capsule().fill(Palette.track))
    }

    private func boardOption(_ title: String, _ view: BoardView, id: String) -> some View {
        let on = controller.settings.boardView == view
        return Button { onBoardView(view) } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(on ? Color.white : Palette.ink2)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background { if on { Capsule().fill(Gradients.sageButton) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func pair(@ViewBuilder _ buttons: () -> some View) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout { buttons() }
    }

    private func button(_ title: String, id: String, ink: Color = Palette.ink, _ choice: MatchMenuChoice) -> some View {
        Button { onChoice(choice) } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background {
                    Capsule().fill(Color(hex: 0xFFFDF6))
                        .overlay(Capsule().strokeBorder(Palette.goldRim, lineWidth: 1))
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .accessibilityIdentifier(id)
    }
}
