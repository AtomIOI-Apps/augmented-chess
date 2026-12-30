import SwiftUI
import AppCore
import ChessCore

/// S8: grouped cards in the Crownforge palette.
struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(AccountSession.self) private var account: AccountSession?
    @Environment(\.sound) private var sound
    @State private var name = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if account != nil {
                    section("Account") { AccountCard() }
                }

                section("Board") {
                    NavigationLink(value: Route.themes) {
                        row("Theme", icon: "square.grid.3x3.fill", tile: Palette.sage500) {
                            HStack(spacing: 6) {
                                Text(BoardTheme(rawValue: store.profile.boardTheme)?.title ?? "")
                                    .foregroundStyle(Palette.ink2)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Palette.ink3)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    divider
                    row("View", icon: "cube", tile: Palette.gold) {
                        PillSegmented(options: BoardView.allCases, selection: setting(\.boardView), compact: true) { $0.title }
                            .frame(width: 168)
                    }
                    if AppFeatures.boardEffects {
                        divider
                        row("3D effects", icon: "sparkles", tile: Palette.sage500) {
                            PillSegmented(options: EffectSetting.allCases, selection: setting(\.effects), compact: true) { $0.title }
                                .frame(width: 168)
                        }
                    }
                    divider
                    toggle("Show legal moves", icon: "eye", tile: Palette.sage500, \.showLegalMoves)
                    divider
                    toggle("Coordinates", icon: "character", tile: Color(hex: 0xA89E8A), \.showCoordinates)
                }

                section("Moves") {
                    toggle("Confirm before moving", icon: "checkmark", tile: Palette.sage500, \.confirmMoves)
                    divider
                    toggle("Auto-promote to Queen", icon: "crown.fill", tile: Palette.gold, \.autoQueen)
                }

                section("Feel") {
                    row("Sound", icon: "speaker.wave.2.fill", tile: Palette.gold) {
                        Slider(value: setting(\.soundVolume), in: 0...1, onEditingChanged: { editing in
                            // Preview the new level on release.
                            guard !editing else { return }
                            sound?.volume = Float(store.profile.settings.soundVolume)
                            sound?.play(.tap)
                        })
                            .tint(Palette.sage600)
                            .frame(width: 164)
                    }
                    divider
                    toggle("Haptics", icon: "waveform", tile: Color(hex: 0xA89E8A), \.haptics)
                }

                section("Profile") {
                    row("Name", icon: "person.fill", tile: Palette.sage500) {
                        TextField("Name", text: $name)
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(Palette.ink2)
                            .submitLabel(.done)
                            .onSubmit(saveName)
                            .frame(maxWidth: 170)
                    }
                    divider
                    NavigationLink(value: Route.licenses) {
                        row("About & Licenses", icon: "info", tile: Color(hex: 0xA89E8A)) {
                            HStack(spacing: 6) {
                                Text(Bundle.main.versionLabel)
                                    .foregroundStyle(Palette.ink2)
                                    .monospacedDigit()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Palette.ink3)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .tint(Palette.sage600)
        .pushedScreen("Settings")
        .onAppear { name = store.profile.name }
        // Signing in or out can bring another name.
        .onChange(of: store.profile.name) { _, new in name = new }
        .onDisappear(perform: saveName)
        .accessibilityIdentifier("settingsList")
    }

    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        store.update { $0.name = String(trimmed.prefix(18)) }
    }

    private func setting<T>(_ key: WritableKeyPath<GameSettings, T>) -> Binding<T> {
        Binding(get: { store.profile.settings[keyPath: key] },
                set: { v in store.update { $0.settings[keyPath: key] = v } })
    }

    private var divider: some View {
        Divider().overlay(Palette.divider).padding(.leading, 56)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).capsStyle().padding(.leading, 6)
            VStack(spacing: 0) { content() }
                .cardSurface(radius: 20)
        }
    }

    private func row<Trailing: View>(_ title: String, icon: String, tile: Color, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            IconTile(systemImage: icon, color: tile)
            Text(title).font(.system(size: 16.5)).foregroundStyle(Palette.ink)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
    }

    private func toggle(_ title: String, icon: String, tile: Color, _ key: WritableKeyPath<GameSettings, Bool>) -> some View {
        Toggle(isOn: setting(key)) {
            HStack(spacing: 12) {
                IconTile(systemImage: icon, color: tile)
                Text(title).font(.system(size: 16.5)).foregroundStyle(Palette.ink)
            }
        }
        .tint(Palette.sage600)
        .padding(.horizontal, 14)
        .frame(minHeight: 54)
    }
}

struct IconTile: View {
    let systemImage: String
    let color: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color.gradient))
    }
}

extension Bundle {
    var versionLabel: String {
        let v = object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }
}

struct LicensesView: View {
    private let items: [(String, String)] = [
        ("Chess pieces", "Original 3D models, generated for Augmented Chess by its own scripts. No third-party models."),
        ("Playfair Display", "Copyright 2017 The Playfair Display Project Authors. SIL Open Font License 1.1."),
        ("Cinzel", "Copyright 2020 The Cinzel Project Authors. SIL Open Font License 1.1."),
        ("Sound effects", "Original, generated for Augmented Chess by its own synthesizer script. No third-party audio."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 6) {
                    Wordmark(size: 18)
                    Text("Version \(Bundle.main.versionLabel)").font(.footnote).foregroundStyle(Palette.ink2)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Credits").capsStyle().padding(.leading, 6)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                            if i > 0 { Divider().overlay(Palette.divider).padding(.leading, 16) }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.0).font(.headline).foregroundStyle(Palette.ink)
                                Text(item.1).font(.subheadline).foregroundStyle(Palette.ink2)
                            }
                            .padding(16)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardSurface(radius: 20)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .pushedScreen("About")
    }
}
