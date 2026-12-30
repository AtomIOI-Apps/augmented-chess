import Foundation

/// Build-time switches for features that aren't ready to ship.
enum AppFeatures {
    /// Augment drafts in live matches. On: Classic drafts the playable starter augments, other
    /// draft styles and unplayable catalog entries show a "Coming soon" tag.
    static let augmentDrafts = true
    /// Online friend duels. Off until the match screen lands; `-uiTestOnline` turns it on.
    static let onlineDuel = true
    /// Sign in with Apple and the player's data on every phone. Needs a server with accounts turned on.
    static let accounts = true
    /// Shown on the sign-up screen once there is a page to open.
    static let privacyPolicy: URL? = nil
    /// Card effects on the 3D board, and their row in Settings. The 2D board has none.
    static let boardEffects = true
    /// The effect gallery's launch arguments show them in any case.
    static let showsBoardEffects = boardEffects || showsEffectGallery
    static let showsEffectGallery = !Set(ProcessInfo.processInfo.arguments).isDisjoint(with: ["-fxFreeze", "-fxGallery"])
}
