import ChessCore

// The bots' own picture of a match under standard endings (rules 3): the same rules as `ChessEngine`,
// cards included, packed into a small value that is quick to copy. `ChessEngine` stays the only judge of
// a match. The bots use this one to look ahead, and BotBoardTests compares the two turn by turn.
//
// Left out: clocks, drafts still to come, bonus rerolls, and which squares Shattered Board cracks next,
// because the bot must not know that.

/// A move or a swap in 32 bits.
struct BotMove: Equatable {
    static let swapFlag: UInt32 = 7

    let bits: UInt32

    /// - promotion: the kind's raw value, 0 for none.
    @inline(__always)
    init(from: Int, to: Int, promotion: Int = 0, flag: UInt32 = 0, slides: Bool = false) {
        bits = UInt32(truncatingIfNeeded: from | to << 6 | promotion << 12) | flag << 15 | (slides ? 1 << 18 : 0)
    }

    init(_ move: Move) {
        self.init(from: move.from.index, to: move.to.index, promotion: move.promotion?.rawValue ?? 0,
                  flag: UInt32(move.flag.rawValue), slides: move.motion == .slide)
    }

    static let none = BotMove(from: 0, to: 0)

    @inline(__always) var from: Int { Int(bits & 63) }
    @inline(__always) var to: Int { Int(bits >> 6 & 63) }
    @inline(__always) var promotion: Int { Int(bits >> 12 & 7) }
    @inline(__always) var flag: UInt32 { bits >> 15 & 7 }
    @inline(__always) var slides: Bool { bits & 1 << 18 != 0 }
    @inline(__always) var isSwap: Bool { flag == Self.swapFlag }
}

/// What one player's cards do and have counted.
struct BotCards: Equatable {
    struct Set: OptionSet {
        let rawValue: UInt32
        static let forwardMarch = Set(rawValue: 1 << 0)
        static let flankGuard = Set(rawValue: 1 << 1)
        static let sidestep = Set(rawValue: 1 << 2)
        static let crossover = Set(rawValue: 1 << 3)
        static let knightlyMajesty = Set(rawValue: 1 << 4)
        static let ricochet = Set(rawValue: 1 << 5)
        static let monarch = Set(rawValue: 1 << 6)
        static let phantom = Set(rawValue: 1 << 7)
        static let toll = Set(rawValue: 1 << 8)
        static let sixfold = Set(rawValue: 1 << 9)
        static let swap = Set(rawValue: 1 << 10)
        static let doubleTime = Set(rawValue: 1 << 11)
        /// Still to be used.
        static let quickCastling = Set(rawValue: 1 << 12)
        static let twinStep = Set(rawValue: 1 << 13)
        static let waitingPawn = Set(rawValue: 1 << 14)

        /// Cards that add capturing moves.
        static let geometry: Set = [.forwardMarch, .flankGuard, .knightlyMajesty, .ricochet, .monarch]
    }

    var owned: Set = []
    var souls: UInt8 = 0
    var checks: UInt8 = 0
    var swapCooldown: UInt8 = 0
    /// Turns since the last double turn.
    var doubleTurns: UInt8 = 0
    /// Own pieces that were captured and can return.
    var fallenKnights: UInt8 = 0
    var fallenBishops: UInt8 = 0
    var fallenRooks: UInt8 = 0
}

/// The numbers printed on the cards.
struct BotCardNumbers: Equatable {
    var heirRank: UInt8 = 5
    var tollCaptures: UInt8 = 4
    var checksToWin: UInt8 = 6
    var swapCooldown: UInt8 = 4
    var doubleEvery: UInt8 = 5
    var regrowTurns: UInt8 = 6
    var fallTicks: UInt8 = 6
    var collapses: UInt8 = 3

    init() {}

    init(catalog: AugmentCatalog) {
        func number(_ id: AugmentID, _ key: String, _ standard: Int, atMost limit: Int = 100) -> UInt8 {
            UInt8(min(limit, max(1, catalog.definition(id)?.param(key, default: standard) ?? standard)))
        }
        heirRank = number(HeirApparent.id, "promotionRank", 6) - 1
        tollCaptures = number(NecromancersToll.id, "captures", 4)
        checksToWin = number(SixfoldCheck.id, "checksToWin", 6)
        swapCooldown = number(VanguardSwap.id, "cooldown", 4)
        doubleEvery = number(DoubleTime.id, "every", 5)
        regrowTurns = number(GlassCannon.id, "regrowTurns", 6, atMost: 7)
        fallTicks = 2 * number(ShatteredBoard.id, "turns", 3)
        collapses = number(ShatteredBoard.id, "collapses", 3)
    }
}

struct BotBoard: Equatable {
    // Pieces: one bit per square, a1 = bit 0.
    var pawns: UInt64 = 0
    var knights: UInt64 = 0
    var bishops: UInt64 = 0
    var rooks: UInt64 = 0
    var queens: UInt64 = 0
    var kings: UInt64 = 0
    var white: UInt64 = 0
    var black: UInt64 = 0

    // Marks that travel with their piece.
    var shields: UInt64 = 0
    var heirs: UInt64 = 0
    var glass: UInt64 = 0
    /// Turns until a broken glass shield is back, as three binary digits.
    var regrow0: UInt64 = 0
    var regrow1: UInt64 = 0
    var regrow2: UInt64 = 0

    // Special squares.
    var voids: UInt64 = 0
    /// Ghosts placed this turn, and those that go at the end of the turn now being played.
    var freshGhosts: UInt64 = 0
    var fadingGhosts: UInt64 = 0
    var whiteSanctuaries: UInt64 = 0
    var blackSanctuaries: UInt64 = 0

