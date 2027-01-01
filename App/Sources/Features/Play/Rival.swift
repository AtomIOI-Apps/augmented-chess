import SwiftUI
import AppCore

/// Whom the player plays: the first choice on the start card. A friend is on this phone or online.
enum Rival: Hashable {
    case ranked, bot, samePhone, online

    init(mode: GameMode, place: DuelPlace, offersOnline: Bool) {
        switch mode {
        case .ranked: self = .ranked
        case .casual: self = .bot
        case .duel: self = place == .online && offersOnline ? .online : .samePhone
        }
    }

    static func choices(offersOnline: Bool) -> [Rival] {
        (GameMode.playable.contains(.ranked) ? [.ranked] : []) + [.bot, .samePhone] + (offersOnline ? [.online] : [])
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
        case .bot: "Bot"
        case .samePhone: "Same phone"
        case .online: "Online"
        }
    }
}
