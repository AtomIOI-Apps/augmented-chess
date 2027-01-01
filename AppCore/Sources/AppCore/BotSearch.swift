import ChessCore

/// Looks ahead under standard endings (rules 3), cards included, and says what is best and what it is
/// worth. The bots choose their turns with it. It has no randomness, and with a limit in positions (`nodes`)
/// and turns (`depth`) the answer is the same on every device.
///
/// Scores are centipawns for the side to move. A forced mate is `mate` less the turns it takes.
public struct BotSearch: Sendable {
    /// Where the search stops: whatever comes first. At least one turn is always looked at.
    public struct Limit: Hashable, Sendable {
        /// Turns ahead, both sides counted. Exchanges are followed further.
        public var depth: Int
        /// Positions looked at.
        public var nodes: Int
        /// A safety stop for slow devices.
        public var seconds: Double

        public init(depth: Int = 40, nodes: Int = 1_000_000, seconds: Double = 5) {
            self.depth = depth
            self.nodes = nodes
            self.seconds = seconds
        }
    }

    public struct Choice: Hashable, Sendable {
        public let action: Action
        public let score: Int
    }

    public struct Answer: Sendable {
        /// Best first. Only the scores within the asked margin of the best are exact. The others are
        /// upper bounds.
        public let choices: [Choice]
        /// The last depth that was finished.
        public let depth: Int
        public let nodes: Int
    }

    public static let mate = 30_000
    /// Scores beyond this are forced mates.
    public static let surelyWon = 29_000

    public let engine: ChessEngine

    public init(engine: ChessEngine = ChessEngine()) {
        self.engine = engine
    }

    /// The best turn and its score. Nil when there is nothing to play or the match has other endings.
    public func best(in state: MatchState, limit: Limit = Limit()) -> Choice? {
        answer(in: state, limit: limit)?.choices.first
    }

    /// What one legal turn is worth to the side that plays it. Compare it with `best` at one more turn of depth or
    /// the same limit.
    public func score(of action: Action, in state: MatchState, limit: Limit = Limit()) -> Int? {
        answer(in: state, actions: [action], limit: limit)?.choices.first?.score
    }

    /// Every legal turn of the side to move, judged.
    /// - actions: only these legal turns.
    /// - margin: turns this close to the best get an exact score.
    public func answer(
        in state: MatchState, actions only: [Action]? = nil, limit: Limit = Limit(), margin: Int = 0
    ) -> Answer? {
        guard state.phase == .play, state.rules.isStandard else { return nil }
        let color = state.sideToMove
        let actions = only ?? engine.legalActions(state, for: color, includingOptionalMultiMoves: false)
            + engine.optionalMultiMoves(state, for: color).map { .multiMove($0) }
        let board = BotBoard(state, engine: engine)
        var roots: [Searcher.Root] = []
        for (index, action) in actions.enumerated() {
            guard let after = board.after(action) else { continue }
            var root = Searcher.Root(index: index, board: after)
            // The engine knows the positions that have already been on the board.
            if board.halfmoves >= 3, after.halfmoves > 0 {
                if let result = engine.resultOfCandidate(action, by: color, in: state) {
                    if let outcome = result.outcome, outcome.winner == nil { root.isDraw = true }
                    root.seenBefore = engine.hasOccurredBefore(result)
                }
            }
            roots.append(root)
        }
        guard !roots.isEmpty else { return nil }
        let searcher = Searcher(limit: limit, start: board)
        let depth = searcher.run(&roots, margin: margin)
        return Answer(choices: roots.map { Choice(action: actions[$0.index], score: $0.score) },
                      depth: depth, nodes: searcher.nodes)
    }
}

/// One search. Used once, by one thread.
private final class Searcher {
    struct Root {
        let index: Int
        let board: BotBoard
        var score = 0
        /// The turn ends the match without a winner.
        var isDraw = false
        /// The position has been on the board: the other side can go for the draw.
        var seenBefore = false

        init(index: Int, board: BotBoard) {
            self.index = index
            self.board = board
        }
    }

    private struct Entry {
        var key: UInt64 = 0
        var move: UInt32 = 0
        var score: Int16 = 0
        var depth: Int8 = -1
        /// 0 exact, 1 at least, 2 at most.
        var bound: UInt8 = 0
    }