    var whiteCards = BotCards()
    var blackCards = BotCards()
    var numbers = BotCardNumbers()

    /// The en passant square, or -1.
    var enPassant: Int8 = -1
    var castling: UInt8 = 0
    var whiteToMove = true
    /// The side that has just moved has given its last counted check.
    var sixfoldWon = false
    /// Shattered Board is in play, and its schedule.
    var shatters = false
    var ticks: UInt8 = 0
    var crack: UInt8 = 0
    var fallen: UInt8 = 0
    var halfmoves: UInt8 = 0
    /// A capture, a Pawn move or a change of pieces in the turn being played.
    var progress = false

    // MARK: From a match

    init(_ state: MatchState, engine: ChessEngine) {
        for i in 0..<64 {
            let bit = UInt64(1) << UInt64(i)
            if let piece = state.position.board[i] {
                place(piece.kind.rawValue, bit, white: piece.color == .white)
                if let status = state.statuses[piece.id] {
                    if status.shield > 0 { shields |= bit }
                    if status.isHeir { heirs |= bit }
                    if status.tags[GlassCannon.glassTag] != nil { glass |= bit }
                    if let left = status.tags[GlassCannon.regrowTag] { setRegrow(bit, UInt8(min(7, max(0, left)))) }
                }
            }
            let tile = state.tiles[i]
            switch tile.kind {
            case .normal: break
            case .void: voids |= bit
            case .ghost:
                if (tile.expiresAtTurn ?? .max) <= state.turnsTaken + 1 { fadingGhosts |= bit } else { freshGhosts |= bit }
            case .sanctuary:
                if tile.owner == .white { whiteSanctuaries |= bit } else { blackSanctuaries |= bit }
            }
        }
        whiteToMove = state.sideToMove == .white
        castling = state.position.castling.rawValue
        enPassant = Int8(state.position.enPassant?.index ?? -1)
        halfmoves = UInt8(min(200, state.position.halfmoveClock))
        numbers = BotCardNumbers(catalog: engine.catalog)
        whiteCards = cards(of: .white, in: state)
        blackCards = cards(of: .black, in: state)
        // One schedule, kept by the earlier pick, or White's.
        let shattering = PlayerColor.allCases.compactMap { state.owned(ShatteredBoard.id, by: $0) }
        if let card = shattering.min(by: { $0.stage < $1.stage }) {
            shatters = true
            ticks = UInt8(min(200, card.counter(ShatteredBoard.ticksKey)))
            crack = UInt8(card.counter(ShatteredBoard.crackKey))
            fallen = UInt8(card.counter(ShatteredBoard.fallenKey))
        }
    }

    private func cards(of color: PlayerColor, in state: MatchState) -> BotCards {
        var out = BotCards()
        for card in state[player: color].augments {
            switch card.id {
            case ForwardMarch.id: out.owned.insert(.forwardMarch)
            case FlankGuard.id: out.owned.insert(.flankGuard)
            case Sidestep.id: out.owned.insert(.sidestep)
            case Crossover.id: out.owned.insert(.crossover)
            case KnightlyMajesty.id: out.owned.insert(.knightlyMajesty)
            case RicochetBishops.id: out.owned.insert(.ricochet)
            case AscendedMonarch.id: out.owned.insert(.monarch)
            case PhantomCavalry.id: out.owned.insert(.phantom)
            case NecromancersToll.id:
                out.owned.insert(.toll)
                out.souls = UInt8(min(200, card.counter(NecromancersToll.soulsKey)))
            case SixfoldCheck.id:
                out.owned.insert(.sixfold)
                out.checks = UInt8(min(200, card.counter(SixfoldCheck.counterKey)))
            case VanguardSwap.id:
                out.owned.insert(.swap)
                out.swapCooldown = UInt8(min(200, card.cooldown))
            case DoubleTime.id:
                out.owned.insert(.doubleTime)
                out.doubleTurns = UInt8(card.counter(DoubleTime.turnsKey) % Int(numbers.doubleEvery))
            case QuickCastling.id:
                if (card.usesRemaining ?? 1) > 0 { out.owned.insert(.quickCastling) }
            case TwinStep.id:
                if (card.usesRemaining ?? 0) > 0 { out.owned.insert(.twinStep) }
            case Reinforcements.id:
                if card.counter(Reinforcements.waitingKey) > 0 { out.owned.insert(.waitingPawn) }
            default: break
            }
        }
        for piece in state[player: color.opponent].captured {
            switch piece.kind {
            case .knight: out.fallenKnights += 1
            case .bishop: out.fallenBishops += 1
            case .rook: out.fallenRooks += 1
            default: break
            }
        }
        return out
    }

    // MARK: Reading the board

    static let fileA: UInt64 = 0x0101_0101_0101_0101
    static let fileH: UInt64 = 0x8080_8080_8080_8080

    @inline(__always) var occupied: UInt64 { white | black }
    @inline(__always) var ghosts: UInt64 { freshGhosts | fadingGhosts }
    /// Squares nothing may enter or pass.
    @inline(__always) var blocked: UInt64 { voids | freshGhosts | fadingGhosts }
    @inline(__always) func pieces(white isWhite: Bool) -> UInt64 { isWhite ? white : black }
    @inline(__always) func cards(white isWhite: Bool) -> BotCards { isWhite ? whiteCards : blackCards }
    @inline(__always) mutating func updateCards(white isWhite: Bool, _ body: (inout BotCards) -> Void) {
        if isWhite { body(&whiteCards) } else { body(&blackCards) }
    }

    /// Raw value of the kind on an occupied square.
    @inline(__always)
    func kind(at bit: UInt64) -> Int {
        if pawns & bit != 0 { return 0 }
        if knights & bit != 0 { return 1 }
        if bishops & bit != 0 { return 2 }
        if rooks & bit != 0 { return 3 }
        return queens & bit != 0 ? 4 : 5
    }

