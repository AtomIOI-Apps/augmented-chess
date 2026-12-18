import SwiftUI
import AppCore
import ChessCore

/// Play tab: the fastest path into a game.
struct PlayHomeView: View {
    @Binding var tab: AppTab
    @Environment(AppStore.self) private var store
    @State private var detail: AugmentInfo?

    var body: some View {
        let profile = store.profile
        ScrollView {
            VStack(spacing: 14) {
                header(profile)
                RankedHeroCard(profile: profile, streak: store.stats.currentStreak)
                HStack(spacing: 12) {
                    NavigationLink(value: Route.lobby(.casual)) {
                        ModeTile(title: "Casual", subtitle: "Pick any bot", icon: "icon-knight", tone: .sage)
                    }
                    .accessibilityIdentifier("playCasual")
                    NavigationLink(value: Route.lobby(.duel)) {
                        ModeTile(title: "Friend Duel", subtitle: "Pass & play", icon: "icon-duel", tone: .gold)
                    }
                    .accessibilityIdentifier("playDuel")
                }
                .buttonStyle(.pressable)

                SectionHeader(title: "Augment Spotlight") {
                    Button("All \(AugmentLibrary.all.count)") { tab = .augments }
                        .font(.system(size: 16))
                        .foregroundStyle(Color(hex: 0x7B897A))
                }
                .padding(.top, 8)

                let spotlight = store.isDemo ? AugmentLibrary.info("ricochetBishops")!
                    : AugmentLibrary.spotlight(dayIndex: Int(Date().timeIntervalSince1970 / 86_400))
                Button { detail = spotlight } label: { SpotlightCard(info: spotlight) }
                    .buttonStyle(.pressable)
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .rootScreen()
        .sheet(item: $detail) { AugmentDetailSheet(info: $0) }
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
                            Label("\(streak) win streak", systemImage: "flame.fill")
                                .symbolRenderingMode(.multicolor)
                                .labelStyle(ButtonLabelStyle())
                        }
                    }
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink2)
                    .padding(.top, 2)
                }
            }
            NavigationLink(value: Route.lobby(.ranked)) {
                Label("Play Ranked", image: "icon-knight")
            }
            .buttonStyle(.primary)
            .accessibilityIdentifier("playRanked")
            Text("\(TimeControl.ranked.longLabel) · 3 augment drafts · King Capture")
                .font(.footnote)
                .foregroundStyle(Palette.ink2)
        }
        .padding(18)
        .cardSurface()
    }
}

struct ModeTile: View {
    let title: String
    let subtitle: String
    let icon: String
    let tone: CardTone

    var body: some View {
        HStack(spacing: 11) {
            Image(icon)
                .renderingMode(.template)
                .foregroundStyle(tone == .gold ? Palette.goldDeep : Palette.sage600)
                .frame(width: 46, height: 46)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(tone == .gold ? Palette.goldTint : Palette.sageTint))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .cardSurface()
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
