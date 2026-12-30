import SwiftUI

// Crownforge design system (light): warm parchment, sage forest actions, burnished gold
// accents. Values come from the approved mockups and the Stitch-generated design system.

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

enum Palette {
    // Ground
    static let parchment = Color(hex: 0xFAF6ED)
    static let parchmentTop = Color(hex: 0xFFFDF8)
    static let parchmentDeep = Color(hex: 0xF2ECDF)
    static let card = Color(hex: 0xFDFBF6)
    static let field = Color(hex: 0xF2EFE6)
    static let track = Color(hex: 0xECE8DD)
    static let hairline = Color(hex: 0xC59B38, opacity: 0.34)
    static let divider = Color(hex: 0xCEAE6E, opacity: 0.30)

    // Ink
    static let ink = Color(hex: 0x2B2720)
    static let titleInk = Color(hex: 0x3A342A)
    static let ink2 = Color(hex: 0x6B665A)
    static let ink3 = Color(hex: 0x9C978A)
    /// Text on the dark ground of the draft.
    static let draftText = Color(hex: 0xFFFAF0)

    // Sage forest
    static let sage900 = Color(hex: 0x304936)
    static let sage700 = Color(hex: 0x415C47)
    static let sage600 = Color(hex: 0x59755E)
    static let sage500 = Color(hex: 0x6B8A72)
    static let sage400 = Color(hex: 0x87A58C)
    static let sageTint = Color(hex: 0xE2EBE1)

    // Burnished gold
    static let gold = Color(hex: 0xC59B38)
    static let goldLight = Color(hex: 0xEAC16F)
    static let goldPale = Color(hex: 0xF6D88E)
    static let goldDeep = Color(hex: 0x9A7A40)
    static let goldInk = Color(hex: 0x7C5800)
    static let goldTint = Color(hex: 0xFDF5E2)
    static let goldRim = Color(hex: 0xD9C085)
    /// An outline that stands out from parchment by more than 3 : 1.
    static let outline = Color(hex: 0x8A7A52)

    // States
    static let teal = Color(hex: 0x5EC4AE)
    static let success = Color(hex: 0x2E6F4E)
    static let successTint = Color(hex: 0xDDF0E4)
    static let loss = Color(hex: 0xA33D2E)
    static let lossTint = Color(hex: 0xFBE3DC)
    static let shadow = Color(hex: 0x6E5424)

    // Tiers
    static let silverInk = Color(hex: 0x6E7378)
}

enum Gradients {
    static let gold = LinearGradient(colors: [Color(hex: 0xF6D88E), Color(hex: 0xD3A852), Color(hex: 0xA97F38)],
                                     startPoint: .top, endPoint: .bottom)
    static let goldText = LinearGradient(colors: [Color(hex: 0xE0BD72), Color(hex: 0xBC9047), Color(hex: 0x8E6C34)],
                                         startPoint: .top, endPoint: .bottom)
    static let goldRim = LinearGradient(colors: [Color(hex: 0xF3DCA0), Color(hex: 0xC69A4E), Color(hex: 0xE8C982)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let sageButton = LinearGradient(colors: [Color(hex: 0x87A58C), Color(hex: 0x5C7C64)],
                                           startPoint: .top, endPoint: .bottom)
    /// White text on it keeps a contrast of 5 : 1 or more.
    static let sageButtonDeep = LinearGradient(colors: [Palette.sage600, Palette.sage700], startPoint: .top, endPoint: .bottom)
    static let rating = LinearGradient(stops: [
        .init(color: Color(hex: 0x5E7B5C), location: 0),
        .init(color: Color(hex: 0x8FA77F), location: 0.62),
        .init(color: Color(hex: 0xE9CB7A), location: 0.9),
        .init(color: Color(hex: 0xF7DA8A), location: 1),
    ], startPoint: .leading, endPoint: .trailing)
    static let prismatic = LinearGradient(colors: [Color(hex: 0xFBDDEB), Color(hex: 0xE2E3FB), Color(hex: 0xD9F2EA), Color(hex: 0xFBF0D6)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// Type roles. Titles use Playfair Display, ceremony words Cinzel, everything else SF Pro so
/// text scales with Dynamic Type and reads like a native app.
enum Typo {
    static func title(_ size: CGFloat = 30) -> Font { .custom("PlayfairDisplay-Bold", size: size, relativeTo: .title) }
    static func display(_ size: CGFloat) -> Font { .custom("PlayfairDisplay-Bold", size: size, relativeTo: .largeTitle) }
    static func italic(_ size: CGFloat) -> Font { .custom("PlayfairDisplay-MediumItalic", size: size, relativeTo: .title3) }
    static func wordmark(_ size: CGFloat = 21) -> Font { .custom("Cinzel-Bold", size: size, relativeTo: .title3) }
    static func ceremony(_ size: CGFloat) -> Font { .custom("Cinzel-ExtraBold", size: size, relativeTo: .largeTitle) }

    static let section = Font.system(.title3, weight: .semibold)
    static let cardTitle = Font.system(.headline)
    static let caps = Font.system(.caption, weight: .semibold)
}

extension View {
    /// Small uppercase caption ("RANKED · SEASON 1").
    func capsStyle(_ color: Color = Palette.ink2) -> some View {
        font(Typo.caps).tracking(1.1).textCase(.uppercase).foregroundStyle(color)
    }
}

extension EnvironmentValues {
    /// Mirrors Settings → Haptics so controls can skip feedback.
    @Entry var hapticsOn: Bool = true
}