    /// The mover may take a double turn now.
    var mayMoveTwice: Bool {
        let cards = cards(white: whiteToMove)
        return cards.owned.contains(.doubleTime) && cards.doubleTurns == numbers.doubleEvery - 1
    }

    private static let crackGroups: [UInt64] = [0] + (1...7).map { group in
        ShatteredBoard.squares(inGroup: group).reduce(0) { $0 | 1 << UInt64($1.index) }
    }

    /// Squares that are about to fall.
    var cracked: UInt64 { crack == 0 ? 0 : Self.crackGroups[Int(crack)] }

    // MARK: Changing the board

    @inline(__always)
    private mutating func place(_ kind: Int, _ bit: UInt64, white isWhite: Bool) {
        switch kind {
        case 0: pawns |= bit
        case 1: knights |= bit
        case 2: bishops |= bit
        case 3: rooks |= bit
        case 4: queens |= bit
        default: kings |= bit
        }
        if isWhite { white |= bit } else { black |= bit }
    }

    @inline(__always)
    private mutating func removeKind(_ keep: UInt64) {
        pawns &= keep
        knights &= keep
        bishops &= keep
        rooks &= keep
        queens &= keep
        kings &= keep
    }

    @inline(__always) private var marks: UInt64 { shields | heirs | glass }

    private mutating func remove(_ bit: UInt64) {
        let keep = ~bit
        removeKind(keep)
        white &= keep
        black &= keep
        if marks & bit != 0 {
            shields &= keep
            heirs &= keep
            glass &= keep
            setRegrow(bit, 0)
        }
    }

    /// Moves a piece with its marks to an empty square.
    @inline(__always)
    private mutating func relocate(_ from: UInt64, _ to: UInt64) {
        let both = from | to
        if pawns & from != 0 { pawns ^= both }
        else if knights & from != 0 { knights ^= both }
        else if bishops & from != 0 { bishops ^= both }
        else if rooks & from != 0 { rooks ^= both }
        else if queens & from != 0 { queens ^= both }
        else { kings ^= both }
        if white & from != 0 { white ^= both } else { black ^= both }
        if marks & from != 0 {
            if shields & from != 0 { shields ^= both }
            if heirs & from != 0 { heirs ^= both }
            if glass & from != 0 {
                glass ^= both
                let left = regrow(from)
                setRegrow(from, 0)
                setRegrow(to, left)
            }
        }
    }

    func regrow(_ bit: UInt64) -> UInt8 {
        (regrow0 & bit != 0 ? 1 : 0) | (regrow1 & bit != 0 ? 2 : 0) | (regrow2 & bit != 0 ? 4 : 0)
    }

    private mutating func setRegrow(_ bit: UInt64, _ left: UInt8) {
        if left & 1 != 0 { regrow0 |= bit } else { regrow0 &= ~bit }
        if left & 2 != 0 { regrow1 |= bit } else { regrow1 &= ~bit }
        if left & 4 != 0 { regrow2 |= bit } else { regrow2 &= ~bit }
    }

    private mutating func exchange(_ a: UInt64, _ b: UInt64) {
        let both = a | b
        func swapped(_ set: UInt64) -> UInt64 {
            let hit = set & both
            return hit == 0 || hit == both ? set : set ^ both
        }
        pawns = swapped(pawns)
        knights = swapped(knights)
        bishops = swapped(bishops)
        rooks = swapped(rooks)
        queens = swapped(queens)
        kings = swapped(kings)
        shields = swapped(shields)
        heirs = swapped(heirs)
        glass = swapped(glass)
        regrow0 = swapped(regrow0)
        regrow1 = swapped(regrow1)
        regrow2 = swapped(regrow2)
    }

    /// Castling rights lost when something leaves, enters or changes on these squares.
    @inline(__always)
    private mutating func clearCastling(_ squares: UInt64) {
        guard castling != 0, squares & 0x9100_0000_0000_0091 != 0 else { return }
        if squares & 0x90 != 0 { castling &= ~1 }
        if squares & 0x11 != 0 { castling &= ~2 }
        if squares & 0x9000_0000_0000_0000 != 0 { castling &= ~4 }
        if squares & 0x1100_0000_0000_0000 != 0 { castling &= ~8 }
    }

    // MARK: A turn

    /// The board after a whole turn, or nil if it leaves the mover's King attacked.
    @inline(__always)
    func after(_ move: BotMove) -> BotBoard? {
        var next = self
        next.step(move)
        next.finishTurn()
        return next.moverIsSafe ? next : nil
    }

    /// The board after a turn from the engine's list.
    func after(_ action: Action) -> BotBoard? {
        var next = self
        switch action {
        case .move(let move):
            next.step(BotMove(move))
        case .multiMove(let turn):
            for move in turn.steps { next.step(BotMove(move)) }
            if turn.source == TwinStep.id { next.useTwinStep() }
        case .ability(let ability):
            guard ability.source == VanguardSwap.id else { return nil }
            next.step(BotMove(from: ability.squares[0].index, to: ability.squares[1].index, flag: BotMove.swapFlag))
        case .draftPick, .draftReroll:
            return nil
        }
        next.finishTurn()
        return next.moverIsSafe ? next : nil
    }

    /// Asked after `finishTurn`: is the King of the side that has just moved safe?
    @inline(__always) var moverIsSafe: Bool { !isInCheck(white: !whiteToMove) }

    mutating func useTwinStep() {
        updateCards(white: whiteToMove) { $0.owned.remove(.twinStep) }
    }

