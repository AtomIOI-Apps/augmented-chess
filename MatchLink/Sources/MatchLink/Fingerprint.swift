// A number for a match state that is the same on every device and run. `hashValue` and the JSON of
// `MatchState` are not.
//
// FNV-1a 64 over these fields, in this order. Integers are 8 bytes little-endian; optionals are a
// 0 byte, or a 1 byte and the value; strings and lists are preceded by their length.
//   1. side to move
//   2. phase kind: 0 draft, 1 play, 2 over
//   3. turns taken
//   4. pieces by square index: square, kind, color, piece id
//   5. non-default tiles by square index: square, kind, owner?, source?, expiry turn?
//   6. statuses by piece id: id, shield, heir, tags by key
//   7. clocks: White?, Black?
//   8. owned augments, White then Black, in acquisition order: id, stage, cooldown, uses
//      remaining?, counters by key
//   9. log count
// Changing any of this changes the pinned test value and needs a higher `protocolVersion`.

import ChessCore

private struct FNV1a {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325

    mutating func byte(_ b: UInt8) {
        hash ^= UInt64(b)
        hash &*= 0x0000_0100_0000_01B3
    }

    mutating func int(_ value: Int) {
        let bits = UInt64(bitPattern: Int64(value))
        for shift in stride(from: 0, to: 64, by: 8) { byte(UInt8(truncatingIfNeeded: bits >> UInt64(shift))) }
    }

    mutating func string(_ value: String) {
        int(value.utf8.count)
        for b in value.utf8 { byte(b) }
    }

    mutating func optional<T>(_ value: T?, _ write: (inout FNV1a, T) -> Void) {
        guard let value else { return byte(0) }
        byte(1)
        write(&self, value)
    }

    mutating func counters(_ values: [String: Int]) {
        int(values.count)
        for key in values.keys.sorted() {
            string(key)
            int(values[key] ?? 0)
        }
    }
}

extension MatchState {
    public var fingerprint: UInt64 {
        var h = FNV1a()
        h.int(sideToMove.rawValue)
        switch phase {
        case .draft: h.int(0)
        case .play: h.int(1)
        case .over: h.int(2)
        }
        h.int(turnsTaken)

        h.int(position.board.reduce(0) { $0 + ($1 == nil ? 0 : 1) })
        for (square, piece) in position.board.enumerated() {
            guard let piece else { continue }
            h.int(square)
            h.int(piece.kind.rawValue)
            h.int(piece.color.rawValue)
            h.int(piece.id)
        }

        let plain = TileState()
        h.int(tiles.reduce(0) { $0 + ($1 == plain ? 0 : 1) })
        for (square, tile) in tiles.enumerated() where tile != plain {
            h.int(square)
            h.string(tile.kind.rawValue)
            h.optional(tile.owner) { $0.int($1.rawValue) }
            h.optional(tile.source) { $0.string($1.rawValue) }
            h.optional(tile.expiresAtTurn) { $0.int($1) }
        }

        h.int(statuses.count)
        for id in statuses.keys.sorted() {
            let status = self.status(of: id)
            h.int(id)
            h.int(status.shield)
            h.byte(status.isHeir ? 1 : 0)
            h.counters(status.tags)
        }

        for player in players { h.optional(player.clockMs) { $0.int($1) } }

        for player in players {
            h.int(player.augments.count)
            for augment in player.augments {
                h.string(augment.id.rawValue)
                h.int(augment.stage)
                h.int(augment.cooldown)
                h.optional(augment.usesRemaining) { $0.int($1) }
                h.counters(augment.counters)
            }
        }

        h.int(log.count)
        return h.hash
    }
}
