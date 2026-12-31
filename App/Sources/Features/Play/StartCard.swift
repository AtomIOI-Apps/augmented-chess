import SwiftUI
import AppCore
import ChessCore

/// Everything about the next game in one card: whom to play, the opponent, and the options as objects
/// to turn. Each choice is remembered.
struct StartCard: View {
    let rivals: [Rival]
    @Binding var rival: Rival
    /// The bot in the middle of the wheel.
    @Binding var bot: String
    /// False while a match covers the card.
    let visible: Bool
    let onJoin: () -> Void

    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// On a short phone the card is a little lower, so that a waiting match above it leaves the garden free.
    static let isShort = UIScreen.main.bounds.height < 700
    private static let stageHeight: CGFloat = isShort ? 91 : 94

    private static let duelTimes: [TimeControl] = [.blitz3, .blitz5, .rapid10, .untimed]

    private var prefs: QuickStartPrefs { store.profile.prefs }

    var body: some View {
        VStack(spacing: 0) {
            RivalStatues(choices: rivals, pick: $rival)
                .padding(.horizontal, 8)
            stage
                .padding(.top, 8)
                .id(rival)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.94).combined(with: .opacity))
            if rival != .ranked {
                Rectangle().fill(Palette.divider).frame(height: 1)
                    .padding(.horizontal, 14)
                options
                    .padding(.horizontal, 8)
                    .padding(.top, 8)
            }
        }
        .padding(.bottom, Self.isShort ? 9 : 11)
        .cardSurface(radius: 26)
        .padding(.top, RivalStatues.overhang)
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
        case .bot: botStage.frame(height: Self.stageHeight, alignment: .top)
        case .samePhone: DuelPlates().frame(height: Self.stageHeight)
        case .online: onlineStage.frame(height: Self.stageHeight)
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
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
            }
            switch rival {
            case .ranked: EmptyView()
            case .bot: time(TimeControl.presets, pref(\.casual.timeControl))
            case .samePhone: time(Self.duelTimes, pref(\.duel.timeControl))
            case .online: time(OnlineSession.timeControls, pref(\.duel.onlineTimeControl))
            }
            if rival == .bot {
                OptionToken(id: "side", name: "Play as", choices: SidePreference.allCases, pick: pref(\.casual.side),
                            title: { "\($0.title) side" }, face: { SideFace(side: $0) })
            }
            if rival == .samePhone {
                OptionToken(id: "turnBoard", name: "Board", choices: [true, false], pick: turnsBoard,
                            title: { $0 ? "Board turns" : "Board stays" }, face: { TurnBoardFace(turns: $0) })
            }
        }
    }

    private func time(_ choices: [TimeControl], _ pick: Binding<TimeControl>) -> some View {
        OptionToken(id: "time", name: "Time control", choices: choices, pick: pick,
                    title: { $0.longLabel }, face: { ClockFace(time: $0) })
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
    @FocusState private var typing: Bool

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
                .focused($typing)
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
