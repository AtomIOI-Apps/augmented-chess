import SwiftUI
import AppCore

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
