import SwiftUI
import AppCore
import ChessCore

/// S8: native grouped list in the Crownforge palette.
struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var name = ""

    var body: some View {
        List {
            Section {
                NavigationLink(value: Route.themes) {
                    row("Theme", icon: "square.grid.3x3.fill", tile: Palette.sage500) {
                        Text(BoardTheme(rawValue: store.profile.boardTheme)?.title ?? "").foregroundStyle(Palette.ink2)
                    }
                }
                row("View", icon: "cube", tile: Palette.gold) {
                    Picker("View", selection: setting(\.boardView)) {
                        ForEach(BoardView.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                }
                toggle("Show legal moves", icon: "eye", tile: Palette.sage500, \.showLegalMoves)
                toggle("Coordinates", icon: "character", tile: Color(hex: 0xA89E8A), \.showCoordinates)
            } header: { header("Board") }

            Section {
                toggle("Confirm before moving", icon: "checkmark", tile: Palette.sage500, \.confirmMoves)
                toggle("Auto-promote to Queen", icon: "crown.fill", tile: Palette.gold, \.autoQueen)
            } header: { header("Moves") }

            Section {
                row("Sound", icon: "speaker.wave.2.fill", tile: Palette.gold) {
                    Slider(value: setting(\.soundVolume), in: 0...1).frame(width: 170)
                }
                toggle("Haptics", icon: "waveform", tile: Color(hex: 0xA89E8A), \.haptics)
            } header: { header("Feel") }

            Section {
                row("Name", icon: "person.fill", tile: Palette.sage500) {
                    TextField("Name", text: $name)
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(Palette.ink2)
                        .submitLabel(.done)
                        .onSubmit(saveName)
                        .frame(maxWidth: 170)
                }
                NavigationLink(value: Route.licenses) {
                    row("About & Licenses", icon: "info", tile: Color(hex: 0xA89E8A)) {
                        Text(Bundle.main.versionLabel).foregroundStyle(Palette.ink2).monospacedDigit()
                    }
                }
            } header: { header("Profile") }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .listRowBackground(Palette.card)
        .tint(Palette.sage600)
        .pushedScreen("Settings")
        .onAppear { name = store.profile.name }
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

    private func header(_ title: String) -> some View {
        Text(title).capsStyle().padding(.leading, -4)
    }

    private func row<Trailing: View>(_ title: String, icon: String, tile: Color, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            IconTile(systemImage: icon, color: tile)
            Text(title).font(.system(size: 16.5)).foregroundStyle(Palette.ink)
            Spacer(minLength: 8)
            trailing()
        }
        .listRowBackground(Palette.card)
    }

    private func toggle(_ title: String, icon: String, tile: Color, _ key: WritableKeyPath<GameSettings, Bool>) -> some View {
        Toggle(isOn: setting(key)) {
            HStack(spacing: 12) {
                IconTile(systemImage: icon, color: tile)
                Text(title).font(.system(size: 16.5)).foregroundStyle(Palette.ink)
            }
        }
        .listRowBackground(Palette.card)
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
        ("Chess pieces", "\u{201C}Chess Set\u{201D} 3D model by Riley Queen, Poly Haven. CC0 1.0."),
        ("Playfair Display", "Copyright 2017 The Playfair Display Project Authors. SIL Open Font License 1.1."),
        ("Cinzel", "Copyright 2020 The Cinzel Project Authors. SIL Open Font License 1.1."),
    ]

    var body: some View {
        List {
            Section {
                VStack(spacing: 6) {
                    Wordmark(size: 18)
                    Text("Version \(Bundle.main.versionLabel)").font(.footnote).foregroundStyle(Palette.ink2)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .listRowBackground(Color.clear)
            }
            Section {
                ForEach(items, id: \.0) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.0).font(.headline).foregroundStyle(Palette.ink)
                        Text(item.1).font(.subheadline).foregroundStyle(Palette.ink2)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Palette.card)
                }
            } header: { Text("Credits").capsStyle() }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .pushedScreen("About")
    }
}
