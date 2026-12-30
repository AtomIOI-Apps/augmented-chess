import SwiftUI
import AppCore

extension EnvironmentValues {
    /// Opens the drawer with every screen of the app.
    @Entry var openMenu: @MainActor () -> Void = {}
}

/// The player's crest at the top left of every main screen. It opens the drawer.
struct MenuButton: View {
    var size: CGFloat = 40
    var showLevel = false
    @Environment(AppStore.self) private var store
    @Environment(\.openMenu) private var openMenu

    var body: some View {
        Button { openMenu() } label: {
            Avatar(profile: store.profile, size: size, ring: 2.5, showLevel: showLevel)
                .contentShape(Circle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Menu")
        .accessibilityIdentifier("menuButton")
    }
}

/// Slides in from the left over the screen it was opened on. A tap beside it, a swipe to the left or
/// a choice closes it.
struct MenuDrawer: View {
    @Binding var isOpen: Bool
    @Binding var tab: AppTab
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How far a finger has pushed it back out, 0 or less.
    @GestureState private var push: CGFloat = 0

    var body: some View {
        GeometryReader { g in
            let width = min(310, g.size.width * 0.8)
            ZStack(alignment: .leading) {
                if isOpen {
                    Color.black.opacity(0.32)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { close() }
                        .accessibilityElement()
                        .accessibilityLabel("Close menu")
                        .accessibilityIdentifier("menuClose")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { close() }
                        .transition(.opacity)
                    panel
                        .frame(width: width)
                        .accessibilityElement(children: .contain)
                        .accessibilityAction(.escape) { close() }
                        .offset(x: push)
                        .simultaneousGesture(DragGesture(minimumDistance: 12)
                            .updating($push) { value, push, _ in
                                // An up or down drag scrolls the list.
                                guard push < 0 || abs(value.translation.width) > abs(value.translation.height) else { return }
                                push = min(0, value.translation.width)
                            }
                            .onEnded { value in
                                let end = value.predictedEndTranslation
                                if end.width < -width / 2, abs(end.width) > abs(end.height) { close() }
                            })
                        .transition(reduceMotion ? .opacity : .move(edge: .leading))
                        // Otherwise the shade is drawn over the drawer while both leave.
                        .zIndex(1)
                }
            }
        }
        .animation(reduceMotion ? Motion.fade : Motion.settle, value: isOpen)
        .animation(reduceMotion ? nil : Motion.settle, value: push == 0)
    }

    private var panel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 14) {
                    Avatar(profile: store.profile, size: 58, ring: 3, showLevel: true)
                    Text(store.profile.name)
                        .font(Typo.title(22))
                        .foregroundStyle(Palette.sage900)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                }
                .padding(.horizontal, 10)
                .padding(.top, 14)
                .padding(.bottom, 24)
                .accessibilityElement(children: .combine)

                // A swipe that starts on a row must not pick it.
                ForEach(AppTab.allCases, id: \.self) { row($0) }
                    .disabled(push < 0)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .background {
            UnevenRoundedRectangle(bottomTrailingRadius: 28, topTrailingRadius: 28, style: .continuous)
                .fill(LinearGradient(colors: [Palette.parchmentTop, Palette.parchmentDeep],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .trailing) {
                    UnevenRoundedRectangle(bottomTrailingRadius: 28, topTrailingRadius: 28, style: .continuous)
                        .strokeBorder(Palette.hairline, lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.22), radius: 22, x: 6)
                .ignoresSafeArea()
        }
    }

    private func row(_ item: AppTab) -> some View {
        let current = item == tab
        return Button {
            tab = item
            close()
        } label: {
            HStack(spacing: 14) {
                item.icon
                    .foregroundStyle(current ? Palette.sage700 : Palette.goldDeep)
                    .frame(width: 30)
                Text(item.title)
                    .font(.body.weight(current ? .semibold : .medium))
                    .foregroundStyle(current ? Palette.sage900 : Palette.ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 54)
            .background(Capsule().fill(current ? Palette.sageTint : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(current ? .isSelected : [])
        .accessibilityIdentifier("menu-\(item.rawValue)")
    }

    private func close() { isOpen = false }
}

extension AppTab {
    var title: String { rawValue.capitalized }

    @ViewBuilder
    var icon: some View {
        switch self {
        case .play: Image("tab-pawn").renderingMode(.template)
        case .augments: Image("tab-augments").renderingMode(.template)
        case .history: Image("tab-history").renderingMode(.template)
        case .profile: Image("tab-profile").renderingMode(.template)
        case .settings: Image(systemName: "gearshape").font(.system(size: 21, weight: .medium))
        }
    }
}
