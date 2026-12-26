// One number for a position as the repetition rule sees it (rules 3). Two positions get the same
// number when the same turns are possible in both and will stay possible.

/// 64-bit FNV-1a. Every number is written with a fixed width and every list in a fixed order, so the
/// result is the same on every device and in every run.
private struct PositionHasher {
    private(set) var value: UInt64 = 0xcbf2_9ce4_8422_2325

    mutating func add(_ byte: UInt8) {
        value = (value ^ UInt64(byte)) &* 0x100_0000_01b3
    }

    mutating func add(_ number: Int) {
        let bits = UInt64(bitPattern: Int64(number))
        for shift in stride(from: 0, to: 64, by: 8) { add(UInt8(truncatingIfNeeded: bits >> UInt64(shift))) }
    }

    mutating func add(_ text: String) {
        add(text.utf8.count)
        for byte in text.utf8 { add(byte) }
    }

    /// Zero counts as absent: a card that has not counted yet has no entry.
    mutating func add(_ counters: [String: Int]) {
        for (name, count) in counters.sorted(by: { $0.key < $1.key }) where count != 0 {
            add(name)
            add(count)
        }
        add(-1)
    }
}

extension ChessEngine {
    /// The board by kind and colour with shields, marks and tags, the side to move, castling, en
    /// passant if it can be played, special squares, and what the cards still count. Not included:
    /// clocks, turn number, captured pieces, rerolls and the next draft.
    func positionKey(_ s: MatchState) -> UInt64 {
        var h = PositionHasher()
        h.add(UInt8(s.sideToMove.rawValue))
        h.add(s.position.castling.rawValue)
        h.add(UInt8(canCaptureEnPassant(s) ? s.position.enPassant!.index + 1 : 0))
        for i in 0..<64 {
            guard let piece = s.position.board[i] else {
                h.add(UInt8(0))
                continue
            }
            let status = s.statuses[piece.id]
            h.add(UInt8(1 + piece.kind.rawValue * 4 + piece.color.rawValue * 2 + (status == nil ? 0 : 1)))
            if let status {
                h.add(status.shield)
                h.add(UInt8(status.isHeir ? 1 : 0))
                h.add(status.tags)
            }
        }
        for i in 0..<64 where s.tiles[i].kind != .normal {
            let tile = s.tiles[i]
            h.add(UInt8(i + 1))
            h.add(tile.kind.rawValue)
            h.add(tile.owner?.rawValue ?? -1)
            h.add(tile.expiresAtTurn.map { $0 - s.turnsTaken } ?? -1)
        }
        // A cracked group is a counter of Shattered Board.
        for color in PlayerColor.allCases {
            h.add(UInt8(0))
            for card in s[player: color].augments {
                h.add(card.id.rawValue)
                h.add(card.usesRemaining ?? -1)
                h.add(card.cooldown)
                h.add(countersThatMatter(card))
            }
        }
        return h.value
    }

    private func countersThatMatter(_ card: OwnedAugment) -> [String: Int] {
        var counters = card.counters
        switch card.id {
        case DoubleTime.id:
            // Only the distance to the next double turn.
            if let every = catalog.definition(card.id)?.param("every", default: 5) {
                counters[DoubleTime.turnsKey] = card.counter(DoubleTime.turnsKey) % max(1, every)
            }
        case NecromancersToll.id:
            counters[NecromancersToll.paidKey] = nil
        default:
            break
        }
        return counters
    }

    private func canCaptureEnPassant(_ s: MatchState) -> Bool {
        guard s.position.enPassant != nil else { return false }
        let color = s.sideToMove
        return candidateMoves(s, for: color).contains {
            $0.flag == .enPassant && resultIfLegal(.move($0), by: color, in: s) != nil
        }
    }
}
