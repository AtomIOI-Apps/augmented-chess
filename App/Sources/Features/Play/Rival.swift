import SwiftUI
import AppCore

/// Where the player plays: the first choice on the start card, and the only one in sight at rest.
enum Venue: Hashable {
    case ranked, local, online

    static func choices(offersOnline: Bool) -> [Venue] {
        (GameMode.playable.contains(.ranked) ? [.ranked] : []) + [.local] + (offersOnline ? [.online] : [])
    }

    var title: String {
        switch self {
        case .ranked: "Ranked"
        case .local: "Local"
        case .online: "Online"
        }
    }
}

/// Whom the player plays. A friend is on this phone or online.
enum Rival: Hashable {
    case ranked, bot, samePhone, online

    init(mode: GameMode, place: DuelPlace, offersOnline: Bool) {
        switch mode {
        case .ranked: self = .ranked
        case .casual: self = .bot
        case .duel: self = place == .online && offersOnline ? .online : .samePhone
        }
    }

    /// The two a local game can be against.
    static let local: [Rival] = [.bot, .samePhone]

    var venue: Venue {
        switch self {
        case .ranked: .ranked
        case .bot, .samePhone: .local
        case .online: .online
        }
    }

    var mode: GameMode {
        switch self {
        case .ranked: .ranked
        case .bot: .casual
        case .samePhone, .online: .duel
        }
    }

    /// Nil leaves the remembered place alone.
    var place: DuelPlace? {
        switch self {
        case .ranked, .bot: nil
        case .samePhone: .samePhone
        case .online: .online
        }
    }

    var title: String {
        switch self {
        case .ranked: "Ranked"
        case .bot: "Against a bot"
        case .samePhone: "Against a player"
        case .online: "Online"
        }
    }
}
