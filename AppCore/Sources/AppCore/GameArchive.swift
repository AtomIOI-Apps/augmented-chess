// The moves of finished games, one small file per game beside the history. The history itself is
// rewritten whole on every change, so they must not go in there. A game without a file only loses
// its review, never its result.

import ChessCore
import Foundation

/// Everything needed to play a finished game again. How it ended is in its `MatchRecord`: a
/// resignation and an agreed draw are not in the log.
public struct ArchivedGame: Codable, Equatable, Sendable {
    static let currentFormat = 1
    var format = currentFormat
    /// The cards and rules the game is replayed with.
    let rulesNumber: Int
    let setup: StoredSetup
    /// A match against a friend online; nil otherwise.
    let online: Bool?
    let config: MatchConfig
    let log: [LogEntry]
}

/// Why a game cannot be reviewed.
public enum ReviewProblem: Error, Equatable, Sendable {
    /// Played before moves were kept, or the file could not be written.
    case notKept
    /// Older than the newest 200.
    case tooOld
    /// The file is damaged.
    case unreadable
    /// Written by a later version of the app.
    case unknownRules

    public var message: String {
        switch self {
        case .notKept: "This game was played before the app kept moves. Only the result is saved."
        case .tooOld: "Only your latest \(GameArchive.limit) games keep their moves."
        case .unreadable: "The moves of this game can't be read. Only the result is saved."
        case .unknownRules: "This game can't be shown in this version of the app."
        }
    }
}

@MainActor
public final class GameArchive {
    /// So many of the newest games keep their moves.
    public nonisolated static let limit = 200

    /// Where one game is, to be read away from the main thread.
    public enum File: Sendable {
        case disk(URL)
        case memory(Data?)

        func read() throws(ReviewProblem) -> ArchivedGame {
            let data: Data
            switch self {
            case .disk(let url):
                guard FileManager.default.fileExists(atPath: url.path) else { throw .notKept }
                guard let read = try? Data(contentsOf: url) else { throw .unreadable }
                data = read
            case .memory(let kept):
                guard let kept else { throw .notKept }
                data = kept
            }
            // A later format need not have the rest in the same shape.
            guard let header = try? JSONDecoder().decode(Header.self, from: data) else { throw .unreadable }
            guard header.format <= ArchivedGame.currentFormat, AugmentCatalog.forRules(header.rulesNumber) != nil else {
                throw .unknownRules
            }
            guard let game = try? JSONDecoder().decode(ArchivedGame.self, from: data) else { throw .unreadable }
            return game
        }

        private struct Header: Decodable {
            let format: Int
            let rulesNumber: Int
        }
    }

    private let folder: URL?
    private var memory: [UUID: Data] = [:]

    /// `folder` nil = in memory (tests, previews, sample data). Nobody else may use the folder.
    init(folder: URL?) {
        self.folder = folder
    }

    private func url(_ id: UUID) -> URL? { folder?.appendingPathComponent("\(id.uuidString).json") }

    public func file(for id: UUID) -> File { url(id).map(File.disk) ?? .memory(memory[id]) }

    /// Whether the game has moves to show.
    public func has(_ id: UUID) -> Bool {
        guard let url = url(id) else { return memory[id] != nil }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// False when the file could not be written; the caller goes on without it.
    /// Done when it returns: it is one small file, and the record must not come before it.
    @discardableResult
    func save(_ game: ArchivedGame, id: UUID) -> Bool {
        guard let data = try? JSONEncoder().encode(game) else { return false }
        return save(data, id: id)
    }

    /// The file as it is, for the player's account.
    func data(_ id: UUID) -> Data? {
        guard let url = url(id) else { return memory[id] }
        return try? Data(contentsOf: url)
    }

    @discardableResult
    func save(_ data: Data, id: UUID) -> Bool {
        guard let folder, let url = url(id) else {
            memory[id] = data
            return true
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        return (try? data.write(to: url, options: options)) != nil
    }

    /// Deletes the games `isOld` picks. Files that are not games of the archive are left alone.
    func remove(where isOld: (UUID) -> Bool) {
        guard let folder else {
            memory = memory.filter { !isOld($0.key) }
            return
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names {
            guard name.hasSuffix(".json"), let id = UUID(uuidString: String(name.dropLast(5))), let url = url(id),
                  url.lastPathComponent == name, isOld(id) else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }
}

extension MatchController {
    func archivedGame() -> ArchivedGame {
        ArchivedGame(rulesNumber: rulesNumber, setup: StoredSetup(setup), online: setup.isRemote ? true : nil,
                     config: state.config, log: state.log)
    }
}