    /// One step of a turn. The same side stays to move.
    mutating func step(_ move: BotMove) {
        let isWhite = whiteToMove
        let from = UInt64(1) << UInt64(move.from)
        let to = UInt64(1) << UInt64(move.to)
        if move.isSwap {
            exchange(from, to)
            if kings & (from | to) != 0 { castling &= isWhite ? ~3 : ~12 }
            clearCastling(from | to)
            enPassant = -1
            // A Pawn that changes ranks counts as a Pawn move.
            if pawns & (from | to) != 0, move.to - move.from == 8 { progress = true }
            let cooldown = numbers.swapCooldown
            updateCards(white: isWhite) { $0.swapCooldown = cooldown }
            return
        }

        let enemies = isWhite ? black : white
        var victim = enemies & to
        if move.flag == 2 { victim = isWhite ? to >> 8 : to << 8 }

        if victim != 0, shields & victim != 0 {
            shields ^= victim
            if glass & victim != 0 { setRegrow(victim, numbers.regrowTurns) }
            if move.slides {
                let files = (move.to & 7) - (move.from & 7)
                let ranks = (move.to >> 3) - (move.from >> 3)
                let before = move.to - files.signum() - 8 * ranks.signum()
                let landing = UInt64(1) << UInt64(before)
                if before != move.from, (occupied | blocked) & landing == 0 {
                    relocate(from, landing)
                    clearCastling(from)
                }
            }
            enPassant = -1
            return
        }

        if victim != 0 {
            let taken = kind(at: victim)
            remove(victim)
            progress = true
            if taken >= 1, taken <= 3 {
                updateCards(white: !isWhite) {
                    if taken == 1 { $0.fallenKnights += 1 } else if taken == 2 { $0.fallenBishops += 1 } else { $0.fallenRooks += 1 }
                }
            }
            updateCards(white: isWhite) { if $0.owned.contains(.toll) { $0.souls += 1 } }
        }

        switch move.flag {
        case 5:
            // Quick Castling: `to` holds the own Rook.
            let home = isWhite ? 0 : 56
            let right = move.to > move.from
            let kingTo = UInt64(1) << UInt64(home + (right ? 6 : 2))
            let rookTo = UInt64(1) << UInt64(home + (right ? 5 : 3))
            let shielded = shields & to != 0, glassy = glass & to != 0, left = regrow(to)
            remove(to)
            if from != kingTo { relocate(from, kingTo) }
            place(3, rookTo, white: isWhite)
            if shielded { shields |= rookTo }
            if glassy {
                glass |= rookTo
                setRegrow(rookTo, left)
            }
            castling &= isWhite ? ~3 : ~12
            updateCards(white: isWhite) { $0.owned.remove(.quickCastling) }
        case 3:
            relocate(from, to)
            relocate(to << 1, to >> 1)
        case 4:
            relocate(from, to)
            relocate(to >> 2, to << 1)
        default:
            let isPawn = pawns & from != 0
            let isKnight = knights & from != 0
            relocate(from, to)
            if isPawn {
                if move.from >> 3 != move.to >> 3 { progress = true }
                if move.promotion != 0 {
                    pawns &= ~to
                    white &= ~to
                    black &= ~to
                    place(move.promotion, to, white: isWhite)
                    heirs &= ~to
                    progress = true
                }
            } else if isKnight, cards(white: isWhite).owned.contains(.phantom),
                      (blocked | whiteSanctuaries | blackSanctuaries) & from == 0 {
                freshGhosts |= from
            }
        }
        enPassant = move.flag == 1 ? Int8((move.from + move.to) / 2) : -1
        clearCastling(from | to)
    }

    /// What the cards do once the turn is played, and the change of sides.
    mutating func finishTurn() {
        let isWhite = whiteToMove
        let cards = cards(white: isWhite)
        if !cards.owned.isEmpty || glass != 0 || shatters || whiteSanctuaries | blackSanctuaries != 0 { finishCards(cards, white: isWhite) }

        fadingGhosts = freshGhosts
        freshGhosts = 0
        whiteToMove = !isWhite
        halfmoves = progress ? 0 : halfmoves &+ 1
        progress = false

        if cards.owned.contains(.sixfold), isInCheck(white: !isWhite) {
            updateCards(white: isWhite) { $0.checks += 1 }
            if cards.checks + 1 >= numbers.checksToWin { sixfoldWon = true }
        }
    }

    private mutating func finishCards(_ cards: BotCards, white isWhite: Bool) {
        if cards.owned.contains(.toll), cards.souls >= numbers.tollCaptures { returnFallen(white: isWhite) }
        if cards.owned.contains(.doubleTime) {
            let every = numbers.doubleEvery
            updateCards(white: isWhite) { $0.doubleTurns = ($0.doubleTurns + 1) % every }
        }
        if cards.swapCooldown > 0 || cards.owned.contains(.swap) {
            updateCards(white: isWhite) { if $0.swapCooldown > 0 { $0.swapCooldown -= 1 } }
        }

        let own = pieces(white: isWhite)
        let blessed = (isWhite ? whiteSanctuaries : blackSanctuaries) & own & ~kings & ~shields
        if blessed != 0 {
            shields |= blessed
            if isWhite { whiteSanctuaries &= ~blessed } else { blackSanctuaries &= ~blessed }
        }
        if cards.owned.contains(.waitingPawn), let square = reinforcementSquare(white: isWhite) {
            place(0, square, white: isWhite)
            progress = true
            updateCards(white: isWhite) { $0.owned.remove(.waitingPawn) }
        }
        var broken = (regrow0 | regrow1 | regrow2) & own
        while broken != 0 {
            let bit = broken & (~broken + 1)
            broken ^= bit
            let left = regrow(bit)
            if shields & bit != 0 {
                setRegrow(bit, 0)
            } else {
                setRegrow(bit, left - 1)
                if left == 1 { shields |= bit }
            }
        }

        if shatters, fallen.nonzeroBitCount < Int(numbers.collapses) {
            ticks += 1
            if crack != 0, ticks >= numbers.fallTicks {
                collapse()
                fallen |= 1 << (crack - 1)
                crack = 0
                ticks = 0
            }
        }
    }

