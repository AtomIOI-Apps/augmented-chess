import SwiftUI
import AppCore
import ChessCore

/// S4: pass-and-play on one phone.
struct DuelSetupView: View {
    let onStart: (MatchSetup) -> Void

    @Environment(AppStore.self) private var store
    private var duel: DuelPrefs { store.profile.prefs.duel }
    private var timeControl: TimeControl { duel.timeControl }
    private var whiteName: Binding<String> {
        Binding(get: { duel.whiteName }, set: { v in store.updatePrefs { $0.duel.whiteName = v } })
    }
    private var blackName: Binding<String> {
        Binding(get: { duel.blackName }, set: { v in store.updatePrefs { $0.duel.blackName = v } })
    }
    @State private var swapSpin = 0.0
    @FocusState private var focused: Bool

    private let choices: [TimeControl] = [.blitz3, .blitz5, .rapid10, .untimed]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 6) {
                    HStack(spacing: 14) {
                        Image("two-pawns").resizable().scaledToFit().frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Pass & Play").font(.system(size: 19, weight: .semibold)).foregroundStyle(Palette.ink)
                            Text("Two players, one phone").font(.subheadline).foregroundStyle(Palette.ink2)
                        }
                        Spacer()
                    }
                    .padding(.bottom, 6)
                    nameRow(white: true, text: whiteName, placeholder: store.profile.name.isEmpty ? "Player 1 name" : store.profile.name)
                    HStack(spacing: 10) {
                        Rectangle().fill(Palette.divider).frame(height: 1)
                        GlassIconButton(systemImage: "arrow.up.arrow.down", tint: Palette.sage600, size: 40) {
                            withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) {
                                let white = duel.whiteName.isEmpty ? store.profile.name : duel.whiteName
                                store.updatePrefs {
                                    $0.duel.whiteName = $0.duel.blackName
                                    $0.duel.blackName = white
                                }
                                swapSpin += 180
                            }
                        }
                        .rotationEffect(.degrees(swapSpin))
                        .accessibilityLabel("Swap sides")
                        Rectangle().fill(Palette.divider).frame(height: 1)
                    }
                    nameRow(white: false, text: blackName, placeholder: "Player 2 name")
                }
                .padding(16)
                .cardSurface()
                .padding(.horizontal, 18)
                .padding(.top, 12)

                Text("Time Control").font(Typo.section).foregroundStyle(Palette.sage900)
                    .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 8)
                HStack(spacing: 8) {
                    ForEach(choices) { tc in
                        Chip(title: tc.minutes == nil ? "Untimed" : tc.label, selected: tc == timeControl) {
                            withAnimation(.snappy) { store.updatePrefs { $0.duel.timeControl = tc } }
                        }
                    }
                }
                .padding(.horizontal, 18)

                VStack(spacing: 0) {
                    toggleRow("Hide board between turns",
                              AppFeatures.augmentDrafts
                                  ? "Pass-the-phone screen on every turn. Augment picks are always hidden."
                                  : "Pass-the-phone screen on every turn until the next player taps to reveal.",
                              \.passAndPlayCurtain)
                    Divider().overlay(Palette.divider).padding(.leading, 16)
                    toggleRow("Turn board to the player", "The camera swings to whoever moves next.", \.turnBoardToPlayer)
                }
                .cardSurface()
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 18)
            }
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            PinnedAction {
                focused = false
                onStart(QuickStart.setup(for: .duel, prefs: store.profile.prefs, profile: store.profile,
                                         augments: AppFeatures.augmentDrafts))
            } label: {
                Label("Start Duel", image: "icon-duel")
            }
            .accessibilityIdentifier("sheetPlay")
        }
    }

    private func nameRow(white: Bool, text: Binding<String>, placeholder: String) -> some View {
        HStack(spacing: 12) {
            Text(white ? "\u{2654}\u{FE0E}" : "\u{265A}\u{FE0E}")
                .font(.system(size: 25, weight: .medium))
                .foregroundStyle(white ? Palette.ink : Color(hex: 0xF3EEE2))
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(white ? Color(hex: 0xFBF6EA) : Color(hex: 0x3A3833)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline, lineWidth: white ? 1 : 0))
            HStack {
                TextField("", text: text, prompt: Text(placeholder).foregroundStyle(Palette.ink2.opacity(0.75)))
                    .font(.system(size: 17))
                    .foregroundStyle(Palette.ink)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($focused)
                Image(systemName: "pencil").foregroundStyle(Palette.ink2.opacity(0.7))
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.field))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline.opacity(0.7), lineWidth: 1))
        }
    }

    private func toggleRow(_ title: String, _ subtitle: String, _ key: WritableKeyPath<GameSettings, Bool>) -> some View {
        Toggle(isOn: Binding(get: { store.profile.settings[keyPath: key] },
                             set: { v in store.update { $0.settings[keyPath: key] = v } })) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 16.5, weight: .semibold)).foregroundStyle(Palette.ink)
                Text(subtitle).font(.footnote).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(Palette.sage600)
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }
}
