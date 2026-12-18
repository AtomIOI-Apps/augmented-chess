import SwiftUI
import AppCore
import ChessCore

enum LobbyMode: String, Hashable, CaseIterable {
    case ranked, casual, duel
    var title: String {
        switch self {
        case .ranked: "Ranked"
        case .casual: "Casual"
        case .duel: "Friend Duel"
        }
    }
}

/// What the lobby hands to the game once a match is set up.
struct MatchSetup: Identifiable, Hashable {
    let id = UUID()
    var mode: GameMode
    var opponent: BotProfile?
    var opponentName: String
    var playerName: String
    var timeControl: TimeControl
    var draftStyle: DraftStyle
}

/// Match Lobby (mockup 01): Ranked search, Casual bot picker, Friend Duel setup.
struct LobbyView: View {
    @State private var mode: LobbyMode
    @State private var starting: MatchSetup?

    init(initial: LobbyMode) {
        _mode = State(initialValue: initial)
    }

    var body: some View {
        VStack(spacing: 0) {
            PillSegmented(options: LobbyMode.allCases, selection: $mode) { $0.title }
                .padding(.horizontal, 18)
                .padding(.top, 8)
            Group {
                switch mode {
                case .ranked: RankedSearchView { starting = $0 }
                case .casual: CasualSetupView { starting = $0 }
                case .duel: DuelSetupView { starting = $0 }
                }
            }
            .frame(maxHeight: .infinity)
            .transition(.opacity.combined(with: .scale(scale: 0.98)))
            .animation(.easeInOut(duration: 0.25), value: mode)
        }
        .pushedScreen("Match Lobby")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route.settings) {
                    Image(systemName: "gearshape").foregroundStyle(Palette.goldDeep)
                }
                .accessibilityLabel("Settings")
            }
        }
        .fullScreenCover(item: $starting) { setup in
            GameLaunchPlaceholder(setup: setup)
        }
    }
}

/// Stand-in until the 3D board lands in the next build.
struct GameLaunchPlaceholder: View {
    let setup: MatchSetup
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image("knight-medallion").resizable().frame(width: 150, height: 150)
            ScreenTitle(title: "vs \(setup.opponentName)", subtitle: setup.timeControl.longLabel)
            Text("The 3D board arrives in the next build.")
                .font(.body)
                .foregroundStyle(Palette.ink2)
            Spacer()
            Button("Back to Lobby") { dismiss() }
                .buttonStyle(.secondary)
                .padding(.horizontal, 40)
                .padding(.bottom, 30)
        }
        .frame(maxWidth: .infinity)
        .background(ParchmentBackground())
    }
}

/// Small frosted chip: "Time Control: 5+3 Blitz • King Capture".
struct InfoChip: View {
    let systemImage: String
    let text: String

    var body: some View {
        Label(text, systemImage: systemImage)
            .labelStyle(ButtonLabelStyle(iconColor: Palette.ink2))
            .font(.system(size: 16))
            .monospacedDigit()
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 16)
            .frame(height: 42)
            .background(Capsule().fill(Color(hex: 0xFCFAF6)))
            .overlay(Capsule().strokeBorder(Color.white, lineWidth: 1))
            .shadow(color: Palette.shadow.opacity(0.1), radius: 8, y: 4)
    }
}

/// Bottom-pinned primary action over a parchment fade.
struct PinnedAction<Label: View>: View {
    let action: () -> Void
    @ViewBuilder var label: Label

    var body: some View {
        Button(action: action) { label }
            .buttonStyle(.primary)
            .padding(.horizontal, 18)
            .padding(.top, 26)
            .padding(.bottom, 8)
            .background {
                LinearGradient(stops: [.init(color: Palette.parchmentDeep.opacity(0), location: 0),
                                       .init(color: Palette.parchmentDeep.opacity(0.94), location: 0.4),
                                       .init(color: Palette.parchmentDeep, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            }
    }
}
