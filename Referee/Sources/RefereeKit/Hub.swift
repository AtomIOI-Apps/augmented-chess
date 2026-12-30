// All rooms, the codes that lead to them, and the limits that span connections.

import ChessCore
import MatchLink

actor Hub {
    nonisolated let limits: Limits
    private let store: Store
    private let time: RefereeTime
    private let log: Log

    private var rooms: [String: RoomHost] = [:]
    /// Every room still on disk, so a new code never repeats one of theirs.
    private var codes: [String: String] = [:]
    private var wrongTries: [String: [Int]] = [:]
    private var roomsMade: [String: [Int]] = [:]
    private var sockets = 0
    private var stopping = false

    init(limits: Limits, store: Store, time: RefereeTime, log: Log) {
        self.limits = limits
        self.store = store
        self.time = time
        self.log = log
    }

    var counts: (rooms: Int, sockets: Int) { (rooms.count, sockets) }

    /// Loads the rooms on disk. Time since the server was last up is charged to nobody. Each room
    /// is written back at once, so a second restart does not lose this one's correction.
    func restore() async {
        let beat = store.lastBeat() ?? 0
        for saved in store.load(log: log) {
            var room = saved.room
            let now = time.now()
            room.restored(savedAt: max(saved.savedAt, beat), now: now)
            do {
                try store.save(SavedRoom(savedAt: now, tag: saved.tag, room: room))
            } catch {
                log("error: room \(saved.tag) not restored (errno \((error as? StoreError)?.code ?? 0))")
                continue
            }
            let host = RoomHost(room: room, tag: saved.tag, store: store, time: time, log: log)
            rooms[room.id] = host
            codes[room.code] = room.id
            await host.begin(nil, deliveries: [])
        }
    }

    // MARK: Sockets

    func enter() -> Bool {
        guard !stopping, sockets < limits.maxSockets else { return false }
        sockets += 1
        return true
    }

    func exit() {
        sockets -= 1
    }

    // MARK: Rooms

    /// The first message of a connection. On success the deliveries have been queued.
    func enterRoom(
        _ message: ClientMessage, on socket: Socket, address: String
    ) async -> Result<(room: RoomHost, seat: Seat), RefusalReason> {
        guard !stopping else { return .failure(.tryLater) }
        switch message {
        case .create:
            return await create(message, on: socket, address: address)

        case .join(let versions, let code, let name, let picture):
            guard versions.isServed else { return .failure(.wrongVersion) }
            guard !blocked(address) else { return .failure(.tryLater) }
            let normal = normalizedCode(code)
            guard let id = codes[normal], let host = rooms[id] else {
                countWrong(address)
                return .failure(.unknownCode)
            }
            let join = ClientMessage.join(versions: versions, code: normal, name: name, picture: picture)
            if let reason = await host.join(join, token: Secrets.hex(bytes: 16), on: socket) {
                if reason == .codeUsed || reason == .codeExpired { countWrong(address) }
                return .failure(reason)
            }
            return .success((host, .guest))

        case .resume(let versions, let roomID, _):
            guard versions.isServed else { return .failure(.wrongVersion) }
            guard !blocked(address) else { return .failure(.tryLater) }
            guard let host = rooms[roomID] else {
                countWrong(address)
                return .failure(.badToken)
            }
            switch await host.resume(message, on: socket) {
            case .success(let seat):
                return .success((host, seat))
            case .failure(let reason):
                if reason == .badToken { countWrong(address) }
                return .failure(reason)
            }

        default:
            return .failure(.badRequest)
        }
    }

    private func create(
        _ message: ClientMessage, on socket: Socket, address: String
    ) async -> Result<(room: RoomHost, seat: Seat), RefusalReason> {
        let now = time.now()
        let made = (roomsMade[address] ?? []).filter { now - $0 < limits.roomsWindowMs }
        guard made.count < limits.roomsPerAddress, rooms.values.filter(\.isOpen).count < limits.maxOpenRooms else {
            return .failure(.tryLater)
        }
        var id = Secrets.hex(bytes: 16)
        while rooms[id] != nil { id = Secrets.hex(bytes: 16) }
        var code = Secrets.code()
        while codes[code] != nil { code = Secrets.code() }

        switch Room.open(
            message, roomID: id, code: code, token: Secrets.hex(bytes: 16), seed: Secrets.seed(),
            hostPlaysWhite: Secrets.coin(), now: now)
        {
        case .failure(let reason):
            return .failure(reason)
        case .success(let (room, deliveries)):
            let tag = Secrets.hex(bytes: 3)
            do {
                try store.save(SavedRoom(savedAt: now, tag: tag, room: room))
            } catch {
                log("error: room \(tag) not created (errno \((error as? StoreError)?.code ?? 0))")
                return .failure(.tryLater)
            }
            let host = RoomHost(room: room, tag: tag, store: store, time: time, log: log)
            rooms[id] = host
            codes[code] = id
            roomsMade[address] = made + [now]
            await host.begin(socket, deliveries: deliveries)
            return .success((host, .host))
        }
    }

    private func blocked(_ address: String) -> Bool {
        let now = time.now()
        return (wrongTries[address] ?? []).filter { now - $0 < limits.wrongWindowMs }.count >= limits.wrongTries
    }

    private func countWrong(_ address: String) {
        let now = time.now()
        wrongTries[address] = (wrongTries[address] ?? []).filter { now - $0 < limits.wrongWindowMs } + [now]
    }

    // MARK: Upkeep

    func sweep() async {
        let now = time.now()
        wrongTries = wrongTries.filter { $0.value.contains { now - $0 < limits.wrongWindowMs } }
        roomsMade = roomsMade.filter { $0.value.contains { now - $0 < limits.roomsWindowMs } }
        var removed = 0
        for host in Array(rooms.values) where await host.sweep() {
            rooms[host.id] = nil
            codes[host.code] = nil
            removed += 1
        }
        if removed > 0 || !rooms.isEmpty {
            log("rooms \(rooms.count), sockets \(sockets), expired \(removed)")
        }
    }

    func beat() {
        do {
            try store.beat(time.now())
        } catch {
            log("error: heartbeat not written (errno \((error as? StoreError)?.code ?? 0))")
        }
    }

    /// Saves every room and closes every connection.
    func stop() async {
        stopping = true
        for host in Array(rooms.values) { await host.stop() }
        beat()
    }
}
