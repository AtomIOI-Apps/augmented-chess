import SwiftUI
import AppCore
import ChessCore

/// Everything about the next game in one card. At rest it is small and says in one line what Play starts,
/// so that the garden stays in view. Touched, it grows to show the opponent and the options as objects
/// to turn. Each choice is remembered.
struct StartCard: View {
    let rivals: [Rival]
    @Binding var rival: Rival
    /// The bot in the middle of the wheel.
    @Binding var bot: String
    @Binding var isOpen: Bool
    /// A player's name is being typed: the options make room for the keyboard.
    let typing: FocusState<Bool>.Binding
    /// False while a match covers the card.
    let visible: Bool
    let onJoin: () -> Void

    /// The options are away for the keyboard. They come back only once it has left: the card first comes
    /// down with the keyboard and then grows.
    @State private var givesRoom = false
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let duelTimes: [TimeControl] = [.blitz3, .blitz5, .rapid10, .untimed]

    private var prefs: QuickStartPrefs { store.profile.prefs }

    var body: some View {
        VStack(spacing: 0) {
            if isOpen { handle }
            RivalRow(choices: rivals, pick: $rival, onTouch: { open(true) })
                .padding(.horizontal, 8)
            if isOpen {
                stage
                    .padding(.top, 10)
                    .id(rival)
                    .transition(swap(from: 0.94))
            } else {
                summary
            }
            if isOpen, rival != .ranked, !givesRoom {
                VStack(spacing: 8) {
                    Rectangle().fill(Palette.divider).frame(height: 1)
                        .padding(.horizontal, 14)
                    options
                        .padding(.horizontal, 8)
                }
                .transition(swap(from: 1))
            }
        }
        .padding(.bottom, isOpen ? 11 : 0)
        // What comes and goes stays inside the card while it grows and shrinks.
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .cardSurface(radius: 26)
        .onChange(of: typing.wrappedValue) { _, typing in if typing { giveRoom(true) } }
        .task(id: typing.wrappedValue) {
            guard !typing.wrappedValue, givesRoom else { return }
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { giveRoom(false) }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { value in
            let way = value.translation
            guard abs(way.height) > 36, abs(way.height) > 1.5 * abs(way.width) else { return }
            open(way.height < 0)
        })
    }

    /// The old content is gone before the new one shows, so that the two never lie over each other.
    private func swap(from scale: CGFloat) -> AnyTransition {
        let comes: AnyTransition = reduceMotion ? .opacity : .scale(scale: scale).combined(with: .opacity)
        return .asymmetric(insertion: comes.animation(.easeOut(duration: 0.2).delay(0.06)),
                           removal: .opacity.animation(.easeOut(duration: 0.08)))
    }

    /// Animated here and not on the card alone: the screen around it has to move along.
    private func giveRoom(_ gives: Bool) {
        withAnimation(reduceMotion ? Motion.fade : Motion.settle) { givesRoom = gives }
    }

    private func open(_ open: Bool) {
        guard open != isOpen else { return }
        typing.wrappedValue = false
        withAnimation(reduceMotion ? Motion.fade : Motion.settle) { isOpen = open }
    }

