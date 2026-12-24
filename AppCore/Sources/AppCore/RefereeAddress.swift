// Where the referee is. The value comes from a build setting and is never logged.

import Foundation

public struct RefereeAddress: Equatable, Sendable {
    static let matchPath = "/v1/match"

    public let url: URL

    /// Takes `wss://host`, with or without the match path; `ws://` only for 127.0.0.1 (tests).
    public init?(_ value: String?) {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              var parts = URLComponents(string: text),
              let host = parts.host, !host.isEmpty else { return nil }
        switch parts.scheme?.lowercased() {
        case "wss": break
        case "ws" where host == "127.0.0.1": break
        default: return nil
        }
        if parts.path.isEmpty || parts.path == "/" { parts.path = Self.matchPath }
        guard let url = parts.url else { return nil }
        self.url = url
    }
}
