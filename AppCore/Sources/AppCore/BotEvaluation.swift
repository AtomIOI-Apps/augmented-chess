import ChessCore

/// What a position is worth to the bots, in centipawns, without looking ahead: pieces and where they
/// stand, Pawns, King safety, and what the cards still promise.
struct BotEvaluation: Sendable {
    static let shared = BotEvaluation()

    /// Middlegame and endgame value of a kind on a square, seen from White, `kind * 64 + square`.
    private let middle: [Int32]
    private let end: [Int32]
    private let files: [UInt64]
    /// The own file and its neighbours, ahead of a White Pawn and ahead of a Black one.
    private let aheadOfWhite: [UInt64]
    private let aheadOfBlack: [UInt64]

    private static let middleValue: [Int32] = [88, 330, 345, 475, 985, 0]
    private static let endValue: [Int32] = [108, 300, 322, 535, 965, 0]
    /// How much of the middlegame each kind stands for. 24 at the start.
    private static let phaseWeight = [0, 1, 1, 2, 4, 0]

    /// Rank 8 first, as on a diagram.
    private static let middleTables: [[Int32]] = [
        // Pawn
        [0, 0, 0, 0, 0, 0, 0, 0,
         70, 80, 75, 85, 85, 75, 80, 70,
         15, 25, 35, 45, 45, 35, 25, 15,
         0, 6, 10, 26, 26, 10, 6, 0,
         -8, -4, 8, 24, 24, 4, -6, -10,
         -8, -6, 0, 4, 4, -8, 4, -6,
         -10, -4, -8, -20, -20, 10, 10, -8,
         0, 0, 0, 0, 0, 0, 0, 0],
        // Knight
        [-90, -50, -30, -25, -25, -30, -50, -90,
         -40, -20, 15, 15, 15, 15, -20, -40,
         -15, 15, 30, 40, 40, 30, 15, -15,
         -8, 10, 24, 34, 34, 24, 10, -8,
         -12, 5, 18, 22, 22, 18, 5, -12,
         -20, 0, 14, 14, 14, 16, 0, -20,
         -30, -20, -4, 2, 2, -4, -20, -30,
         -70, -24, -30, -22, -22, -30, -24, -70],
        // Bishop
        [-20, -12, -20, -20, -20, -20, -12, -20,
         -15, 5, -5, -8, -8, -5, 5, -15,
         -5, 12, 18, 15, 15, 18, 12, -5,
         -4, 6, 14, 28, 28, 14, 6, -4,
         -4, 10, 12, 22, 22, 12, 10, -4,
         4, 14, 14, 10, 10, 14, 14, 4,
         4, 16, 10, 4, 4, 10, 18, 4,
         -20, -6, -14, -12, -12, -14, -6, -20],
        // Rook
        [12, 14, 16, 20, 20, 16, 14, 12,
         18, 22, 30, 32, 32, 30, 22, 18,
         -4, 6, 10, 14, 14, 10, 6, -4,
         -12, -4, 2, 8, 8, 2, -4, -12,
         -18, -10, -4, 0, 0, -4, -6, -18,
         -22, -12, -6, -4, -4, -4, -8, -22,
         -24, -10, -6, -2, -2, 0, -8, -30,
         -10, -6, 4, 12, 12, 6, -14, -14],
        // Queen
        [-15, 0, 10, 14, 14, 14, 10, 10,
         -14, -24, 0, 4, 2, 24, 10, 24,
         -8, -8, 4, 10, 18, 28, 24, 26,
         -14, -12, -6, -4, 4, 8, 2, 4,
         -8, -10, -4, -4, 0, 0, 4, 0,
         -10, 2, -2, 0, 0, 2, 8, 4,
         -18, -4, 8, 6, 8, 10, -4, -8,
         -6, -12, -6, 6, -6, -14, -20, -30],
        // King
        [-60, -50, -50, -60, -60, -50, -50, -60,
         -50, -50, -50, -60, -60, -50, -50, -50,
         -45, -45, -50, -60, -60, -50, -45, -45,
         -45, -50, -55, -65, -65, -55, -50, -45,
         -45, -45, -55, -60, -60, -55, -45, -45,
         -20, -20, -35, -50, -50, -35, -20, -20,
         4, 6, -12, -45, -45, -16, 8, 6,
         -4, 30, 14, -40, 4, -20, 32, 14],
    ]