    private static let deepest = 60
    private static let movesPerPly = 320
    private static let infinity = 32_000

    private let limit: BotSearch.Limit
    private let evaluation = BotEvaluation.shared
    private let deadline: ContinuousClock.Instant
    private(set) var nodes = 0
    private var stopped = false
    private var mayStop = false

    private let mask: Int
    private let table: UnsafeMutablePointer<Entry>
    private let moves: UnsafeMutablePointer<BotMove>
    private let ranks: UnsafeMutablePointer<Int32>
    private let history: UnsafeMutablePointer<Int32>
    private let killers: UnsafeMutablePointer<UInt32>
    /// Keys of the positions on the way to the present one.
    private let path: UnsafeMutablePointer<UInt64>
    private let reductions: [Int]

    init(limit: BotSearch.Limit, start: BotBoard) {
        self.limit = limit
        deadline = .now + .seconds(limit.seconds)
        var size = 1 << 12
        while size < limit.nodes / 2, size < 1 << 19 { size <<= 1 }
        mask = size - 1
        table = .allocate(capacity: size)
        table.initialize(repeating: Entry(), count: size)
        let plies = Self.deepest + 4
        moves = .allocate(capacity: plies * 2 * Self.movesPerPly)
        moves.initialize(repeating: .none, count: plies * 2 * Self.movesPerPly)
        ranks = .allocate(capacity: plies * 2 * Self.movesPerPly)
        ranks.initialize(repeating: 0, count: plies * 2 * Self.movesPerPly)
        history = .allocate(capacity: 2 * 4096)
        history.initialize(repeating: 0, count: 2 * 4096)
        killers = .allocate(capacity: plies * 2)
        killers.initialize(repeating: 0, count: plies * 2)
        path = .allocate(capacity: plies)
        path.initialize(repeating: 0, count: plies)
        path[0] = start.key
        reductions = (0..<64 * 64).map { index in
            let depth = index >> 6, number = index & 63
            guard depth >= 3, number >= 3 else { return 0 }
            // About 1 + log2(depth) * log2(number) / 4, in whole numbers so that every device agrees.
            func log(_ value: Int) -> Int {
                let whole = Int.bitWidth - 1 - value.leadingZeroBitCount
                return whole * 16 + (value - 1 << whole) * 16 >> whole
            }
            return (160 + log(depth) * log(number) / 4) / 256 + (number >= 8 ? 1 : 0)
        }
    }

    deinit {
        table.deallocate()
        moves.deallocate()
        ranks.deallocate()
        history.deallocate()
        killers.deallocate()
        path.deallocate()
    }

    // MARK: The turns to choose from

    /// Scores and sorts `roots`. Returns the last depth that was finished.
    func run(_ roots: inout [Root], margin: Int) -> Int {
        for i in roots.indices { roots[i].score = settled(roots[i]) ?? -quiet(roots[i].board, -Self.infinity, Self.infinity, 1) }
        sort(&roots)
        var finished = 0
        for depth in 1...max(1, min(limit.depth, Self.deepest - 20)) {
            // The first depth is always finished.
            mayStop = depth > 1
            var best = -Self.infinity
            var scored = roots
            var done = 0
            for i in roots.indices {
                let floor = max(-Self.infinity, best - margin - 1)
                var score: Int
                if let known = settled(roots[i]) {
                    score = known
                } else {
                    let board = roots[i].board
                    if i == 0 || margin > 0 && i < 4 {
                        score = -search(board, -Self.infinity, -floor, depth - 1, 1, mayPass: true)
                    } else {
                        // Late turns are looked at less deeply, unless they turn out well.
                        let less = margin > 0 ? 0 : min(depth - 1, reductions[min(63, depth) << 6 | min(63, i)])
                        score = -search(board, -floor - 1, -floor, depth - 1 - less, 1, mayPass: true)
                        if score > floor, less > 0, !stopped {
                            score = -search(board, -floor - 1, -floor, depth - 1, 1, mayPass: true)
                        }
                        if score > floor, !stopped {
                            score = -search(board, -Self.infinity, -floor, depth - 1, 1, mayPass: true)
                        }
                    }
                    if stopped { break }
                    if roots[i].seenBefore, score > 0 { score /= 8 }
                }
                scored[i].score = score
                best = max(best, score)
                done += 1
            }
            if stopped {
                // What was finished still counts: the old favourite came first, so a new best is a
                // real improvement.
                if done > 0 {
                    var head = Array(scored[..<done])
                    sort(&head)
                    roots = head + roots[done...].map { root in
                        var root = root
                        root.score = min(root.score, best - margin - 1)
                        return root
                    }
                }
                return finished
            }
            roots = scored
            sort(&roots)
            finished = depth
            if roots.count == 1, limit.depth >= Self.deepest - 20 { break }
            if abs(best) > BotSearch.surelyWon, BotSearch.mate - abs(best) <= depth { break }
        }
        return finished
    }

