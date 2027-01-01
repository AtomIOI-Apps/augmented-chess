// What a player's account holds, and how two phones agree on it.

import Foundation

struct AccountDocument: Codable, Equatable, Sendable {
    /// Raise it when an older app would lose something by writing the document back.
    static let currentVersion = 2
    /// 2: with a picture, which older apps would drop. Without one they can go on writing it.
    var version = 1
    var profile: PlayerProfile
    /// Newest first.
    var matches: [MatchRecord]
    var profileChangedAt: Date?

    init(profile: PlayerProfile, matches: [MatchRecord], profileChangedAt: Date? = nil) {
        self.profile = profile
        self.matches = matches
        self.profileChangedAt = profileChangedAt
        version = profile.pictureID == nil && profile.photo == nil ? 1 : 2
    }

    /// Throws `updateNeeded` for a document this version of the app must not write over.
    static func read(_ data: Data) throws(AccountError) -> AccountDocument {
        struct Header: Decodable { let version: Int }
        guard let header = try? AppStore.decoder.decode(Header.self, from: data), header.version <= currentVersion,
              let document = try? AppStore.decoder.decode(AccountDocument.self, from: data) else { throw .updateNeeded }
        return document
    }

    /// Every match of both sides, and the profile that was changed last. `joining`: this phone has
    /// not been part of the account yet, so the account's name and settings count, not the phone's.
    /// Merging the result again changes nothing.
    static func merge(phone: AccountDocument, account: AccountDocument, joining: Bool) -> AccountDocument {
        let known = Set(account.matches.map(\.id))
        let matches = (account.matches + phone.matches.filter { !known.contains($0.id) })
            .sorted { ($0.date, $0.id.uuidString) > ($1.date, $1.id.uuidString) }

        let phoneIsLater = (phone.profileChangedAt ?? .distantPast) > (account.profileChangedAt ?? .distantPast)
        let latest = phoneIsLater && !joining ? phone : account
        var profile = latest.profile
        let rated = phone.profile.rankedGames > account.profile.rankedGames ? phone.profile : account.profile
        profile.rating = rated.rating
        profile.rankedGames = rated.rankedGames
        profile.peakRating = max(phone.profile.peakRating, account.profile.peakRating)
        // Two phones may each have added to it, so it is counted again. Never less than either had.
        profile.xp = max(phone.profile.xp, account.profile.xp,
                         matches.reduce(0) { $0 + PlayerProfile.xp(for: $1.result) })
        return AccountDocument(profile: profile, matches: matches, profileChangedAt: latest.profileChangedAt)
    }
}
