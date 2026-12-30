// Who the player is to others: the username and the picture.

import Foundation

/// The pictures that come with the app. Friends online are told the raw value, so keep it.
public enum ProfilePicture: String, CaseIterable, Identifiable, Sendable {
    case pawnie
    case pawnieHappy = "pawnie-happy"
    case pawnieCheer = "pawnie-cheer"
    case pawnieThink = "pawnie-think"
    case king, queen, knight, bishop, rook, pawn

    public static let standard: ProfilePicture = .pawnie

    public var id: String { rawValue }
    public var asset: String { "pic-\(rawValue)" }
    public var title: String {
        switch self {
        case .pawnie: "Pawnie"
        case .pawnieHappy: "Happy Pawnie"
        case .pawnieCheer: "Cheering Pawnie"
        case .pawnieThink: "Thinking Pawnie"
        case .king: "Garden king"
        case .queen: "Garden queen"
        case .knight: "Garden knight"
        case .bishop: "Garden bishop"
        case .rook: "Garden rook"
        case .pawn: "Garden pawn"
        }
    }
}

extension PlayerProfile {
    public static let nameLimit = 18
    /// The photo is saved and synced with every change of the profile, so it has to stay small.
    public static let photoByteLimit = 150_000

    /// One line, trimmed, at most `nameLimit` characters. Nil if nothing is left.
    public static func username(_ typed: String) -> String? {
        let line = typed.components(separatedBy: .newlines).joined(separator: " ")
        let name = line.trimmingCharacters(in: .whitespaces).prefix(nameLimit).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// The chosen picture of the app, or the standard one.
    public var picture: ProfilePicture { pictureID.flatMap(ProfilePicture.init(rawValue:)) ?? .standard }
    /// What friends online are told. Nil for the player's own photo, which stays private.
    public var sharedPicture: String? { photo == nil ? picture.rawValue : nil }
}

extension AppStore {
    /// False when there is no name in it; the old one stays.
    @discardableResult
    public func rename(_ typed: String) -> Bool {
        guard let name = PlayerProfile.username(typed) else { return false }
        update { $0.name = name }
        return true
    }

    /// Takes the place of the player's own photo.
    public func choose(_ picture: ProfilePicture) {
        update {
            $0.pictureID = picture.rawValue
            $0.photo = nil
        }
    }

    /// `jpeg`: a small square picture. False when it is too big.
    @discardableResult
    public func usePhoto(_ jpeg: Data) -> Bool {
        guard !jpeg.isEmpty, jpeg.count <= PlayerProfile.photoByteLimit else { return false }
        update { $0.photo = jpeg }
        return true
    }
}