    private static let centreOut = [3, 4, 2, 5, 1, 6, 0, 7]

    /// Necromancer's Toll: the most valuable fallen piece comes back.
    private mutating func returnFallen(white isWhite: Bool) {
        let cards = cards(white: isWhite)
        let taken = occupied | blocked
        let back = isWhite ? 0 : 56
        for (kind, count, home) in [
            (3, cards.fallenRooks, [0, 7]), (2, cards.fallenBishops, [2, 5]), (1, cards.fallenKnights, [1, 6]),
        ] where count > 0 {
            let squares = home.map { back + $0 } + Self.centreOut.map { back + $0 }
                + Self.centreOut.map { back + $0 + (isWhite ? 8 : -8) }
            guard let square = squares.first(where: { taken & 1 << UInt64($0) == 0 }) else { continue }
            let bit = UInt64(1) << UInt64(square)
            place(kind, bit, white: isWhite)
            clearCastling(bit)
            progress = true
            let price = numbers.tollCaptures
            updateCards(white: isWhite) {
                $0.souls -= price
                if kind == 3 { $0.fallenRooks -= 1 } else if kind == 2 { $0.fallenBishops -= 1 } else { $0.fallenKnights -= 1 }
            }
            return
        }
    }

    private func reinforcementSquare(white isWhite: Bool) -> UInt64? {
        let own = pawns & pieces(white: isWhite)
        let taken = occupied | blocked
        var best: (Int, Int, Int)?
        var square: UInt64?
        for file in 0..<8 {
            let bit = UInt64(1) << UInt64((isWhite ? 8 : 48) + file)
            guard taken & bit == 0 else { continue }
            let rank = ((own & Self.fileA << UInt64(file)).nonzeroBitCount, abs(2 * file - 7), file)
            if best.map({ rank < $0 }) ?? true {
                best = rank
                square = bit
            }
        }
        return square
    }

    /// Shattered Board: the cracked squares fall.
    private mutating func collapse() {
        let squares = cracked
        var victims = occupied & squares & ~kings
        while victims != 0 {
            let bit = victims & (~victims + 1)
            victims ^= bit
            // The Pawn that has just moved two squares can no longer be taken in passing.
            if pawns & bit != 0, enPassant >= 0 {
                let behind = white & bit != 0 ? bit >> 8 : bit << 8
                if behind == 1 << UInt64(enPassant) { enPassant = -1 }
            }
            remove(bit)
        }
        clearCastling(squares & ~kings)
        voids |= squares
        freshGhosts &= ~squares
        fadingGhosts &= ~squares
        whiteSanctuaries &= ~squares
        blackSanctuaries &= ~squares
        progress = true
        for isWhite in [true, false] {
            let king = kings & pieces(white: isWhite)
            guard king & squares != 0, let refuge = refuge(for: king, white: isWhite, falling: squares) else { continue }
            relocate(king, refuge)
            castling &= isWhite ? ~3 : ~12
            enPassant = -1
        }
        if enPassant >= 0, squares & 1 << UInt64(enPassant) != 0 { enPassant = -1 }
    }

    private func refuge(for king: UInt64, white isWhite: Bool, falling: UInt64) -> UInt64? {
        var probe = self
        probe.fadingGhosts = freshGhosts
        probe.freshGhosts = 0
        probe.whiteToMove.toggle()
        probe.remove(king)
        let other = probe.kings & falling
        if other != 0 { probe.remove(other) }
        let from = king.trailingZeroBitCount
        let taken = occupied | blocked
        let free = (0..<64).filter { taken & 1 << UInt64($0) == 0 }.map { to -> (Int, Int, Int, Int) in
            let files = abs((to & 7) - (from & 7)), ranks = abs((to >> 3) - (from >> 3))
            let edge = to & 7 == 0 || to & 7 == 7 || to < 8 || to >= 56
            return (max(files, ranks), edge ? 1 : 0, files == 0 || ranks == 0 ? 0 : 1, to)
        }.sorted { $0 < $1 }.map { UInt64(1) << UInt64($0.3) }
        return free.first { bit in
            var placed = probe
            placed.place(5, bit, white: isWhite)
            return !placed.isInCheck(white: isWhite)
        } ?? free.first
    }

    // MARK: Attacks

    @inline(__always)
    func isInCheck(white isWhite: Bool) -> Bool {
        let king = kings & pieces(white: isWhite)
        guard king != 0 else { return false }
        return isAttacked(king.trailingZeroBitCount, white: isWhite)
    }

