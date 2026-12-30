import SwiftUI
import AppCore
import ChessCore

/// Profile tab (mockup 05).
struct ProfileView: View {
    @Environment(AppStore.self) private var store
    @Environment(AccountSession.self) private var account: AccountSession?
    @State private var themePage: BoardTheme? = .courtyard
    @Environment(\.hapticsOn) private var hapticsOn
    @State private var equipPulse = 0

    var body: some View {
        let profile = store.profile
        let stats = store.stats
        ScrollView {
            VStack(spacing: 0) {
                ZStack(alignment: .leading) {
                    ScreenTitle(title: "Profile")
                        .frame(maxWidth: .infinity)
                    NavigationLink(value: Route.settings) { GlassIcon(systemImage: "gearshape") }
                        .buttonStyle(.pressable)
                        .accessibilityLabel("Settings")
                        .accessibilityIdentifier("profileSettings")
                }
                .padding(.top, 12)
                .padding(.horizontal, 18)

                ZStack {
                    LaurelWreath().frame(width: 152, height: 138)
                    Avatar(profile: profile, size: 82, ring: 4)
                        .offset(y: -3)
                }
                .overlay(alignment: .bottom) { LevelPill(level: profile.level, size: 12).offset(y: -8) }
                .padding(.top, 6)

                Text(profile.name)
                    .font(Typo.title(26))
                    .foregroundStyle(Palette.sage900)
                    .padding(.top, 2)
                if GameMode.rankedEnabled {
                    HStack(spacing: 7) {
                        RankBadge(rank: profile.rank, size: 22)
                        Text("\(profile.rank.title) · \(Format.grouped(profile.rating)) Elo").monospacedDigit()
                    }
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Capsule().fill(Palette.goldTint))
                    .overlay(Capsule().strokeBorder(Gradients.goldRim, lineWidth: 1.4))
                    .padding(.top, 6)
                }

                StatsStrip(stats: stats)
                    .padding(.horizontal, 18)
                    .padding(.top, 16)

                if let account, !account.isSignedIn {
                    AccountCard()
                        .cardSurface(.gold)
                        .padding(.horizontal, 18)
                        .padding(.top, 16)
                }

                SectionHeader(title: "Board & Piece Themes") {
                    NavigationLink("View All", value: Route.themes)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Palette.sage600)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 6)

                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        ForEach(BoardTheme.allCases, id: \.self) { theme in
                            Button {
                                withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) {
                                    store.update { $0.boardTheme = theme.rawValue }
                                }
                                equipPulse += 1
                            } label: {
                                ThemeCard(theme: theme, equipped: profile.boardTheme == theme.rawValue)
                            }
                            .buttonStyle(.pressable)
                            .id(theme)
                        }
                    }
                    .padding(.vertical, 10)
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
                .contentMargins(.horizontal, 18, for: .scrollContent)
                .scrollPosition(id: $themePage, anchor: .leading)
                .sensoryFeedback(.success, trigger: equipPulse) { _, _ in hapticsOn }

                HStack(spacing: 8) {
                    ForEach(BoardTheme.allCases) { t in
                        Circle().fill(t == (themePage ?? .courtyard) ? Palette.sage600 : Color(hex: 0xC6CEC1))
                            .frame(width: 8, height: 8)
                    }
                }
                .animation(.snappy, value: themePage)
                .padding(.top, 4)

                if !store.matches.isEmpty {
                    SectionHeader("Recent Matches")
                        .padding(.horizontal, 18)
                        .padding(.top, 16)
                        .padding(.bottom, 8)
                    VStack(spacing: 12) {
                        ForEach(store.matches.prefix(4)) { m in MatchRow(match: m, now: store.now()) }
                    }
                    .padding(.horizontal, 18)
                }
            }
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .entrance(0)
        .rootScreen()
    }
}

struct StatsStrip: View {
    let stats: CareerStats

    var body: some View {
        HStack(spacing: 0) {
            cell("Win Rate") {
                HStack(spacing: 6) {
                    Text(Format.percent(stats.winRate))
                    Image(systemName: "chart.line.uptrend.xyaxis").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.sage500)
                }
            }
            divider
            cell("Matches") {
                HStack(spacing: 6) {
                    Image(systemName: "flag.2.crossed").font(.system(size: 14)).foregroundStyle(Palette.ink2)
                    Text("\(stats.total)")
                }
            }
            divider
            cell("Top Augment") {
                if let id = stats.topAugment, let info = AugmentLibrary.info(id) {
                    HStack(spacing: 4) {
                        AugmentArt(info: info).frame(width: 20, height: 20)
                        Text(info.name)
                            .font(.system(size: 16, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                } else {
                    Text("\u{2014}")
                }
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 6)
        .cardSurface()
    }

    private var divider: some View { Rectangle().fill(Palette.divider).frame(width: 1, height: 40) }

    private func cell<V: View>(_ title: String, @ViewBuilder value: () -> V) -> some View {
        VStack(spacing: 5) {
            Text(title)
                .font(.system(size: 13.5))
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            value()
                .font(.system(size: 19, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
    }
}

struct ThemeCard: View {
    let theme: BoardTheme
    let equipped: Bool
    var width: CGFloat = 160

    var body: some View {
        VStack(spacing: 0) {
            Image(theme.asset)
                .resizable()
                .scaledToFill()
                .frame(width: width - 16, height: (width - 16) * 0.8)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .bottom) {
                    if equipped {
                        Label("Equipped", systemImage: "checkmark")
                            .labelStyle(ButtonLabelStyle())
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(Capsule().fill(Palette.sage700))
                            .overlay(Capsule().strokeBorder(Gradients.goldRim, lineWidth: 1))
                            .offset(y: 12)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .padding(8)
            Text(theme.title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.top, 12)
                .padding(.bottom, 14)
        }
        .frame(width: width)
        .cardSurface(equipped ? .gold : .ivory, radius: 20, highlighted: equipped)
    }
}

/// S13: board themes (pieces come with the 3D board).
struct ThemesView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 16) {
                ForEach(BoardTheme.allCases) { theme in
                    Button {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) {
                            store.update { $0.boardTheme = theme.rawValue }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            ThemeCard(theme: theme, equipped: store.profile.boardTheme == theme.rawValue, width: 168)
                            Text(theme.blurb).font(.footnote).foregroundStyle(Palette.ink2)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 6)
                        }
                    }
                    .buttonStyle(.pressable)
                }
            }
            .padding(18)
        }
        .pushedScreen("Themes")
    }
}
