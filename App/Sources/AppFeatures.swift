import Foundation

/// Build-time switches for features that aren't ready to ship.
enum AppFeatures {
    /// Augment drafts in live matches. Off until every Set 1 augment is playable: matches are
    /// plain chess (King Capture) and the lobby hides draft options.
    static let augmentDrafts = false
}