    /// Would the King of the given side, standing on `square`, be attacked? A Ghost that goes at the end
    /// of the running turn does not protect the King of the side to move.
    func isAttacked(_ square: Int, white isWhite: Bool) -> Bool {
        let wall = isWhite == whiteToMove ? voids | freshGhosts : blocked
        let target = UInt64(1) << UInt64(square)
        let enemies = isWhite ? black : white
        let attacker = isWhite ? blackCards.owned : whiteCards.owned
        let immune = (isWhite ? whiteCards.owned : blackCards.owned).contains(.monarch)
        let tables = BotTables.shared

        if knightMoves(tables, square) & enemies & knights != 0 { return true }
        if kingMoves(tables, square) & enemies & kings != 0 { return true }
        let enemyPawns = enemies & pawns
        if !immune, enemyPawns != 0 {
            let near = isWhite
                ? (target & ~Self.fileA) << 7 | (target & ~Self.fileH) << 9
                : (target & ~Self.fileA) >> 9 | (target & ~Self.fileH) >> 7
            if near & enemyPawns != 0 { return true }
        }
        let stop = occupied | wall
        let straight = enemies & (rooks | queens)
        if tables.lines[square] & straight != 0 {
            for direction in 0..<4 {
                if tables.firstOnRay(square, direction, stop) & straight & ~wall != 0 { return true }
            }
        }
        let slanted = enemies & (bishops | queens)
        if tables.diagonals[square] & slanted != 0 {
            for direction in 4..<8 {
                if tables.firstOnRay(square, direction, stop) & slanted & ~wall != 0 { return true }
            }
        }
        guard !attacker.isDisjoint(with: .geometry) else { return false }

        if attacker.contains(.forwardMarch), !immune {
            if (isWhite ? target << 8 : target >> 8) & enemyPawns != 0 { return true }
        }
        if attacker.contains(.knightlyMajesty), knightMoves(tables, square) & enemies & queens != 0 { return true }
        if attacker.contains(.flankGuard), tables.lines[square] & enemies & rooks != 0 {
            for direction in 0..<4 {
                let first = tables.firstOnRay(square, direction, stop)
                guard first & enemies & ~wall != 0 else { continue }
                let second = tables.firstOnRay(first.trailingZeroBitCount, direction, stop)
                if second & enemies & rooks & ~wall != 0 { return true }
            }
        }
        if attacker.contains(.ricochet), enemies & bishops != 0 {
            for (file, rank) in [(1, 1), (1, -1), (-1, 1), (-1, -1)] {
                if bouncedRay(square, file, rank, stop: stop).last & enemies & bishops & ~wall != 0 { return true }
            }
        }
        if attacker.contains(.monarch) {
            let king = enemies & kings
            for direction in 0..<8 where tables.rays[square * 8 + direction] & king != 0 {
                let mid = tables.step(square, direction)
                if mid >= 0, stop & 1 << UInt64(mid) == 0, tables.step(mid, direction) == king.trailingZeroBitCount { return true }
            }
        }
        return false
    }

    @inline(__always) private func knightMoves(_ tables: BotTables, _ square: Int) -> UInt64 { tables.knight[square] }
    @inline(__always) private func kingMoves(_ tables: BotTables, _ square: Int) -> UInt64 { tables.king[square] }

    /// The squares a Bishop reaches after bouncing once off the a- or h-file: the empty ones, and the
    /// first one in `stop`.
    func bouncedRay(_ square: Int, _ fileStep: Int, _ rankStep: Int, stop: UInt64) -> (empty: UInt64, last: UInt64) {
        var file = square & 7, rank = square >> 3, step = fileStep
        var bounced = false
        var empty: UInt64 = 0
        while true {
            if file + step < 0 || file + step > 7 {
                if bounced { return (empty, 0) }
                step = -step
                bounced = true
            }
            file += step
            rank += rankStep
            guard rank >= 0, rank < 8 else { return (empty, 0) }
            let bit = UInt64(1) << UInt64(rank * 8 + file)
            if stop & bit != 0 { return (empty, bounced ? bit : 0) }
            if bounced { empty |= bit }
        }
    }

    // MARK: Moves

