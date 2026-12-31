import SwiftUI
import AppCore
import ChessCore

/// S3: pick any bot, a time control and augments or classic chess. Unrated. Edits the remembered
/// casual setup, so the Play hub's one-tap button repeats it.
struct CasualSetupView: View {
    let onStart: (MatchSetup) -> Void

    @Environment(AppStore.self) private var store

    private var prefs: CasualPrefs { store.profile.prefs.casual }
    private var bot: BotProfile { prefs.bot }
    private var timeControl: TimeControl { prefs.timeControl }
    private var draftStyle: DraftStyle { prefs.draftStyle }
    private var sideBinding: Binding<SidePreference> {
        Binding(get: { prefs.side }, set: { side in store.updatePrefs { $0.casual.side = side } })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                label("Opponent", trailing: "\(BotRoster.all.count) bots")
                // Only a tap chooses a bot. Scrolling must not: the end cards can never be in the centre.
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 12) {
                            ForEach(BotRoster.all) { b in
                                Button {
                                    withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                                        store.updatePrefs { $0.casual.botID = b.id }
                                        proxy.scrollTo(b.id, anchor: .center)
                                    }
                                } label: {
                                    BotCard(bot: b, selected: b.id == prefs.botID)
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
                    .sensoryFeedback(.selection, trigger: prefs.botID)
                    .onAppear { proxy.scrollTo(prefs.botID, anchor: .center) }
                    .task { proxy.scrollTo(prefs.botID, anchor: .center) }
                }

                label("Time Control", trailing: timeControl.kind)
                FadingScrollRow {
                    ForEach(TimeControl.presets) { tc in
                        Chip(title: tc.label, selected: tc == timeControl) {
                            withAnimation(.snappy) { store.updatePrefs { $0.casual.timeControl = tc } }
                        }
                    }
                }

                if AppFeatures.augmentDrafts {
                label("Game", trailing: nil)
                GameKindPicker().padding(.horizontal, 18)
                }

                if AppFeatures.augmentDrafts, store.profile.prefs.kind == .augmented {
                label("Draft Style", trailing: nil)
                VStack(spacing: 0) {
                    ForEach(Array(DraftStyle.allCases.enumerated()), id: \.element) { i, style in
                        if i > 0 { Divider().overlay(Palette.divider).padding(.leading, 52) }
                        Button {
                            withAnimation(.snappy) { store.updatePrefs { $0.casual.draftStyle = style } }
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
                        .buttonStyle(.pressable)
                        .disabled(!style.isAvailable)
                        .opacity(style.isAvailable ? 1 : 0.6)
                    }
                }
                .cardSurface()
                .padding(.horizontal, 18)
                }

                label("Play As", trailing: nil)
                PillSegmented(options: SidePreference.allCases, selection: sideBinding, compact: true) { $0.title }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
            }
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom) {
            PinnedAction {
                onStart(QuickStart.setup(for: .casual, prefs: store.profile.prefs, profile: store.profile,
                                         augments: AppFeatures.augmentDrafts))
            } label: {
                Label("Play \(bot.name)", image: "icon-knight")
            }
            .accessibilityIdentifier("sheetPlay")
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

/// Augmented or classic chess: one choice for bots and friends, kept in the profile.
struct GameKindPicker: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        PillSegmented(options: GameKind.allCases,
                      selection: Binding(get: { store.profile.prefs.kind },
                                         set: { kind in store.updatePrefs { $0.kind = kind } }),
                      compact: true) { $0.title }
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