    private static let endTables: [[Int32]] = [
        [0, 0, 0, 0, 0, 0, 0, 0,
         110, 105, 100, 95, 95, 100, 105, 110,
         62, 60, 52, 44, 44, 52, 60, 62,
         26, 20, 12, 6, 6, 12, 20, 26,
         10, 8, 0, -4, -4, 0, 8, 10,
         4, 6, -2, 2, 2, -2, 4, 2,
         8, 6, 6, 6, 6, 6, 4, 2,
         0, 0, 0, 0, 0, 0, 0, 0],
        [-60, -38, -18, -24, -24, -18, -40, -70,
         -26, -10, -14, -4, -4, -14, -12, -36,
         -20, -10, 10, 10, 8, 4, -12, -30,
         -14, 4, 20, 22, 22, 16, 6, -16,
         -16, -4, 16, 24, 22, 16, 4, -16,
         -22, -4, 0, 14, 12, -2, -14, -22,
         -36, -18, -10, -4, -2, -16, -20, -36,
         -30, -46, -22, -14, -18, -18, -46, -56],
        [-12, -16, -10, -8, -8, -10, -14, -20,
         -6, -4, 4, -8, -4, -8, -4, -12,
         2, -4, 2, 0, 0, 4, 0, 4,
         -2, 8, 10, 12, 12, 8, 4, 2,
         -4, 4, 12, 14, 10, 8, -2, -8,
         -10, -2, 8, 10, 12, 4, -6, -12,
         -12, -14, -6, 0, 2, -8, -12, -22,
         -20, -10, -18, -6, -8, -14, -8, -16],
        [12, 10, 16, 14, 12, 12, 8, 6,
         10, 12, 12, 10, 0, 4, 8, 4,
         8, 8, 6, 6, 4, 0, -2, -2,
         6, 4, 10, 2, 2, 2, 0, 2,
         4, 6, 8, 4, -4, -6, -8, -10,
         -2, 0, -4, 0, -6, -10, -8, -14,
         -4, -4, 0, 2, -8, -8, -10, -2,
         -8, 2, 4, 0, -4, -12, 2, -18],
        [-8, 20, 20, 26, 26, 18, 10, 18,
         -16, 18, 30, 40, 56, 24, 28, 0,
         -20, 6, 10, 48, 46, 34, 18, 8,
         2, 20, 24, 44, 56, 40, 56, 36,
         -16, 26, 18, 46, 30, 34, 38, 22,
         -16, -26, 14, 6, 8, 16, 10, 4,
         -22, -22, -28, -16, -16, -22, -36, -32,
         -32, -28, -22, -42, -6, -32, -20, -40],
        [-60, -34, -18, -18, -12, 10, 0, -20,
         -12, 14, 12, 14, 14, 32, 20, 8,
         8, 16, 22, 16, 20, 40, 40, 10,
         -8, 20, 24, 28, 28, 32, 26, 2,
         -18, -4, 22, 26, 28, 22, 8, -12,
         -20, -4, 12, 20, 22, 16, 6, -10,
         -28, -12, 4, 12, 14, 4, -6, -18,
         -50, -34, -22, -12, -28, -14, -26, -44],
    ]

