// One room: handled one message at a time. No method waits in the middle, so deliveries leave in
// the order `Room` returned them, and nothing is sent before it is on disk.

import Foundation
import MatchLink
import Synchronization

actor RoomHost {
    nonisolated let id: String
    nonisolated let code: String
    /// Waiting or being played. Read by the hub's room limit.
    private nonisolated let open: Mutex<Bool>
    nonisolated var isOpen: Bool { open.withLock { $0 } }

    private let tag: String
    private let store: Store
    private let time: RefereeTime
    private let log: Log
    private var room: Room
    private var written: Data
    private var sockets: [Seat: Socket] = [:]
    private var timer: Task<Void, Never>?
    /// Set when the room is deleted or the server stops; nothing changes after that.
    private var closed = false

    /// `room` must already be on disk.
    init(room: Room, tag: String, store: Store, time: RefereeTime, log: Log) {
        id = room.id
        code = room.code
        open = Mutex(!room.isOver && !room.isCancelled)
        self.room = room
        self.tag = tag
        self.store = store
        self.time = time
        self.log = log
        written = Self.bytes(room)
    }

    private static func bytes(_ room: Room) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(room)) ?? Data()
    }

    // MARK: Entering

    /// The creator's connection, and every restored room (with no socket) to start its timer.
    func begin(_ socket: Socket?, deliveries: [Delivery]) {
        if let socket { sockets[.host] = socket }
        send(deliveries)
        schedule()
    }

    func join(_ message: ClientMessage, token: String, on socket: Socket) -> RefusalReason? {
        guard !closed else { return .roomClosed }
        var next = room
        switch next.join(message, token: token, now: time.now()) {
        case .failure(let reason):
            return reason
        case .success(let deliveries):
            guard save(next) else { return .tryLater }
            sockets[.guest] = socket
            send(deliveries)
            schedule()
            return nil
        }
    }

    func resume(_ message: ClientMessage, on socket: Socket) -> Result<Seat, RefusalReason> {
        guard !closed else { return .failure(.roomClosed) }
        var next = room
        switch next.resume(message, now: time.now()) {
        case .failure(let reason):
            return .failure(reason)
        case .success(let (seat, deliveries)):
            guard save(next) else { return .failure(.tryLater) }
            // The newer connection wins. The old one's late close is ignored by `gone`.
            sockets[seat]?.close()
            sockets[seat] = socket
            send(deliveries)
            schedule()
            return .success(seat)
        }
    }

    // MARK: A seated connection

    func handle(_ message: ClientMessage, from seat: Seat, on socket: Socket) {
        guard !closed, sockets[seat] === socket else { return }
        var next = room
        let deliveries = next.handle(message, from: seat, now: time.now(), freshSeed: Secrets.seed())
        // Unsaved means it did not happen; the phone resends after rejoining.
        guard save(next) else { return socket.close() }
        send(deliveries)
        schedule()
    }

    /// Only the seat's current connection marks the player offline.
    func gone(_ socket: Socket, seat: Seat) {
        guard !closed, sockets[seat] === socket else { return }
        sockets[seat] = nil
        var next = room
        let deliveries = next.disconnected(seat, now: time.now())
        guard save(next) else { return }
        send(deliveries)
        schedule()
    }

    // MARK: Time

    private func schedule(retryAfter: Int? = nil) {
        timer?.cancel()
        timer = nil
        guard !closed, let deadline = room.nextDeadline else { return }
        let wait = retryAfter ?? max(1, deadline - time.now())
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(wait)) } catch { return }
            await self?.tick()
        }
    }

    private func tick() {
        // A cancelled timer may already have been on its way here; the check below is harmless then.
        guard !closed else { return }
        var next = room
        let deliveries = next.advance(now: time.now())
        guard save(next) else { return schedule(retryAfter: 1_000) }
        send(deliveries)
        // Nothing due although the deadline has passed: wait, do not spin.
        let stuck = deliveries.isEmpty && (room.nextDeadline.map { $0 <= time.now() } ?? false)
        schedule(retryAfter: stuck ? 1_000 : nil)
    }

    // MARK: Ending

    /// Deletes the room if its time is up.
    func sweep() -> Bool {
        guard !closed, room.isExpired(now: time.now()) else { return false }
        closed = true
        timer?.cancel()
        sockets.values.forEach { $0.close() }
        sockets = [:]
        open.withLock { $0 = false }
        store.delete(roomID: id)
        return true
    }

    /// Server shutdown: save with the current time, then close.
    func stop() {
        guard !closed else { return }
        closed = true
        timer?.cancel()
        do {
            try store.save(SavedRoom(savedAt: time.now(), tag: tag, room: room))
        } catch {
            log("error: room \(tag) not saved at stop (errno \((error as? StoreError)?.code ?? 0))")
        }
        sockets.values.forEach { $0.close() }
        sockets = [:]
    }

    // MARK: Saving and sending

    private func save(_ next: Room) -> Bool {
        let data = Self.bytes(next)
        if data != written {
            do {
                try store.save(SavedRoom(savedAt: time.now(), tag: tag, room: next))
            } catch {
                log("error: room \(tag) not saved (errno \((error as? StoreError)?.code ?? 0))")
                return false
            }
            written = data
        }
        room = next
        open.withLock { $0 = !next.isOver && !next.isCancelled }
        return true
    }

    private func send(_ deliveries: [Delivery]) {
        for delivery in deliveries { sockets[delivery.seat]?.send(delivery.message) }
    }
}
