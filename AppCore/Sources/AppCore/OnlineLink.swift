// The connection to the referee, and the room code. The app's WebSocket link and the in-memory
// `LocalReferee` both conform.

import Foundation
import MatchLink

/// One connection. A new object is used for every attempt.
@MainActor
public protocol OnlineLink: AnyObject {
    /// Opens the connection. `receive` gets the referee's messages in order, then nil once when
    /// the connection is lost or could not be opened.
    func connect(_ receive: @escaping @MainActor (ServerMessage?) -> Void)
    /// Sends in order; anything sent before the connection is open waits for it.
    func send(_ message: ClientMessage)
    /// Closes after what was already sent has gone out.
    func close()
}

/// The code a friend types to join, shown as `K7QF-2M9X`.
public enum OnlineCode {
    /// Uppercase, without spaces and hyphens (or the dashes a keyboard turns them into).
    public static func normalized(_ raw: String) -> String {
        raw.uppercased().filter { !$0.isWhitespace && !"-\u{2013}\u{2014}".contains($0) }
    }

    public static func display(_ code: String) -> String {
        let plain = normalized(code)
        guard plain.count == 8 else { return plain }
        return "\(plain.prefix(4))-\(plain.suffix(4))"
    }
}