    /// Everything the pieces and cards of the side to move allow, some of which may leave its King
    /// attacked. Leaves out swaps and turns of two moves.
    /// - capturesOnly: captures and promotions.
    /// Returns the number of moves written.
    func moves(into out: UnsafeMutablePointer<BotMove>, capturesOnly: Bool = false) -> Int {
        let isWhite = whiteToMove
        let own = isWhite ? white : black
        // No move lands on a King.
        let enemies = (isWhite ? black : white) & ~kings
        let wall = blocked
        let stop = occupied | wall
        let free = ~stop
        let quiet = capturesOnly ? 0 : free
        let targets = enemies & ~wall | quiet
        let owned = cards(white: isWhite).owned
        let tables = BotTables.shared
        var count = 0

        @inline(__always) func add(_ move: BotMove) {
            out[count] = move
            count += 1
        }
        @inline(__always) func addAll(_ from: Int, _ squares: UInt64, slidesBeyond near: UInt64? = nil) {
            var rest = squares
            while rest != 0 {
                let to = rest.trailingZeroBitCount
                rest &= rest - 1
                // A slide of one square is a step.
                add(BotMove(from: from, to: to, slides: near.map { $0 & 1 << UInt64(to) == 0 } ?? false))
            }
        }

        var rest = own & pawns
        let forward = isWhite ? 8 : -8
        while rest != 0 {
            let from = rest.trailingZeroBitCount
            let bit = rest & (~rest + 1)
            rest ^= bit
            let heir = heirs & bit != 0
            @inline(__always) func pawnMove(_ to: Int, flag: UInt32 = 0, slides: Bool = false) {
                let rank = isWhite ? to >> 3 : 7 - to >> 3
                if rank == 7 || heir && rank >= Int(numbers.heirRank) {
                    for kind in [4, 3, 2, 1] { add(BotMove(from: from, to: to, promotion: kind, flag: flag, slides: slides)) }
                } else if !capturesOnly || stop & 1 << UInt64(to) != 0 || flag == 2 {
                    add(BotMove(from: from, to: to, flag: flag, slides: slides))
                }
            }
            let ahead = from + forward
            // A Pawn never stands on the last rank.
            guard ahead >= 0, ahead < 64 else { continue }
            let aheadBit = UInt64(1) << UInt64(ahead)
            if free & aheadBit != 0 {
                pawnMove(ahead)
                if from >> 3 == (isWhite ? 1 : 6), free & 1 << UInt64(ahead + forward) != 0 {
                    pawnMove(ahead + forward, flag: 1, slides: true)
                }
            } else if owned.contains(.forwardMarch), enemies & ~wall & aheadBit != 0 {
                pawnMove(ahead)
            }
            for side in [-1, 1] where (from & 7) + side >= 0 && (from & 7) + side < 8 {
                let to = ahead + side
                let toBit = UInt64(1) << UInt64(to)
                if enemies & ~wall & toBit != 0 {
                    pawnMove(to)
                } else if to == Int(enPassant), free & toBit != 0,
                          enemies & pawns & 1 << UInt64(to - forward) != 0 {
                    pawnMove(to, flag: 2)
                }
                if owned.contains(.sidestep), free & 1 << UInt64(from + side) != 0 { pawnMove(from + side) }
            }
        }

        rest = own & knights
        while rest != 0 {
            let from = rest.trailingZeroBitCount
            rest &= rest - 1
            addAll(from, tables.knight[from] & targets)
        }
        rest = own & bishops
        while rest != 0 {
            let from = rest.trailingZeroBitCount
            rest &= rest - 1
            addAll(from, tables.slide(from, 4..<8, stop) & targets, slidesBeyond: tables.king[from])
            if owned.contains(.crossover) { addAll(from, tables.cross[from] & quiet) }
            if owned.contains(.ricochet) {
                for (file, rank) in [(1, 1), (1, -1), (-1, 1), (-1, -1)] {
                    // On the edge the bounce is an ordinary diagonal.
                    if from & 7 == (file < 0 ? 0 : 7) { continue }
                    let ray = bouncedRay(from, file, rank, stop: stop)
                    addAll(from, (ray.empty | ray.last) & targets)
                }
            }
        }
        rest = own & rooks
        while rest != 0 {
            let from = rest.trailingZeroBitCount
            rest &= rest - 1
            addAll(from, tables.slide(from, 0..<4, stop) & targets, slidesBeyond: tables.king[from])
            if owned.contains(.flankGuard) {
                for direction in 0..<4 {
                    let first = tables.firstOnRay(from, direction, stop)
                    guard first & own & ~wall != 0 else { continue }
                    addAll(from, tables.ray(first.trailingZeroBitCount, direction, stop) & targets)
                }
            }
        }
        rest = own & queens
        while rest != 0 {
            let from = rest.trailingZeroBitCount
            rest &= rest - 1
            addAll(from, tables.slide(from, 0..<8, stop) & targets, slidesBeyond: tables.king[from])
            if owned.contains(.knightlyMajesty) { addAll(from, tables.knight[from] & targets) }
        }

        let king = own & kings
        guard king != 0 else { return count }
        let from = king.trailingZeroBitCount
        addAll(from, tables.king[from] & targets)
        var castled: UInt64 = 0
        if !capturesOnly, castling & (isWhite ? 3 : 12) != 0 {
            let home = isWhite ? 0 : 56
            for (right, rook, empty, pass, to, flag) in [
                (UInt8(1), 7, UInt64(0x60), 5, 6, UInt32(3)), (UInt8(2), 0, UInt64(0x0E), 3, 2, UInt32(4)),
            ] where castling & (isWhite ? right : right << 2) != 0 {
                guard from == home + 4, own & rooks & 1 << UInt64(home + rook) != 0,
                      stop & empty << UInt64(home) == 0 else { continue }
                var probe = self
                probe.remove(king)
                guard !isAttacked(from, white: isWhite), !probe.isAttacked(home + pass, white: isWhite),
                      !probe.isAttacked(home + to, white: isWhite) else { continue }
                add(BotMove(from: from, to: home + to, flag: flag))
                castled |= 1 << UInt64(home + to)
            }
        }
        if !capturesOnly, owned.contains(.quickCastling), from >> 3 == (isWhite ? 0 : 7) {
            let home = isWhite ? 0 : 56
            for file in 0..<8 where own & rooks & 1 << UInt64(home + file) != 0 {
                // Ordinary castling wins for a Rook it can use.
                if file == 7, castled & 0x4000_0000_0000_0040 != 0 { continue }
                if file == 0, castled & 0x0400_0000_0000_0004 != 0 { continue }
                let right = home + file > from
                let path = Self.files(from & 7, right ? 6 : 2, home: home) | Self.files(file, right ? 5 : 3, home: home)
                let others = occupied & ~king & ~(1 << UInt64(home + file))
                if path & (others | wall) == 0 { add(BotMove(from: from, to: home + file, flag: 5)) }
            }
        }
        if owned.contains(.monarch) {
            for direction in 0..<8 {
                let mid = tables.step(from, direction)
                guard mid >= 0, free & 1 << UInt64(mid) != 0 else { continue }
                let to = tables.step(mid, direction)
                guard to >= 0, targets & 1 << UInt64(to) != 0, castled & 1 << UInt64(to) == 0 else { continue }
                add(BotMove(from: from, to: to, slides: true))
            }
        }
        return count
    }

    /// All squares between two files of a home rank, both included.
    private static func files(_ a: Int, _ b: Int, home: Int) -> UInt64 {
        var out: UInt64 = 0
        for file in min(a, b)...max(a, b) { out |= UInt64(1) << UInt64(home + file) }
        return out
    }

