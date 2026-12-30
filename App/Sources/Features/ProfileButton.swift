import SwiftUI
import AppCore

/// The player's picture beside the menu button on the start screen. It opens the profile.
struct ProfileButton: View {
    var size: CGFloat = 41
    @Environment(AppStore.self) private var store
    @Environment(\.openTab) private var openTab

    var body: some View {
        Button { openTab(.profile) } label: {
            Avatar(profile: store.profile, size: size, ring: 2.5)
                .contentShape(Circle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Profile")
        .accessibilityIdentifier("profileButton")
    }
}
