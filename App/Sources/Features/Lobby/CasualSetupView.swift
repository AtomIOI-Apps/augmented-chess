import SwiftUI
import AppCore
import ChessCore

enum SideChoice: String, CaseIterable, Hashable {
    case white, random, black
    var title: String { rawValue.capitalized }
}

/// S3: pick any bot, a time control and a draft style. Unrated.
struct CasualSetupView: View {
    let onStart: (MatchSetup) -> Void

    @Environment(AppStore.self) private var store
    @State private var botID: String? = "elena"
    @State private var timeControl: TimeControl = .blitz5
    @State private var draftStyle: DraftStyle = .classic
    @State private var side: SideChoice = .random

    private var bot: BotProfile { BotRoster.bot(id: botID ?? "elena") ?? BotRoster.all[3] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                label("Opponent", trailing: "\(BotRoster.all.count) bots")
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 12) {
                            ForEach(BotRoster.all) { b in
                                Button {
                                    withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                                        botID = b.id
                                        proxy.scrollTo(b.id, anchor: .center)
                                    }
                                } label: {
                                    BotCard(bot: b, selected: b.id == botID)
                                }
                                .buttonStyle(.pressable)
                                .id(b.id)
                                .accessibilityIdentifier("bot-\(b.id)")
                            }
                        }
                        .padding(.vertical, 8)
                        .scrollTargetLayout()
                    }
                    .scrollIndicators(.hidden)
                    .scrollTargetBehavior(.viewAligned)
                    .contentMargins(.horizontal, 18, for: .scrollContent)
                    .scrollPosition(id: $botID, anchor: .center)
                    .sensoryFeedback(.selection, trigger: botID)
                    .onAppear { proxy.scrollTo(botID ?? "elena", anchor: .center) }
                    .task { proxy.scrollTo(botID ?? "elena", anchor: .center) }
                }

                label("Time Control", trailing: timeControl.kind)
                FadingScrollRow {
                    ForEach(TimeControl.presets) { tc in
                        Chip(title: tc.label, selected: tc == timeControl) {
                            withAnimation(.snappy) { timeControl = tc }
                        }
                    }
                }

                if AppFeatures.augmentDrafts {
                label("Draft Style", trailing: nil)
                VStack(spacing: 0) {
                    ForEach(Array(DraftStyle.allCases.enumerated()), id: \.element) { i, style in
                        if i > 0 { Divider().overlay(Palette.divider).padding(.leading, 52) }
                        Button {
                            withAnimation(.snappy) { draftStyle = style }
                        } label: {
                            HStack(spacing: 12) {
                                RadioDot(on: style == draftStyle)
                                Text(style.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.ink)
                                if !style.isAvailable { ComingSoonTag() }
                                Spacer()
                                HStack(spacing: 3) { ForEach(Array(style.tiers.enumerated()), id: \.offset) { _, t in TierGem(tier: t, size: 18) } }
                            }
                            .padding(.horizontal, 16)
                            .frame(height: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!style.isAvailable)
                        .opacity(style.isAvailable ? 1 : 0.6)
                    }
                }
                .cardSurface()
                .padding(.horizontal, 18)
                }

                label("Play As", trailing: nil)
                PillSegmented(options: SideChoice.allCases, selection: $side, compact: true) { $0.title }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
            }
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom) {
            PinnedAction {
                onStart(MatchSetup(mode: .casual, opponent: bot, opponentName: bot.name, playerName: store.profile.name,
                                   timeControl: timeControl, draftStyle: draftStyle,
                                   playedWhite: side == .random ? Bool.random() : side == .white,
                                   augmentsEnabled: AppFeatures.augmentDrafts))
            } label: {
                Label("Play \(bot.name)", image: "icon-knight")
            }
            .accessibilityIdentifier("playCasualStart")
        }
    }

    private func label(_ title: String, trailing: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(Typo.section).foregroundStyle(Palette.sage900)
            Spacer()
            if let trailing { Text(trailing).font(.subheadline).foregroundStyle(Palette.ink2) }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }
}

struct RadioDot: View {
    let on: Bool
    var body: some View {
        Circle()
            .strokeBorder(on ? Palette.sage600 : Color(hex: 0xCFC7B5), lineWidth: on ? 7 : 2)
            .frame(width: 24, height: 24)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: on)
    }
}

struct BotCard: View {
    let bot: BotProfile
    let selected: Bool

    var body: some View {
        VStack(spacing: 6) {
            Avatar(bot: bot, size: 58, ring: 2.5)
            Text(bot.name)
                .font(.system(size: 15.5, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(Format.grouped(bot.rating)).font(.system(size: 13)).monospacedDigit().foregroundStyle(Palette.ink2)
            StrengthPips(filled: bot.strength)
        }
        .padding(.vertical, 9)
        .frame(width: 112)
        .cardSurface(selected ? .gold : .ivory, radius: 20, highlighted: selected)
        .overlay(alignment: .topTrailing) {
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Palette.sage600))
                    .padding(7)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .offset(y: selected ? -4 : 0)
        .id(bot.id)
    }
}