    /// Vanguard Swap: pairs of neighbours that may change places now.
    func swaps(into out: UnsafeMutablePointer<BotMove>) -> Int {
        let cards = cards(white: whiteToMove)
        guard cards.owned.contains(.swap), cards.swapCooldown == 0 else { return 0 }
        let own = pieces(white: whiteToMove)
        let ends: UInt64 = 0xFF00_0000_0000_00FF
        var count = 0
        var rest = own
        while rest != 0 {
            let square = rest.trailingZeroBitCount
            let bit = UInt64(1) << UInt64(square)
            rest ^= bit
            for step in [1, 8] {
                if step == 1, square & 7 == 7 { continue }
                let other = square + step
                guard other < 64 else { continue }
                let otherBit = UInt64(1) << UInt64(other)
                guard own & otherBit != 0, kind(at: bit) != kind(at: otherBit),
                      pawns & bit == 0 || otherBit & ends == 0, pawns & otherBit == 0 || bit & ends == 0
                else { continue }
                out[count] = BotMove(from: square, to: other, flag: BotMove.swapFlag)
                count += 1
            }
        }
        return count
    }

    // MARK: Key

    /// A number for the position, without the counters that only ever grow.
    var key: UInt64 {
        var hash: UInt64 = whiteToMove ? 0x9E37_79B9_7F4A_7C15 : 0xC2B2_AE3D_27D4_EB4F
        @inline(__always) func mix(_ value: UInt64) {
            let product = (hash ^ value).multipliedFullWidth(by: 0x9FB2_1C65_1E98_DF25)
            hash = product.high ^ product.low &+ 0xD6E8_FEB8_6659_FD93
        }
        mix(pawns)
        mix(knights)
        mix(bishops)
        mix(rooks)
        mix(queens)
        mix(kings)
        mix(white)
        mix(UInt64(castling) | UInt64(UInt8(bitPattern: enPassant)) << 8 | UInt64(crack) << 16 | UInt64(ticks) << 24
            | UInt64(fallen) << 32)
        if marks != 0 {
            mix(shields)
            mix(heirs)
            mix(regrow0)
            mix(regrow1 ^ regrow2 << 1 | regrow2 >> 63)
        }
        if blocked != 0 {
            mix(voids)
            mix(freshGhosts)
            mix(fadingGhosts)
        }
        if whiteSanctuaries | blackSanctuaries != 0 { mix(whiteSanctuaries ^ blackSanctuaries << 1) }
        for cards in [whiteCards, blackCards] where !cards.owned.isEmpty {
            mix(UInt64(cards.owned.rawValue) | UInt64(cards.souls) << 32 | UInt64(cards.checks) << 40
                | UInt64(cards.swapCooldown) << 48 | UInt64(cards.doubleTurns) << 56)
        }
        return hash
    }
}

/// Where pieces can go on an empty board. Built once.
final class BotTables: Sendable {
    static let shared = BotTables()

    /// Directions 0 to 3 are straight, 4 to 7 diagonal. Even ones run towards higher squares.
    static let directions = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (-1, 1), (1, -1)]

    let knight: [UInt64]
    let king: [UInt64]
    /// The four straight neighbours.
    let cross: [UInt64]
    let lines: [UInt64]
    let diagonals: [UInt64]
    /// `square * 8 + direction`, without the square itself.
    let rays: [UInt64]
    private let steps: [Int8]

    private init() {
        func bits(_ square: Int, _ offsets: [(Int, Int)]) -> UInt64 {
            offsets.reduce(0) { set, offset in
                let file = square & 7 + offset.0, rank = square >> 3 + offset.1
                guard (0..<8).contains(file), (0..<8).contains(rank) else { return set }
                return set | 1 << UInt64(rank * 8 + file)
            }
        }
        let jumps = [(1, 2), (2, 1), (2, -1), (1, -2), (-1, -2), (-2, -1), (-2, 1), (-1, 2)]
        knight = (0..<64).map { bits($0, jumps) }
        king = (0..<64).map { bits($0, Self.directions) }
        cross = (0..<64).map { bits($0, Array(Self.directions[0..<4])) }
        let rays = (0..<512).map { index in
            let (file, rank) = Self.directions[index & 7]
            return bits(index >> 3, (1...7).map { (file * $0, rank * $0) })
        }
        self.rays = rays
        lines = (0..<64).map { square in (0..<4).reduce(0) { $0 | rays[square * 8 + $1] } }
        diagonals = (0..<64).map { square in (4..<8).reduce(0) { $0 | rays[square * 8 + $1] } }
        steps = (0..<512).map { index in
            let bit = bits(index >> 3, [Self.directions[index & 7]])
            return bit == 0 ? -1 : Int8(bit.trailingZeroBitCount)
        }
    }

    /// The next square in a direction, or -1.
    @inline(__always) func step(_ square: Int, _ direction: Int) -> Int { Int(steps[square * 8 + direction]) }

    /// The nearest square of `stop` in a direction, as a bit, or 0.
    @inline(__always)
    func firstOnRay(_ square: Int, _ direction: Int, _ stop: UInt64) -> UInt64 {
        let hits = rays[square * 8 + direction] & stop
        guard hits != 0 else { return 0 }
        return direction & 1 == 0 ? hits & (~hits + 1) : 1 << UInt64(63 - hits.leadingZeroBitCount)
    }

    /// The squares up to and including the nearest one of `stop`.
    @inline(__always)
    func ray(_ square: Int, _ direction: Int, _ stop: UInt64) -> UInt64 {
        let whole = rays[square * 8 + direction]
        let first = firstOnRay(square, direction, stop)
        return first == 0 ? whole : whole & ~rays[first.trailingZeroBitCount * 8 + direction]
    }

    @inline(__always)
    func slide(_ square: Int, _ directions: Range<Int>, _ stop: UInt64) -> UInt64 {
        var out: UInt64 = 0
        for direction in directions { out |= ray(square, direction, stop) }
        return out
    }
}
