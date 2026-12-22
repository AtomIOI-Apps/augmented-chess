import SwiftUI
import AppCore
import ChessCore

/// Play tab hub: pick a mode once, then one tap on Play starts a match with the remembered setup.
struct PlayHomeView: View {
    @Binding var tab: AppTab
    @Environment(AppStore.self) private var store
    @State private var detail: AugmentInfo?
    @State private var editing: GameMode?
    @State private var pending: MatchSetup?
    @State private var starting: MatchSetup?
    /// Direction of the last mode change: the new card slides in from this side.
    @State private var slideFromTrailing = true
    @Namespace private var zoom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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

    var body: some View {
        let profile = store.profile
        ScrollView {
            VStack(spacing: 14) {
                header(profile)
                    .entrance(0)
                PillSegmented(options: GameMode.allCases, selection: modeBinding) { $0.hubTitle }
                    .entrance(1)
                modeCard(profile)
                    .entrance(2)

                LadderCard(profile: profile)
                    .entrance(3)

                SectionHeader(title: "Augment Spotlight") {
                    Button { tab = .augments } label: {
                        Text("All \(AugmentLibrary.all.count)")
                            .frame(minHeight: 44)
                            .padding(.leading, 12)
                            .contentShape(Rectangle())
                    }
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Palette.sage600)
                }
                .padding(.top, 8)
                .entrance(4)

                let spotlight = store.isDemo ? AugmentLibrary.info("ricochetBishops")!
                    : AugmentLibrary.spotlight(dayIndex: Int(Date().timeIntervalSince1970 / 86_400))
                Button { detail = spotlight } label: { SpotlightCard(info: spotlight) }
                    .buttonStyle(.pressable)
                    .entrance(5)
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom) {
            PinnedAction { play() } label: { playLabel(profile) }
                .matchedTransitionSource(id: "match", in: zoom)
                .accessibilityIdentifier("playButton")
        }
        .rootScreen(bottomFade: false)
        .sheet(item: $detail) { AugmentDetailSheet(info: $0) }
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
        ZStack {
            Wordmark(size: 19)
            HStack {
                NavigationLink(value: Route.settings) {
                    Avatar(profile: profile, size: 44, ring: 2.5, showLevel: true)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Profile settings")
                Spacer()
                NavigationLink(value: Route.settings) { GlassIcon(systemImage: "gearshape") }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Settings")
                    .accessibilityIdentifier("settingsButton")
            }
        }
        .padding(.top, 6)
        .padding(.bottom, 8)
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
            Avatar(bot: bot, size: 70, ring: 3, showLevel: true)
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
        .padding(18)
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
                .frame(width: 70, height: 70)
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
        .padding(18)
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

/// Where you sit on the bot ladder: the bot just below you, you, the bot just above.
struct LadderCard: View {
    let profile: PlayerProfile

    var body: some View {
        let below = BotRoster.all.last { $0.rating <= profile.rating }
        let above = BotRoster.all.first { $0.rating > profile.rating }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Your Ladder").capsStyle()
                Spacer()
                if let above {
                    Text("\(Format.grouped(above.rating - profile.rating)) to catch \(above.name)")
                        .font(.footnote).monospacedDigit().foregroundStyle(Palette.ink2)
                } else {
                    Text("Top of the ladder").font(.footnote).foregroundStyle(Palette.ink2)
                }
            }
            HStack(spacing: 0) {
                rung(below.map { Avatar(bot: $0, size: 38, ring: 2) }, name: below?.name, rating: below?.rating, dim: true)
                connector
                VStack(spacing: 4) {
                    Avatar(profile: profile, size: 48, ring: 3)
                    Text("You").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.sage900)
                    Text(Format.grouped(profile.rating)).font(.caption).monospacedDigit().foregroundStyle(Palette.ink2)
                }
                .frame(maxWidth: .infinity)
                connector
                rung(above.map { Avatar(bot: $0, size: 38, ring: 2) }, name: above?.name, rating: above?.rating, dim: false)
            }
        }
        .padding(16)
        .cardSurface()
        .accessibilityElement(children: .combine)
    }

    private var connector: some View {
        Path { p in p.move(to: .zero); p.addLine(to: CGPoint(x: 400, y: 0)) }
            .stroke(Palette.goldRim, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
            .frame(width: 34, height: 1)
            .clipped()
            .offset(y: -14)
    }

    @ViewBuilder
    private func rung(_ avatar: Avatar?, name: String?, rating: Int?, dim: Bool) -> some View {
        VStack(spacing: 4) {
            if let avatar, let name, let rating {
                avatar.opacity(dim ? 0.75 : 1)
                Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.ink).lineLimit(1)
                Text(Format.grouped(rating)).font(.caption).monospacedDigit().foregroundStyle(Palette.ink2)
            } else {
                Image(systemName: "crown.fill").font(.system(size: 22)).foregroundStyle(Gradients.gold)
                    .frame(width: 42, height: 42)
                Text("Crown").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.ink)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct SpotlightCard: View {
    let info: AugmentInfo

    var body: some View {
        HStack(spacing: 14) {
            AugmentArt(info: info).frame(width: 74, height: 70)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(info.name)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                    Spacer(minLength: 6)
                    TierBadge(tier: info.tier, small: true)
                }
                Text(info.cardText)
                    .font(.subheadline)
                    .foregroundStyle(Color(hex: 0x4A463C))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .cardSurface(info.tier.cardTone)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("spotlight")
    }
}