    private func sort(_ roots: inout [Root]) {
        // Stable, so that equal scores keep their order on every device.
        roots = roots.enumerated().sorted { ($0.element.score, $1.offset) > ($1.element.score, $0.offset) }.map(\.element)
    }

    private func settled(_ root: Root) -> Int? {
        if root.isDraw { return 0 }
        return root.board.sixfoldWon ? BotSearch.mate - 1 : nil
    }

    // MARK: Looking ahead

    private func countNode() {
        nodes += 1
        guard mayStop else { return }
        if nodes >= limit.nodes || nodes & 1023 == 0 && ContinuousClock.now > deadline { stopped = true }
    }

    /// The best score `board`'s side to move can reach, within alpha and beta.
    private func search(_ board: BotBoard, _ alphaIn: Int, _ betaIn: Int, _ depthIn: Int, _ ply: Int, mayPass: Bool) -> Int {
        let inCheck = board.isInCheck(white: board.whiteToMove)
        var depth = depthIn
        if inCheck { depth += 1 }
        if depth <= 0 || ply >= Self.deepest - 8 { return quiet(board, alphaIn, betaIn, ply) }
        countNode()
        if stopped { return 0 }

        let key = board.key
        if board.halfmoves >= 100 { return 0 }
        if board.halfmoves >= 4 {
            var back = ply - 4
            while back >= 0 {
                if path[back] == key { return 0 }
                back -= 2
            }
        }
        path[ply] = key

        // A shorter mate elsewhere cannot be beaten here.
        var alpha = max(alphaIn, -BotSearch.mate + ply)
        let beta = min(betaIn, BotSearch.mate - ply - 1)
        if alpha >= beta { return alpha }
        let isMainLine = beta - alpha > 1

        let slot = table + (Int(truncatingIfNeeded: key) & mask)
        var tableMove: UInt32 = 0
        if slot.pointee.key == key {
            let entry = slot.pointee
            tableMove = entry.move
            if !isMainLine, Int(entry.depth) >= depth, board.halfmoves < 90 {
                let score = fromTable(entry.score, ply)
                if entry.bound == 0 || entry.bound == 1 && score >= beta || entry.bound == 2 && score <= alpha { return score }
            }
        }

        let isWhite = board.whiteToMove
        let own = board.pieces(white: isWhite)
        let movesTwice = board.mayMoveTwice
        let standing = inCheck ? -Self.infinity : evaluation.score(board)
        if !inCheck, !isMainLine, abs(beta) < BotSearch.surelyWon {
            // Far ahead already.
            if depth <= 5, standing - 95 * depth >= beta { return standing }
            // Even passing keeps the other side below: a real turn will too.
            if mayPass, depth >= 3, standing >= beta, own & ~(board.pawns | board.kings) != 0 {
                var next = board
                next.enPassant = -1
                next.finishTurn()
                if !next.sixfoldWon {
                    let score = -search(next, -beta, -beta + 1, depth - 3 - depth / 5, ply + 1, mayPass: false)
                    if stopped { return 0 }
                    if score >= beta { return min(score, BotSearch.surelyWon) }
                }
            }
        }

        let list = moves + ply * 2 * Self.movesPerPly
        let order = ranks + ply * 2 * Self.movesPerPly
        var count = board.moves(into: list)
        if ply <= 3 { count += board.swaps(into: list + count) }
        rank(board, list, order, count, tableMove, ply)

        let hopeless = !inCheck && !isMainLine && !movesTwice && depth <= 4 && standing + 110 * depth + 60 <= alpha
        let mayTwinStep = ply <= 2 && depth >= 2 && board.cards(white: isWhite).owned.contains(.twinStep)
        var best = -Self.infinity
        var bestMove: UInt32 = 0
        var played = 0
        let alphaStart = alpha
        var triedSwaps = ply <= 3
        var i = 0
        while true {
            if i == count {
                // With nothing else to do, a swap may save the match.
                guard played == 0, !triedSwaps else { break }
                triedSwaps = true
                count += board.swaps(into: list + count)
                for j in i..<count { order[j] = 0 }
                if i == count { break }
            }
            pick(list, order, i, count)
            let move = list[i]
            let isLoud = order[i] >= Self.loud
            i += 1
            guard let next = board.after(move) else { continue }
            played += 1

            var score: Int
            if next.sixfoldWon {
                score = BotSearch.mate - ply - 1
            } else {
                let checks = hopeless || played > 3 ? next.isInCheck(white: !isWhite) : false
                if hopeless, played > 1, !isLoud, !checks, best > -BotSearch.surelyWon { continue }
                if played == 1 {
                    score = -search(next, -beta, -alpha, depth - 1, ply + 1, mayPass: true)
                } else {
                    var less = 0
                    if !isLoud, !inCheck, !checks {
                        less = reductions[min(63, depth) << 6 | min(63, played)]
                        if isMainLine, less > 0 { less -= 1 }
                    }
                    score = -search(next, -alpha - 1, -alpha, depth - 1 - less, ply + 1, mayPass: true)
                    if score > alpha, less > 0 { score = -search(next, -alpha - 1, -alpha, depth - 1, ply + 1, mayPass: true) }
                    if score > alpha, score < beta { score = -search(next, -beta, -alpha, depth - 1, ply + 1, mayPass: true) }
                }
                if stopped { return 0 }
            }
            // The same move followed by a second one in the same turn.
            if score < beta, !move.isSwap {
                let isPawn = board.pawns & 1 << UInt64(move.from) != 0
                if movesTwice || mayTwinStep && isPawn {
                    let second = secondStep(board, move, isLoud: isLoud, twin: !movesTwice, max(alpha, score), beta, depth, ply)
                    if stopped { return 0 }
                    score = max(score, second)
                }
            }

            if score > best {
                best = score
                if score > alpha {
                    alpha = score
                    bestMove = move.bits
                }
                if alpha >= beta {
                    if !isLoud, !move.isSwap { reward(move, isWhite, depth, ply) }
                    break
                }
            }
        }
        if played == 0 { return inCheck ? -BotSearch.mate + ply : 0 }

        if slot.pointee.key != key || Int(slot.pointee.depth) <= depth + 2 || best > alphaStart && best < beta {
            if bestMove == 0 { bestMove = tableMove }
            slot.pointee = Entry(key: key, move: bestMove, score: toTable(best, ply), depth: Int8(min(100, depth)),
                                 bound: best >= beta ? 1 : best > alphaStart ? 0 : 2)
        }
        return best
    }