    private init() {
        var middle = [Int32](repeating: 0, count: 384)
        var end = middle
        for kind in 0..<6 {
            for square in 0..<64 {
                middle[kind * 64 + square] = Self.middleValue[kind] + Self.middleTables[kind][square ^ 56]
                end[kind * 64 + square] = Self.endValue[kind] + Self.endTables[kind][square ^ 56]
            }
        }
        self.middle = middle
        self.end = end
        let files = (0..<8).map { BotBoard.fileA << UInt64($0) }
        self.files = files
        let lanes = (0..<64).map { square -> UInt64 in
            let file = square & 7
            return files[file] | (file > 0 ? files[file - 1] : 0) | (file < 7 ? files[file + 1] : 0)
        }
        var aheadOfWhite = [UInt64](repeating: 0, count: 64)
        var aheadOfBlack = aheadOfWhite
        for square in 0..<64 {
            let rank = square >> 3
            let above: UInt64 = rank == 7 ? 0 : UInt64.max << UInt64((rank + 1) * 8)
            let below: UInt64 = rank == 0 ? 0 : UInt64.max >> UInt64((8 - rank) * 8)
            aheadOfWhite[square] = lanes[square] & above
            aheadOfBlack[square] = lanes[square] & below
        }
        self.aheadOfWhite = aheadOfWhite
        self.aheadOfBlack = aheadOfBlack
    }

    /// Rough value of a kind, for ordering moves and exchanges.
    static let roughValue = [100, 320, 335, 500, 950, 20_000]

    private static let passedMiddle: [Int32] = [0, 0, 5, 12, 28, 55, 90, 0]
    private static let passedEnd: [Int32] = [0, 8, 14, 30, 58, 105, 170, 0]
    private static let danger: [Int32] = (0...40).map { min(420, Int32($0 * $0) * 9 / 10) }
    private static let checkValue: [Int32] = [0, 35, 85, 160, 290, 520, 900]

    /// The value for the side to move.
    func score(_ board: BotBoard) -> Int {
        var middleSum: Int32 = 0
        var endSum: Int32 = 0
        var phase = 0
        for isWhite in [true, false] {
            let (m, e, p) = side(board, white: isWhite)
            middleSum += isWhite ? m : -m
            endSum += isWhite ? e : -e
            phase += p
        }
        phase = min(24, phase)
        var total = (Int(middleSum) * phase + Int(endSum) * (24 - phase)) / 24
        if board.pawns == 0, let known = bareEnding(board, total: total) { total = known }
        // Turns without progress lead to a draw.
        if board.halfmoves > 40 { total = total * (110 - min(100, Int(board.halfmoves))) / 70 }
        return (board.whiteToMove ? total : -total) + 12
    }

