import SwiftUI
import AppCore
import ChessCore

/// Play tab hub: pick a mode once, then one tap on Play starts a match with the remembered setup.
/// The chess garden fills the screen; the controls dock above the tab bar.
struct PlayHomeView: View {
    @Environment(AppStore.self) private var store
    /// Space between the Play button and the tab bar.
    private static let playButtonGap: CGFloat = 11

    @State private var editing: GameMode?
    @State private var pending: MatchSetup?
    @State private var starting: MatchSetup?
    /// False while another tab or a pushed screen hides the hub.
    @State private var visible = false
    /// Direction of the last mode change: the new card slides in from this side.
    @State private var slideFromTrailing = true
    @Namespace private var zoom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.sound) private var sound

    private var mode: GameMode { store.profile.prefs.lastMode }
    private var modeBinding: Binding<GameMode> {
        Binding(get: { store.profile.prefs.lastMode },
                set: { m in
                    let all = GameMode.allCases
                    slideFromTrailing = (all.firstIndex(of: m) ?? 0) >= (all.firstIndex(of: mode) ?? 0)
                    withAnimation(reduceMotion ? Motion.fade : Motion.settle) { store.setMode(m) }
                })
    }

    /// The garden only animates while it can be seen.
    private var gardenPaused: Bool {
        !visible || editing != nil || starting != nil || scenePhase != .active
    }

    var body: some View {
        let profile = store.profile
        VStack(spacing: 0) {
            header(profile)
                .entrance(0)
            dock(profile)
            playButton(profile)
                .entrance(3)
        }
        .background(alignment: .bottom) { calmGround }
        .background {
            GardenSceneView(flightStart: nil, paused: gardenPaused)
                .ignoresSafeArea()
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .sheet(item: $editing, onDismiss: {
            // Present the match only once the sheet is fully gone (SwiftUI drops overlapping presentations).
            if let next = pending { pending = nil; starting = next }
        }) { m in
            MatchSetupSheet(mode: m) { setup in
                store.remember(setup)
                FlowTiming.markTap()
                sound?.play(.whoosh)
                pending = setup
                editing = nil
            }
        }
        .fullScreenCover(item: $starting) { setup in
            // Zooms out of the Play button (the setup-sheet path also lands here once the sheet is gone).
            MatchView(setup: setup)
                .navigationTransition(.zoom(sourceID: "match", in: zoom))
        }
    }

    @ViewBuilder
    private func modeCard(_ profile: PlayerProfile) -> some View {
        let prefs = profile.prefs
        let summary = QuickStart.summary(for: mode, prefs: prefs, profile: profile)
        Group {
            switch mode {
            case .ranked:
                RankedHeroCard(profile: profile, streak: store.stats.currentStreak, visible: starting == nil) { seen in
                    store.update { $0.lastSeenStreak = seen }
                }
            case .casual:
                Button { editing = .casual } label: { CasualModeCard(bot: prefs.casual.bot, summary: summary) }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("modeCard")
            case .duel:
                Button { editing = .duel } label: {
                    DuelModeCard(names: prefs.duel.names(profileName: profile.name), summary: summary)
                }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("modeCard")
            }
        }
        .id(mode)
        .transition(reduceMotion ? .opacity : .asymmetric(
            insertion: .move(edge: slideFromTrailing ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: slideFromTrailing ? .leading : .trailing).combined(with: .opacity)))
    }

    private func playLabel(_ profile: PlayerProfile) -> some View {
        switch mode {
        case .ranked: Label("Play Ranked", image: "icon-knight")
        case .casual: Label("Play \(profile.prefs.casual.bot.name)", image: "icon-knight")
        case .duel: Label("Start Duel", image: "icon-duel")
        }
    }

    /// Picker and mode card, resting on the Play button. They scroll when they do not fit.
    private func dock(_ profile: PlayerProfile) -> some View {
        ScrollView {
            VStack(spacing: 11) {
                PillSegmented(options: GameMode.allCases, selection: modeBinding) { $0.hubTitle }
                    .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
                    .entrance(1)
                modeCard(profile)
                    .entrance(2)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 11)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.bottom, for: .alignment)
    }

    private func playButton(_ profile: PlayerProfile) -> some View {
        Button { play() } label: { playLabel(profile) }
            .buttonStyle(.primary(height: 66))
            .matchedTransitionSource(id: "match", in: zoom)
            .accessibilityIdentifier("playButton")
            .padding(.horizontal, 14)
            .padding(.bottom, Self.playButtonGap)
    }

    /// Quiets the garden from just below the Play button to the screen edge, so the tiles do not
    /// show through the glass tab bar. Lies over the garden, behind the controls.
    private var calmGround: some View {
        let tone = Color(hex: 0xECEEDF)
        let fade = Gradient(stops: [
            .init(color: tone.opacity(0), location: 0),
            .init(color: tone.opacity(0.7), location: 0.12),
            .init(color: tone.opacity(0.95), location: 0.28),
            .init(color: tone, location: 1),
        ])
        return LinearGradient(gradient: fade, startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea(edges: .bottom)
            .frame(height: Self.playButtonGap)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// The one-tap path: build the remembered setup for the selected mode and go.
    private func play() {
        let setup = QuickStart.setup(for: mode, prefs: store.profile.prefs, profile: store.profile,
                                     augments: AppFeatures.augmentDrafts)
        store.remember(setup)
        FlowTiming.markTap()
        sound?.play(.whoosh)
        starting = setup
    }

    private func header(_ profile: PlayerProfile) -> some View {
        HStack(alignment: .top) {
            NavigationLink(value: Route.settings) {
                Avatar(profile: profile, size: 49, ring: 2.5, showLevel: true)
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Profile settings")
            Spacer()
            NavigationLink(value: Route.settings) { GlassIcon(systemImage: "gearshape") }
                .buttonStyle(.pressable)
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("settingsButton")
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
}

/// Rank, rating progress and the Play Ranked call to action.
struct RankedHeroCard: View {
    let profile: PlayerProfile
    let streak: Int
    /// False while a match covers the card, so the flame waits until the player can see it.
    let visible: Bool
    let onStreakSeen: (Int) -> Void
    @State private var streakGrew = false

    var body: some View {
        let rank = profile.rank
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                RankBadge(rank: rank, size: 78)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Ranked · Season 1").capsStyle()
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(rank.title)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                        Text(Format.grouped(profile.rating))
                            .font(.system(size: 31, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(Palette.ink)
                            .contentTransition(.numericText(value: Double(profile.rating)))
                    }
                    RatingBar(progress: rank.progress)
                        .padding(.top, 5)
                    HStack {
                        if let next = rank.next, let points = rank.pointsToNext {
                            Text("\(points) to \(next.title)")
                        } else {
                            Text("Top of the ladder")
                        }
                        Spacer()
                        if streak >= 2 {
                            WinStreakLabel(streak: streak, pulses: streakGrew)
                        }
                    }
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink2)
                    .padding(.top, 2)
                }
            }
            Text("\(TimeControl.ranked.longLabel) · 3 augment drafts · King Capture")
                .font(.footnote)
                .foregroundStyle(Palette.ink2)
        }
        .padding(18)
        .cardSurface()
        .task(id: visible ? streak : nil) { await noteStreak() }
    }

    @MainActor
    private func noteStreak() async {
        streakGrew = false
        guard visible, profile.lastSeenStreak != streak else { return }
        let grew = WinStreak.shouldPulse(seen: profile.lastSeenStreak, current: streak)
        // Let the match zoom away first.
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        streakGrew = grew
        onStreakSeen(streak)
    }
}

/// Casual mode card: the remembered bot and setup. Tapping it opens the setup sheet.
struct CasualModeCard: View {
    let bot: BotProfile
    let summary: String

    var body: some View {
        HStack(spacing: 14) {
            Avatar(bot: bot, size: 62, ring: 3, showLevel: true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Casual · Unrated").capsStyle()
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(bot.name)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Text(Format.grouped(bot.rating))
                        .font(.subheadline).monospacedDigit()
                        .foregroundStyle(Palette.ink2)
                }
                StrengthPips(filled: bot.strength)
                Text(summary)
                    .font(.footnote).monospacedDigit()
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            ChangeHint()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .contentShape(Rectangle())
    }
}

/// Friend Duel mode card: the remembered names and clock.
struct DuelModeCard: View {
    let names: (white: String, black: String)
    let summary: String

    var body: some View {
        HStack(spacing: 14) {
            Image("icon-duel")
                .renderingMode(.template)
                .foregroundStyle(Palette.goldDeep)
                .frame(width: 62, height: 62)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.goldTint))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
            VStack(alignment: .leading, spacing: 4) {
                Text("Friend Duel · Pass & play").capsStyle()
                Text("\(names.white) vs \(names.black)")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(summary)
                    .font(.footnote).monospacedDigit()
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            ChangeHint()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .contentShape(Rectangle())
    }
}

private struct ChangeHint: View {
    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: "slider.horizontal.3").font(.system(size: 17, weight: .semibold))
            Text("Change").font(.caption2.weight(.medium))
        }
        .foregroundStyle(Palette.sage600)
    }
}

extension GameMode {
    /// Hub switcher title (also the `seg-<title>` accessibility id).
    var hubTitle: String { self == .duel ? "Friend Duel" : title }
}