    /// The best second move of a double turn that began with `first`, or minus infinity.
    private func secondStep(
        _ board: BotBoard, _ first: BotMove, isLoud: Bool, twin: Bool, _ alphaIn: Int, _ beta: Int, _ depth: Int, _ ply: Int
    ) -> Int {
        var middle = board
        middle.step(first)
        let list = moves + (ply * 2 + 1) * Self.movesPerPly
        let order = ranks + (ply * 2 + 1) * Self.movesPerPly
        // Near the end of the search only turns that take something.
        let onlyLoud = !isLoud && (twin || depth <= 3) || depth <= 1
        let count = middle.moves(into: list, capturesOnly: onlyLoud)
        rank(middle, list, order, count, 0, ply)
        var alpha = alphaIn
        var best = -Self.infinity
        var played = 0
        for i in 0..<count {
            pick(list, order, i, count)
            let move = list[i]
            // Twin Step: two different Pawns.
            if twin, move.from == first.to || middle.pawns & 1 << UInt64(move.from) == 0 { continue }
            var next = middle
            next.step(move)
            if twin { next.useTwinStep() }
            next.finishTurn()
            guard next.moverIsSafe else { continue }
            played += 1
            var score: Int
            if next.sixfoldWon {
                score = BotSearch.mate - ply - 1
            } else {
                let quietTurn = !isLoud && order[i] < Self.loud
                let less = 1 + (quietTurn ? 1 : 0) + (played > 6 ? 1 : 0)
                score = -search(next, -alpha - 1, -alpha, depth - 1 - less, ply + 1, mayPass: true)
                if score > alpha { score = -search(next, -beta, -alpha, depth - 1, ply + 1, mayPass: true) }
                if stopped { return 0 }
            }
            best = max(best, score)
            alpha = max(alpha, score)
            if alpha >= beta { break }
        }
        return best
    }