    private func side(_ board: BotBoard, white isWhite: Bool) -> (Int32, Int32, Int) {
        let tables = BotTables.shared
        let flip = isWhite ? 0 : 56
        let own = board.pieces(white: isWhite)
        let enemies = board.pieces(white: !isWhite)
        let cards = board.cards(white: isWhite)
        let owned = cards.owned
        let stop = board.occupied | board.blocked
        let enemyPawns = enemies & board.pawns
        let ownPawns = own & board.pawns
        let feared = isWhite
            ? (enemyPawns & ~BotBoard.fileA) >> 9 | (enemyPawns & ~BotBoard.fileH) >> 7
            : (enemyPawns & ~BotBoard.fileA) << 7 | (enemyPawns & ~BotBoard.fileH) << 9
        let open = ~(own | feared | board.blocked)
        let enemyKing = enemies & board.kings
        let ring = enemyKing == 0 ? 0 : tables.king[enemyKing.trailingZeroBitCount] | enemyKing
        let cracked = board.cracked
        var middle: Int32 = 0
        var end: Int32 = 0
        var phase = 0
        var attackers = 0
        var weight = 0

        @inline(__always) func add(_ m: Int32, _ e: Int32) {
            middle += m
            end += e
        }
        @inline(__always) func addPiece(_ kind: Int, _ square: Int) {
            var m = self.middle[kind * 64 + square ^ flip]
            var e = self.end[kind * 64 + square ^ flip]
            let bit = UInt64(1) << UInt64(square)
            // About to fall.
            if cracked & bit != 0 {
                m /= 3
                e /= 3
            }
            add(m, e)
            phase += Self.phaseWeight[kind]
        }
        @inline(__always) func addReach(_ reach: UInt64, danger: Int, _ m: Int32, _ e: Int32, from expected: Int32) {
            let free = Int32((reach & open).nonzeroBitCount) - expected
            add(free * m, free * e)
            let hits = (reach & ring).nonzeroBitCount
            if hits > 0 {
                attackers += 1
                weight += danger + hits
            }
        }

        // Pawns
        var rest = ownPawns
        while rest != 0 {
            let square = rest.trailingZeroBitCount
            let bit = rest & (~rest + 1)
            rest ^= bit
            addPiece(0, square)
            let file = files[square & 7]
            var rank = isWhite ? square >> 3 : 7 - square >> 3
            let ahead = isWhite ? aheadOfWhite[square] : aheadOfBlack[square]
            let heir = board.heirs & bit != 0
            if heir {
                // It promotes two ranks early.
                rank = min(6, rank + 2)
                add(45, 70)
            }
            if ahead & enemyPawns == 0, ahead & file & ownPawns == 0 {
                add(Self.passedMiddle[rank], Self.passedEnd[rank])
            } else if heir {
                add(Self.passedMiddle[rank] / 2, Self.passedEnd[rank] / 2)
            }
            if ownPawns & file & ~bit != 0 { add(-5, -10) }
            let neighbours = (square & 7 > 0 ? files[square & 7 - 1] : 0) | (square & 7 < 7 ? files[square & 7 + 1] : 0)
            if ownPawns & neighbours == 0 { add(-10, -12) }
        }

        rest = own & board.knights
        while rest != 0 {
            let square = rest.trailingZeroBitCount
            rest &= rest - 1
            addPiece(1, square)
            addReach(tables.knight[square], danger: 2, 5, 5, from: 4)
        }
        rest = own & board.bishops
        if rest.nonzeroBitCount > 1 { add(28, 45) }
        while rest != 0 {
            let square = rest.trailingZeroBitCount
            rest &= rest - 1
            addPiece(2, square)
            var reach = tables.slide(square, 4..<8, stop)
            if owned.contains(.ricochet) {
                add(20, 25)
                for (file, rank) in [(1, 1), (1, -1), (-1, 1), (-1, -1)] {
                    let ray = board.bouncedRay(square, file, rank, stop: stop)
                    reach |= ray.empty | ray.last
                }
            }
            if owned.contains(.crossover) { add(8, 14) }
            addReach(reach, danger: 2, 5, 5, from: 6)
        }
        rest = own & board.rooks
        while rest != 0 {
            let square = rest.trailingZeroBitCount
            rest &= rest - 1
            addPiece(3, square)
            let file = files[square & 7]
            if file & ownPawns == 0 { add(file & enemyPawns == 0 ? 28 : 14, 8) }
            if owned.contains(.flankGuard) { add(18, 15) }
            addReach(tables.slide(square, 0..<4, stop), danger: 3, 3, 5, from: 7)
        }
        rest = own & board.queens
        while rest != 0 {
            let square = rest.trailingZeroBitCount
            rest &= rest - 1
            addPiece(4, square)
            var reach = tables.slide(square, 0..<8, stop)
            if owned.contains(.knightlyMajesty) {
                add(70, 90)
                reach |= tables.knight[square]
            }
            addReach(reach, danger: 5, 1, 3, from: 13)
        }

        let king = own & board.kings
        if king != 0 {
            let square = king.trailingZeroBitCount
            addPiece(5, square)
            // Pawns in front of the King.
            let around = tables.king[square] & (isWhite ? ~UInt64(0) << UInt64(square) : ~UInt64(0) >> UInt64(63 - square))
            add(Int32(min(3, (around & ownPawns).nonzeroBitCount)) * 12 - 18, 0)
            for file in max(0, square & 7 - 1)...min(7, square & 7 + 1) where files[file] & ownPawns == 0 {
                add(files[file] & enemyPawns == 0 ? -20 : -12, 0)
            }
        }
        if attackers >= 2 || attackers == 1 && weight > 6 { middle += Self.danger[min(40, weight + attackers)] }

        // Marks and cards
        let shields = own & board.shields
        if shields != 0 {
            let small = Int32((shields & board.pawns).nonzeroBitCount)
            let pieces = Int32((shields & (board.knights | board.bishops)).nonzeroBitCount)
            let large = Int32((shields & (board.rooks | board.queens)).nonzeroBitCount)
            let value = small * 25 + pieces * 70 + large * 95
            add(value, value)
        }
        let broken = Int32((own & board.glass & ~board.shields).nonzeroBitCount)
        if broken != 0 { add(broken * 20, broken * 20) }
        if owned.isEmpty { return (middle, end, phase) }

        if owned.contains(.forwardMarch) { let n = Int32(ownPawns.nonzeroBitCount); add(n * 5, n * 8) }
        if owned.contains(.sidestep) { let n = Int32(ownPawns.nonzeroBitCount); add(n * 3, n * 7) }
        if owned.contains(.monarch) { add(60, 110) }
        if owned.contains(.phantom) { let n = Int32((own & board.knights).nonzeroBitCount); add(n * 8, n * 4) }
        if owned.contains(.waitingPawn) { add(75, 100) }
        if owned.contains(.twinStep) { add(25, 25) }
        if owned.contains(.quickCastling) { add(18, 0) }
        if owned.contains(.swap) { add(cards.swapCooldown == 0 ? 14 : 6, 10) }
        if owned.contains(.doubleTime) {
            // Worth more the closer it gets.
            let value = 45 + Int32(cards.doubleTurns) * 14
            add(value, value)
        }
        if owned.contains(.sixfold) {
            let value = Self.checkValue[min(6, Int(cards.checks) + 6 - min(6, Int(board.numbers.checksToWin)))]
            add(value + 30, value + 40)
        }
        if owned.contains(.toll) {
            let fallen = cards.fallenRooks > 0 ? 470 : cards.fallenBishops + cards.fallenKnights > 0 ? 310 : 120
            let part = Int32(fallen * min(4, Int(cards.souls) + 1) / (Int(board.numbers.tollCaptures) * 2 + 2))
            add(part, part)
        }
        let tiles = Int32((isWhite ? board.whiteSanctuaries : board.blackSanctuaries).nonzeroBitCount)
        if tiles != 0 { add(tiles * 10, tiles * 10) }
        return (middle, end, phase)
    }

