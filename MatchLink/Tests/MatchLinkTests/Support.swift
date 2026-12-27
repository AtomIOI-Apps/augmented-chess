// Two simulated phones and one room on a fake clock. Every message crosses as JSON.

import ChessCore
import Foundation
import XCTest

@testable import MatchLink

func throughJSON<T: Codable>(_ value: T) -> T {
    // A failure here is a broken message, which every test should die on.
    try! JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
}

struct Phone {
    var online = true
    var replica: Replica?
    var inbox: [ServerMessage] = []
}

struct Table {
    var room: Room
    var now = 1_000_000
    var phones: [Seat: Phone] = [.host: Phone(), .guest: Phone()]
    var nextSeed: UInt64

    static let engine = ChessEngine()
    /// The phones' engine: the card list of the room's rules number.
    var engine = Table.engine

    /// A room with both players seated; with `start`, both are ready too.
    init(
        seed: UInt64 = 1, clock: ClockConfig = ClockConfig(initialMs: 60_000, incrementMs: 3_000),
        hostWhite: Bool = true, start: Bool = true, rules: Int = rulesVersion, protocolNumber: Int = protocolVersion,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let versions = Versions(protocolNumber: protocolNumber, rulesNumber: rules)
        engine = ChessEngine(catalog: RulesLists.catalog(rules)!)
        let create = throughJSON(ClientMessage.create(versions: versions, name: "Ada", clock: clock))
        let opened = try! Room.open(
            create, roomID: "room", code: "CODE", token: "host-token", seed: seed, hostPlaysWhite: hostWhite,
            now: 1_000_000
        ).get()
        room = opened.room
        nextSeed = seed &+ 1000
        deliver(opened.deliveries)
        let join = throughJSON(ClientMessage.join(versions: versions, code: "CODE", name: "Bo"))
        deliver(try! room.join(join, token: "guest-token", now: now).get())
        if start {
            send(.ready(game: 1), from: .host)
            send(.ready(game: 1), from: .guest)
            XCTAssertTrue(room.started, file: file, line: line)
        }
    }

    var state: MatchState { room.state! }

    mutating func deliver(_ deliveries: [Delivery]) {
        for delivery in deliveries {
            var phone = phones[delivery.seat]!
            guard phone.online else { continue }
            let message = throughJSON(delivery.message)
            phone.inbox.append(message)
            if phone.replica != nil {
                phone.replica!.receive(message)
            } else if case .snapshot(let snapshot) = message {
                phone.replica = try! Replica(snapshot: snapshot, engine: engine)
            }
            phones[delivery.seat] = phone
        }
    }

    /// Sends a message and returns what the sender got back.
    @discardableResult
    mutating func send(_ message: ClientMessage, from seat: Seat) -> [ServerMessage] {
        nextSeed &+= 1
        let out = room.handle(throughJSON(message), from: seat, now: now, freshSeed: nextSeed)
        deliver(out)
        return out.filter { $0.seat == seat }.map(\.message)
    }

    mutating func advance(to time: Int? = nil) {
        if let time { now = time }
        deliver(room.advance(now: now))
    }

    func seat(_ color: PlayerColor) -> Seat { room.color(of: .host) == color ? .host : .guest }

    func replica(_ seat: Seat) -> Replica { phones[seat]!.replica! }

    /// The action `color`'s phone would send now.
    func message(_ action: Action, by color: PlayerColor) -> ClientMessage { replica(seat(color)).act(action) }

    @discardableResult
    mutating func act(_ action: Action, by color: PlayerColor) -> [ServerMessage] {
        send(message(action, by: color), from: seat(color))
    }

    /// Both take their first offer, `White` first.
    mutating func pickBoth(file: StaticString = #filePath, line: UInt = #line) {
        act(.draftPick(slot: 0), by: .white)
        act(.draftPick(slot: 0), by: .black)
        XCTAssertNil(state.draft, file: file, line: line)
    }

    func quietMove(_ color: PlayerColor) -> Action {
        engine.legalActions(state, for: color).first {
            if case .move = $0 { return true }
            return false
        }!
    }

    @discardableResult
    mutating func move(file: StaticString = #filePath, line: UInt = #line) -> [ServerMessage] {
        let color = state.sideToMove
        let before = state.log.count
        let back = act(quietMove(color), by: color)
        XCTAssertEqual(state.log.count, before + 1, "move refused: \(back)", file: file, line: line)
        return back
    }

    mutating func disconnect(_ seat: Seat) {
        phones[seat]!.online = false
        phones[seat]!.replica = nil
        deliver(room.disconnected(seat, now: now))
    }

    /// A new connection with nothing but the token.
    mutating func resume(_ seat: Seat, file: StaticString = #filePath, line: UInt = #line) {
        phones[seat] = Phone()
        let token = seat == .host ? "host-token" : "guest-token"
        // A phone resumes with the room's numbers; a room saved without them is number 1.
        let versions = Versions(protocolNumber: room.protocolNumber ?? 1, rulesNumber: room.rulesNumber ?? 1)
        let message = throughJSON(ClientMessage.resume(versions: versions, roomID: "room", token: token))
        switch room.resume(message, now: now) {
        case .success(let resumed):
            XCTAssertEqual(resumed.seat, seat, file: file, line: line)
            deliver(resumed.deliveries)
        case .failure(let reason):
            XCTFail("resume refused: \(reason)", file: file, line: line)
        }
    }

    func assertReplicasMatch(file: StaticString = #filePath, line: UInt = #line) {
        for seat in Seat.allCases {
            let phone = phones[seat]!
            guard phone.online, let replica = phone.replica else { continue }
            XCTAssertFalse(replica.needsResume, "\(seat) needs resume", file: file, line: line)
            XCTAssertTrue(replica.state == state, "\(seat) differs from the room", file: file, line: line)
            XCTAssertEqual(replica.game, room.game, file: file, line: line)
            XCTAssertEqual(replica.result, room.result, file: file, line: line)
            XCTAssertEqual(replica.color, room.color(of: seat), file: file, line: line)
        }
    }
}

func refusal(_ messages: [ServerMessage]) -> RefusalReason? {
    for case .refused(let reason) in messages { return reason }
    return nil
}
