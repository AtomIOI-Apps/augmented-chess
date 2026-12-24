// One JSON file per room, plus a heartbeat that says until when the server was up.

import Foundation
import MatchLink

#if canImport(Glibc)
    import Glibc
#else
    import Darwin
#endif

struct SavedRoom: Codable {
    var savedAt: Int
    /// A short random name for the log.
    var tag: String
    var room: Room
}

struct StoreError: Error {
    var code: Int32
}

struct Store: Sendable {
    let folder: String

    private var heartbeatPath: String { folder + "/heartbeat" }
    private func path(_ roomID: String) -> String { folder + "/" + roomID + ".json" }

    init(folder: String) throws {
        self.folder = folder
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        guard chmod(folder, 0o700) == 0 else { throw StoreError(code: errno) }
    }

    /// Written to a temporary file and renamed, so a file is either the old one or the new one.
    private func write(_ data: Data, to target: String) throws {
        let temporary = target + ".tmp"
        unlink(temporary)
        let file = open(temporary, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o600))
        guard file >= 0 else { throw StoreError(code: errno) }
        var failure: Int32 = 0
        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = Foundation.write(file, buffer.baseAddress! + offset, buffer.count - offset)
                if written <= 0 {
                    failure = errno
                    return
                }
                offset += written
            }
        }
        if failure == 0, fsync(file) != 0 { failure = errno }
        close(file)
        if failure == 0, rename(temporary, target) != 0 { failure = errno }
        if failure != 0 {
            unlink(temporary)
            throw StoreError(code: failure)
        }
    }

    func save(_ saved: SavedRoom) throws {
        try write(try JSONEncoder().encode(saved), to: path(saved.room.id))
    }

    func delete(roomID: String) {
        unlink(path(roomID))
    }

    func beat(_ now: Int) throws {
        try write(Data("\(now)".utf8), to: heartbeatPath)
    }

    func lastBeat() -> Int? {
        guard let data = FileManager.default.contents(atPath: heartbeatPath) else { return nil }
        return Int(String(decoding: data, as: UTF8.self))
    }

    /// Every readable room. A damaged file is renamed to `*.damaged` and reported, never fatal.
    func load(log: Log) -> [SavedRoom] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        var rooms: [SavedRoom] = []
        for name in names.sorted() {
            let file = folder + "/" + name
            if name.hasSuffix(".tmp") {
                unlink(file)
                continue
            }
            guard name.hasSuffix(".json") else { continue }
            if let data = FileManager.default.contents(atPath: file),
                let saved = try? JSONDecoder().decode(SavedRoom.self, from: data), saved.room.id + ".json" == name
            {
                rooms.append(saved)
            } else {
                rename(file, file + ".damaged")
                log("error: a damaged room file was moved aside")
            }
        }
        return rooms
    }
}