    /// Follows captures and promotions, and answers to check, until the board is calm.
    private func quiet(_ board: BotBoard, _ alphaIn: Int, _ beta: Int, _ ply: Int, checks: Int = 2) -> Int {
        countNode()
        if stopped { return 0 }
        var alpha = alphaIn
        let inCheck = checks > 0 && board.isInCheck(white: board.whiteToMove)
        var best = -Self.infinity
        var standing = 0
        if !inCheck || ply >= Self.deepest {
            standing = evaluation.score(board)
            if ply >= Self.deepest { return standing }
            // The next turn may be two moves, which this does not look at.
            if board.mayMoveTwice { standing += 60 }
            best = standing
            if best >= beta { return best }
            alpha = max(alpha, best)
        }
        let list = moves + ply * 2 * Self.movesPerPly
        let order = ranks + ply * 2 * Self.movesPerPly
        var count = board.moves(into: list, capturesOnly: !inCheck)
        if inCheck { count += board.swaps(into: list + count) }
        rank(board, list, order, count, 0, ply)
        var played = 0
        for i in 0..<count {
            pick(list, order, i, count)
            let move = list[i]
            if !inCheck {
                // Exchanges that lose material, and gains too small to matter.
                if order[i] < Self.loud { break }
                let gain = value(board, at: move.to) + (move.promotion == 4 ? 850 : 0)
                if standing + gain + 180 < alpha { continue }
            } else if played > 0, best > -BotSearch.surelyWon, order[i] < Self.loud {
                // One quiet way out of check is enough here.
                if played >= 3 { break }
            }
            guard let next = board.after(move) else { continue }
            played += 1
            let score = next.sixfoldWon ? BotSearch.mate - ply - 1
                : -quiet(next, -beta, -alpha, ply + 1, checks: inCheck ? checks - 1 : checks)
            if stopped { return 0 }
            if score > best {
                best = score
                alpha = max(alpha, score)
                if alpha >= beta { break }
            }
        }
        if inCheck, played == 0 { return -BotSearch.mate + ply }
        return best
    }

    // MARK: The order of moves

    /// Ranks from here on are captures and promotions that do not lose material.
    private static let loud: Int32 = 1 << 24

    private func value(_ board: BotBoard, at square: Int) -> Int {
        let bit = UInt64(1) << UInt64(square)
        return board.occupied & bit == 0 ? 0 : BotEvaluation.roughValue[board.kind(at: bit)]
    }

    private func rank(_ board: BotBoard, _ list: UnsafeMutablePointer<BotMove>, _ order: UnsafeMutablePointer<Int32>,
                      _ count: Int, _ tableMove: UInt32, _ ply: Int) {
        let isWhite = board.whiteToMove
        let enemies = board.pieces(white: !isWhite)
        let side = isWhite ? 0 : 4096
        let first = killers[ply * 2], second = killers[ply * 2 + 1]
        for i in 0..<count {
            let move = list[i]
            if move.bits == tableMove, tableMove != 0 {
                order[i] = .max
                continue
            }
            if move.isSwap {
                order[i] = 0
                continue
            }
            let target = UInt64(1) << UInt64(move.to)
            let takes = enemies & target != 0
            if takes || move.flag == 2 || move.promotion != 0 {
                let attacker = BotEvaluation.roughValue[board.kind(at: 1 << UInt64(move.from))]
                var gain = takes ? BotEvaluation.roughValue[board.kind(at: target)] : move.flag == 2 ? 100 : 0
                if takes, board.shields & target != 0 {
                    // It only breaks the shield.
                    order[i] = Int32(1000 + gain - attacker / 10)
                    continue
                }
                if move.promotion != 0 { gain += BotEvaluation.roughValue[move.promotion] - 100 }
                let safe = move.promotion == 0 ? gain >= attacker || !loses(board, move, gain: gain, attacker: attacker)
                    : move.promotion == 4
                order[i] = safe ? Self.loud + Int32(gain * 16 - attacker / 16) : Int32(gain - attacker) - (1 << 20)
            } else if move.bits == first {
                order[i] = Self.loud - 1
            } else if move.bits == second {
                order[i] = Self.loud - 2
            } else {
                order[i] = history[side + move.from * 64 + move.to]
            }
        }
    }

