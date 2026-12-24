// The seat in a running online match, kept so the player can rejoin after the app was closed.
// It has its own small file, apart from the profile. The token lets its holder play the seat:
// never log it.

import Foundation

public struct SavedSeat: Codable, Equatable, Sendable {
    let roomID: String
    let token: String
    /// Known once somebody has joined.
    public internal(set) var friendName: String?
}

@MainActor
public final class SavedSeatStore {
    public private(set) var seat: SavedSeat?
    private let fileURL: URL?

    /// `fileURL` nil = in memory (tests, previews).
    public init(fileURL: URL?) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL) {
            seat = try? JSONDecoder().decode(SavedSeat.self, from: data)
        }
    }

    /// Store in Application Support.
    public static func live() -> SavedSeatStore {
        let fm = FileManager.default
        let dir = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        return SavedSeatStore(fileURL: dir.appendingPathComponent("augmented-chess-seat.json"))
    }

    func save(_ seat: SavedSeat) {
        guard seat != self.seat else { return }
        self.seat = seat
        guard let fileURL, let data = try? JSONEncoder().encode(seat) else { return }
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try? data.write(to: fileURL, options: options)
    }

    func clear() {
        seat = nil
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }
}
