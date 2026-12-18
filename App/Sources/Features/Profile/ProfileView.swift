import SwiftUI
import AppCore
import ChessCore

/// Profile tab (mockup 05).
struct ProfileView: View {
    @Environment(AppStore.self) private var store
    @State private var themePage: BoardTheme? = .courtyard
    @Environment(\.hapticsOn) private var hapticsOn
    @State private var equipPulse = 0

    var body: some View {
        let profile = store.profile
        let stats = store.stats
        ScrollView {
            VStack(spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    Wordmark(size: 20)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 14)
                    NavigationLink(value: Route.settings) { GlassIcon(systemImage: "gearshape") }
                        .buttonStyle(.pressable)
                        .accessibilityLabel("Settings")
                        .accessibilityIdentifier("profileSettings")
                }
                .padding(.horizontal, 18)

                ZStack {
                    LaurelWreath().frame(width: 230, height: 210)
                    Avatar(profile: profile, size: 118, ring: 5)
                        .offset(y: -4)
                }
                .overlay(alignment: .bottom) { LevelPill(level: profile.level, size: 14).offset(y: -12) }
                .padding(.top, 10)

                Text(profile.name)
                    .font(Typo.title(34))
                    .foregroundStyle(Palette.sage900)
                    .padding(.top, 2)
                HStack(spacing: 8) {
                    RankBadge(rank: profile.rank, size: 24)
                    Text("\(profile.rank.title) · \(Format.grouped(profile.rating)) Elo").monospacedDigit()
                }
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 16)
                .frame(height: 38)
                .background(Capsule().fill(Palette.goldTint))
                .overlay(Capsule().strokeBorder(Gradients.goldRim, lineWidth: 1.4))
                .padding(.top, 8)

                StatsStrip(stats: stats)
                    .padding(.horizontal, 18)
                    .padding(.top, 22)

                SectionHeader(title: "Board & Piece Themes") {
                    NavigationLink("View All", value: Route.themes)
                        .font(.system(size: 16))
                        .foregroundStyle(Color(hex: 0x7B897A))
                }
                .padding(.horizontal, 18)
                .padding(.top, 22)
                .padding(.bottom, 10)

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
                        .padding(.top, 22)
                        .padding(.bottom, 10)
                    VStack(spacing: 12) {
                        ForEach(store.matches.prefix(4)) { m in MatchRow(match: m, now: store.now()) }
                    }
                    .padding(.horizontal, 18)
                }
            }
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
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
                    HStack(spacing: 5) {
                        AugmentArt(info: info).frame(width: 22, height: 22)
                        Text(info.name).lineLimit(1).minimumScaleFactor(0.65)
                    }
                } else {
                    Text("\u{2014}")
                }
            }
            .frame(maxWidth: .infinity)
            .layoutPriority(1)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 6)
        .cardSurface()
    }

    private var divider: some View { Rectangle().fill(Palette.divider).frame(width: 1, height: 40) }

    private func cell<V: View>(_ title: String, @ViewBuilder value: () -> V) -> some View {
        VStack(spacing: 5) {
            Text(title).font(.system(size: 14)).foregroundStyle(Palette.ink2)
            value().font(.system(size: 19, weight: .semibold)).monospacedDigit().foregroundStyle(Palette.ink)
        }
        .frame(maxWidth: .infinity)
    }
}

struct ThemeCard: View {
    let theme: BoardTheme
    let equipped: Bool
    var width: CGFloat = 174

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
                .padding(.top, equipped ? 12 : 4)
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
