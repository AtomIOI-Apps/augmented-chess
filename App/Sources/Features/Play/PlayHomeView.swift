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

                LadderCard(profile: profile)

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
        HStack(spacing: 10) {
            Image(icon)
                .renderingMode(.template)
                .foregroundStyle(tone == .gold ? Palette.goldDeep : Palette.sage600)
                .frame(width: 42, height: 42)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(tone == .gold ? Palette.goldTint : Palette.sageTint))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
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
