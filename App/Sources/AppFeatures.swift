import Foundation

/// Build-time switches for features that aren't ready to ship.
enum AppFeatures {
    /// Augment drafts in live matches. On: Classic drafts the playable starter augments, other
    /// draft styles and unplayable catalog entries show a "Coming soon" tag.
    static let augmentDrafts = true
    /// Online friend duels. Off until the match screen lands; `-uiTestOnline` turns it on.
    static let onlineDuel = false
}