    private var handle: some View {
        Button { open(false) } label: {
            Capsule().fill(Palette.goldRim)
                .frame(width: 34, height: 4)
                .frame(maxWidth: .infinity)
                .frame(height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show less")
        .accessibilityIdentifier("startLess")
        .transition(.opacity)
    }

    /// What the button under the card starts, in one line.
    private var summary: some View {
        Button { open(true) } label: {
            HStack(spacing: 6) {
                Text(summaryText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Image(systemName: "chevron.up").font(.system(size: 10, weight: .bold))
                    .accessibilityHidden(true)
            }
            .font(.footnote)
            .foregroundStyle(Palette.ink2)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityHint("Shows the options")
        .accessibilityIdentifier("startSummary")
        .transition(swap(from: 1))
    }

    private var summaryText: String {
        switch rival {
        case .ranked, .bot: QuickStart.summary(for: rival.mode, prefs: prefs, profile: store.profile)
        case .samePhone, .online: "\(prefs.kind.title) · \(time.wrappedValue.longLabel)"
        }
    }

    // MARK: - Opponent

    @ViewBuilder
    private var stage: some View {
        switch rival {
        case .ranked:
            RankedHeroCard(profile: store.profile, streak: store.stats.currentStreak, visible: visible) { seen in
                store.update { $0.lastSeenStreak = seen }
            }
            .padding(.horizontal, 10)
        case .bot: botStage.frame(height: 94, alignment: .top)
        case .samePhone: DuelPlates(typing: typing).frame(height: 94)
        case .online: onlineStage.frame(height: 94)
        }
    }

    private var botStage: some View {
        let shown = BotRoster.bot(id: bot) ?? BotRoster.lowest
        return VStack(spacing: -6) {
            BotWheel(bots: BotRoster.all, pick: $bot)
                .frame(height: 75)
            HStack(alignment: .center, spacing: 7) {
                Text(shown.name)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Palette.ink)
                Text(Format.grouped(shown.rating))
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink2)
                StrengthPips(filled: shown.strength)
            }
            .contentTransition(.opacity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("chosenBot")
        }
    }

    private var onlineStage: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Play a friend")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(Palette.ink)
                Text("Create a game and send them the code.")
                    .font(.footnote)
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("onlineCard")
            Spacer(minLength: 0)
            Button(action: onJoin) {
                VStack(spacing: 4) {
                    Image(systemName: "ticket").font(.system(size: 20, weight: .semibold))
                    Text("Join with\na code").font(.system(size: 13, weight: .semibold))
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(Palette.goldInk)
                .frame(width: 104, height: 70)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.goldTint))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Palette.goldRim, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityIdentifier("joinWithCode")
        }
        .padding(.horizontal, 18)
    }

    // MARK: - Options

    private var options: some View {
        HStack(alignment: .top, spacing: 4) {
            if AppFeatures.augmentDrafts {
                OptionToken(id: "game", name: "Game", choices: GameKind.allCases, pick: pref(\.kind),
                            title: { $0.title }, face: { GameKindFace(kind: $0) })
            }
            if rival == .bot, AppFeatures.augmentDrafts, prefs.kind == .augmented {
                OptionToken(id: "draft", name: "Draft style", choices: DraftStyle.allCases.filter(\.isAvailable),
                            pick: draftStyle, title: { $0.title }, face: { DraftFace(style: $0) })
                    .transition(swap(from: 0.4))
            }
            // One clock for every opponent: its hand turns to the other time when the opponent changes.
            OptionToken(id: "time", name: "Time control", choices: times, pick: time,
                        title: { $0.longLabel }, face: { ClockFace(time: $0) })
            if rival == .bot {
                OptionToken(id: "side", name: "Play as", choices: SidePreference.allCases, pick: pref(\.casual.side),
                            title: { "\($0.title) side" }, face: { SideFace(side: $0) })
                    .transition(swap(from: 0.4))
            }
            if rival == .samePhone {
                OptionToken(id: "turnBoard", name: "Board", choices: [true, false], pick: turnsBoard,
                            title: { $0 ? "Board turns" : "Board stays" }, face: { TurnBoardFace(turns: $0) })
                    .transition(swap(from: 0.4))
            }
        }
    }

    private var times: [TimeControl] {
        switch rival {
        case .ranked, .bot: TimeControl.presets
        case .samePhone: Self.duelTimes
        case .online: OnlineSession.timeControls
        }
    }

    private var time: Binding<TimeControl> {
        switch rival {
        case .ranked, .bot: pref(\.casual.timeControl)
        case .samePhone: pref(\.duel.timeControl)
        case .online: pref(\.duel.onlineTimeControl)
        }
    }

    private func pref<Value>(_ key: WritableKeyPath<QuickStartPrefs, Value>) -> Binding<Value> {
        Binding(get: { prefs[keyPath: key] }, set: { value in store.updatePrefs { $0[keyPath: key] = value } })
    }

    /// A remembered style that is not ready yet is played as the Classic Ladder.
    private var draftStyle: Binding<DraftStyle> {
        let saved = pref(\.casual.draftStyle)
        return Binding(get: { saved.wrappedValue.isAvailable ? saved.wrappedValue : .classic },
                       set: { saved.wrappedValue = $0 })
    }

    private var turnsBoard: Binding<Bool> {
        Binding(get: { store.profile.settings.turnBoardToPlayer },
                set: { turns in store.update { $0.settings.turnBoardToPlayer = turns } })
    }
}

/// The two players on one phone: a tap on a plate changes the name, the arrows swap the sides.
private struct DuelPlates: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var swaps = 0.0
    let typing: FocusState<Bool>.Binding

    private var duel: DuelPrefs { store.profile.prefs.duel }

    var body: some View {
        HStack(spacing: 8) {
            plate(white: true, key: \.whiteName, placeholder: DuelPrefs().names(profileName: store.profile.name).white)
            GlassIconButton(systemImage: "arrow.left.arrow.right", tint: Palette.sage600, size: 40) { swap() }
                .rotationEffect(.degrees(swaps))
                .accessibilityLabel("Swap sides")
                .accessibilityIdentifier("swapSides")
            plate(white: false, key: \.blackName, placeholder: "Player 2")
        }
        .padding(.horizontal, 14)
    }

    private func swap() {
        withAnimation(reduceMotion ? nil : Motion.hero) {
            let white = duel.whiteName.isEmpty ? store.profile.name : duel.whiteName
            store.updatePrefs {
                $0.duel.whiteName = $0.duel.blackName
                $0.duel.blackName = white
            }
            swaps += 180
        }
    }

    private func plate(white: Bool, key: WritableKeyPath<DuelPrefs, String>, placeholder: String) -> some View {
        let ink: Color = white ? Palette.ink : Color(hex: 0xF3EEE2)
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        return HStack(spacing: 7) {
            KingFigure(white: white)
                .frame(width: 17, height: 21)
                .frame(width: 32, height: 32)
                .background(Circle().fill(white ? Palette.sage500 : Palette.goldTint))
            TextField("", text: Binding(get: { duel[keyPath: key] },
                                        set: { name in store.updatePrefs { $0.duel[keyPath: key] = name } }),
                      prompt: Text(placeholder).foregroundStyle(ink.opacity(0.72)))
                .font(.system(size: 16, weight: .semibold))
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused(typing)
                .accessibilityLabel(white ? "White player" : "Black player")
                .accessibilityIdentifier(white ? "whiteName" : "blackName")
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 10)
        .frame(height: 56)
        .background(shape.fill(white ? Color(hex: 0xFFFDF8) : Color(hex: 0x3A3833)))
        .overlay(shape.strokeBorder(Gradients.goldRim, lineWidth: 1.5))
        .shadow(color: Palette.shadow.opacity(0.16), radius: 4, y: 3)
        .contentShape(shape)
    }
}