    /// Without Pawns: little material does not win, and a lone King is driven to the edge.
    private func bareEnding(_ board: BotBoard, total: Int) -> Int? {
        let whiteLeads = total > 0
        let leader = board.pieces(white: whiteLeads), other = board.pieces(white: !whiteLeads)
        let big = leader & (board.rooks | board.queens)
        let small = leader & (board.knights | board.bishops)
        if big == 0, small.nonzeroBitCount < 2 || small.nonzeroBitCount == 2 && small & board.bishops == 0 {
            return board.cards(white: whiteLeads).owned.contains(.sixfold) ? nil : total / 16
        }
        guard (other & ~board.kings).nonzeroBitCount <= 1, abs(total) > 250 else { return nil }
        let king = (other & board.kings).trailingZeroBitCount, hunter = (leader & board.kings).trailingZeroBitCount
        guard king < 64, hunter < 64 else { return nil }
        let edge = max(abs(2 * (king & 7) - 7), abs(2 * (king >> 3) - 7)) + min(abs(2 * (king & 7) - 7), abs(2 * (king >> 3) - 7)) / 2
        let distance = max(abs(king & 7 - hunter & 7), abs(king >> 3 - hunter >> 3))
        let push = edge * 12 + (7 - distance) * 14
        return total + (whiteLeads ? push : -push)
    }
}