    /// Does the exchange that starts with `move` lose material? Follows the ordinary captures on the
    /// square, smallest piece first.
    private func loses(_ board: BotBoard, _ move: BotMove, gain: Int, attacker: Int) -> Bool {
        let tables = BotTables.shared
        let square = move.to
        let target = UInt64(1) << UInt64(square)
        var taken = (board.occupied & ~(1 << UInt64(move.from))) | board.blocked
        if move.flag == 2 { taken &= ~(board.whiteToMove ? target >> 8 : target << 8) }
        var white = !board.whiteToMove
        var gains = [gain]
        var onSquare = attacker
        while gains.count < 24 {
            let side = board.pieces(white: white) & taken & ~target
            guard side != 0 else { break }
            let pawns = side & board.pawns & (white
                ? (target & ~BotBoard.fileA) >> 9 | (target & ~BotBoard.fileH) >> 7
                : (target & ~BotBoard.fileA) << 7 | (target & ~BotBoard.fileH) << 9)
            var from = pawns
            if from == 0 { from = side & board.knights & tables.knight[square] }
            let slanted = side & (board.bishops | board.queens) & tables.diagonals[square]
            let straight = side & (board.rooks | board.queens) & tables.lines[square]
            let bishopReach = from == 0 && slanted != 0 ? tables.slide(square, 4..<8, taken) & slanted : 0
            if from == 0 { from = bishopReach & board.bishops }
            let rookReach = from == 0 && straight != 0 ? tables.slide(square, 0..<4, taken) & straight : 0
            if from == 0 { from = rookReach & board.rooks }
            if from == 0 { from = (bishopReach | rookReach) & board.queens }
            if from == 0 { from = side & board.kings & tables.king[square] }
            guard from != 0 else { break }
            from &= ~from + 1
            gains.append(onSquare - gains[gains.count - 1])
            onSquare = BotEvaluation.roughValue[board.kind(at: from)]
            taken &= ~from
            white.toggle()
        }
        var i = gains.count - 1
        while i > 0 {
            gains[i - 1] = -max(-gains[i - 1], gains[i])
            i -= 1
        }
        return gains[0] < 0
    }

    /// Brings the best of the moves from `i` on to `i`.
    @inline(__always)
    private func pick(_ list: UnsafeMutablePointer<BotMove>, _ order: UnsafeMutablePointer<Int32>, _ i: Int, _ count: Int) {
        var best = i
        var j = i + 1
        while j < count {
            if order[j] > order[best] { best = j }
            j += 1
        }
        guard best != i else { return }
        (list[i], list[best]) = (list[best], list[i])
        (order[i], order[best]) = (order[best], order[i])
    }

    private func reward(_ move: BotMove, _ isWhite: Bool, _ depth: Int, _ ply: Int) {
        if killers[ply * 2] != move.bits {
            killers[ply * 2 + 1] = killers[ply * 2]
            killers[ply * 2] = move.bits
        }
        let slot = history + ((isWhite ? 0 : 4096) + move.from * 64 + move.to)
        slot.pointee += Int32(depth * depth)
        if slot.pointee > 1 << 20 { for i in 0..<8192 { history[i] /= 2 } }
    }

    // MARK: Mates in the table count from the position, not from the start

    private func toTable(_ score: Int, _ ply: Int) -> Int16 {
        Int16(score > BotSearch.surelyWon ? score + ply : score < -BotSearch.surelyWon ? score - ply : score)
    }

    private func fromTable(_ score: Int16, _ ply: Int) -> Int {
        let score = Int(score)
        return score > BotSearch.surelyWon ? score - ply : score < -BotSearch.surelyWon ? score + ply : score
    }
}
