import Foundation
import ChessCore

public enum GameMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case ranked, casual, duel
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .ranked: "Ranked"
        case .casual: "Casual"
        case .duel: "Duel"
        }
    }

    /// The one switch for Ranked. Off hides the mode, rank and Elo everywhere a player can reach;
    /// the rating logic and saved Ranked matches stay.
    public static let rankedEnabled = false

    /// The modes a player can pick, in picker order.
    public static var playable: [GameMode] { allCases.filter { $0 != .ranked || rankedEnabled } }
}

/// What is played, whoever the opponent is.
public enum GameKind: String, Codable, Sendable, CaseIterable {
    case augmented
    /// Real chess: the same board, clocks and endings, without a single augment.
    case classic

    public var title: String { self == .augmented ? "Augmented" : "Classic Chess" }
}

public enum MatchResult: String, Codable, Sendable {
    case win, loss, draw
    public var title: String {
        switch self {
        case .win: "Victory"
        case .loss: "Defeat"
        case .draw: "Draw"
        }
    }
    public var score: Double {
        switch self {
        case .win: 1
        case .loss: 0
        case .draw: 0.5
        }
    }
}

public enum EndReason: String, Codable, Sendable, CaseIterable {
    /// `kingCaptured` is for matches under rules 1 and 2, in old records and unfinished matches.
    case kingCaptured, sixfoldCheck, timeout, resignation, drawAgreed, stalemate, moveLimit
    case checkmate, repetition, fiftyMoves, insufficientMaterial, timeoutDraw
    /// Online: a player was away for a minute.
    case abandoned

    /// The value saved for apps that know only the first seven: an unknown one makes them drop the
    /// whole history.
    var savedForOlderApps: EndReason {
        switch self {
        case .checkmate: .kingCaptured
        case .repetition, .fiftyMoves, .insufficientMaterial, .timeoutDraw: .drawAgreed
        case .abandoned: .resignation
        case .kingCaptured, .sixfoldCheck, .timeout, .resignation, .drawAgreed, .stalemate, .moveLimit: self
        }
    }

    public var chip: String {
        switch self {
        case .kingCaptured: "KING CAPTURED"
        case .sixfoldCheck: "SIXFOLD CHECK"
        case .timeout: "ON TIME"
        case .resignation: "RESIGNED"
        case .drawAgreed: "DRAW AGREED"
        case .stalemate: "STALEMATE"
        case .moveLimit: "MOVE LIMIT"
        case .checkmate: "CHECKMATE"
        case .repetition: "DRAW BY REPETITION"
        case .fiftyMoves: "50-MOVE RULE"
        case .insufficientMaterial: "NOT ENOUGH PIECES"
        case .timeoutDraw: "OUT OF TIME, DRAW"
        case .abandoned: "ABANDONED"
        }
    }
}

public struct TimeControl: Codable, Hashable, Sendable, Identifiable {
    /// Initial minutes; nil means untimed.
    public var minutes: Int?
    public var increment: Int

    public init(minutes: Int?, increment: Int) {
        self.minutes = minutes
        self.increment = increment
    }

    public var id: String { label }
    public var label: String { minutes.map { "\($0)+\(increment)" } ?? "\u{221E}" }
    public var kind: String {
        guard let m = minutes else { return "Untimed" }
        let estimate = m * 60 + increment * 40
        if estimate < 180 { return "Bullet" }
        if estimate < 600 { return "Blitz" }
        return "Rapid"
    }
    /// "5+3 Blitz", "Untimed".
    public var longLabel: String { minutes == nil ? "Untimed" : "\(label) \(kind)" }

    public var clock: ClockConfig? {
        minutes.map { ClockConfig(initialMs: $0 * 60_000, incrementMs: increment * 1000) }
    }

    public static let bullet1 = TimeControl(minutes: 1, increment: 0)
    public static let blitz3 = TimeControl(minutes: 3, increment: 2)
    public static let blitz5 = TimeControl(minutes: 5, increment: 3)
    public static let rapid10 = TimeControl(minutes: 10, increment: 0)
    public static let rapid15 = TimeControl(minutes: 15, increment: 10)
    public static let untimed = TimeControl(minutes: nil, increment: 0)

    public static let presets: [TimeControl] = [bullet1, blitz3, blitz5, rapid10, rapid15, untimed]
    public static let ranked = blitz5
}

/// Tier ladder for the three draft stages.
public enum DraftStyle: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Declaration order is the order of the Casual setup list.
    case silverRush, classic, goldRush, prismaticChaos
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .silverRush: "Silver Rush"
        case .classic: "Classic Ladder"
        case .goldRush: "Gold Rush"
        case .prismaticChaos: "Prismatic Chaos"
        }
    }
    public var tiers: [AugmentTier] {
        switch self {
        case .silverRush: [.silver, .silver, .silver]
        case .classic: [.silver, .gold, .prismatic]
        case .goldRush: [.gold, .gold, .gold]
        case .prismaticChaos: [.prismatic, .prismatic, .prismatic]
        }
    }

    public var draftConfig: DraftConfig {
        var d = DraftConfig()
        d.tierPatterns = [TierPattern(tiers, weight: 1)]
        return d
    }
}

struct ScenarioCard: Hashable, Sendable {
    var id: AugmentID
    var owner = PlayerColor.white
    var counters: [String: Int] = [:]
    var cooldown = 0
    var uses: Int?
}

/// A fixed start position with scripted opponent replies. Only UI tests use one.
public struct MatchScenario: Hashable, Sendable {
    public let startFEN: String
    /// Replies like "a7a6"; the opponent plays the first one that is legal, else it searches as usual.
    public let replies: [String]
    /// Cards, Heirs and shields already in play.
    var cards: [ScenarioCard] = []
    var heirs: [Square] = []
    var shields: [Square] = []
    var brokenShields: [Square] = []
    /// White pieces Black has already taken.
    var lostByWhite: [PieceKind] = []
    /// Black pieces White has already taken.
    var lostByBlack: [PieceKind] = []
    /// The only cards the draft offers; nil for all.
    var pool: [AugmentID]?
    /// The card the opponent takes when it is offered; nil to let it choose. Keeps the filmed card for one side.
    var opponentPick: AugmentID?

    init(startFEN: String, replies: [String]) {
        self.startFEN = startFEN
        self.replies = replies
    }

    func deal(into state: inout MatchState) {
        for card in cards {
            var owned = OwnedAugment(id: card.id, stage: 0)
            owned.counters = card.counters
            owned.cooldown = card.cooldown
            owned.usesRemaining = card.uses
            state[player: card.owner].augments.append(owned)
        }
        func mark(_ squares: [Square], _ change: (inout PieceStatus) -> Void) {
            for square in squares {
                guard let id = state.position[square]?.id else { continue }
                var status = state.status(of: id)
                change(&status)
                state.statuses[id] = status
            }
        }
        mark(heirs) { $0.isHeir = true }
        mark(shields) { $0.shield = 1; $0.tags[GlassCannon.glassTag] = 1 }
        for (index, kind) in lostByWhite.enumerated() {
            state[player: .black].captured.append(Piece(kind, .white, id: 1000 + index))
        }
        for (index, kind) in lostByBlack.enumerated() {
            state[player: .white].captured.append(Piece(kind, .black, id: 1100 + index))
        }
        mark(brokenShields) { $0.tags[GlassCannon.glassTag] = 1; $0.tags[GlassCannon.regrowTag] = 4 }
    }

    func pick(in state: MatchState, for color: PlayerColor) -> Action? {
        guard let opponentPick, let draft = state.draft, !draft[color].locked else { return nil }
        return draft[color].offers.firstIndex { $0.current == opponentPick }.map { .draftPick(slot: $0) }
    }

    func reply(in actions: [Action]) -> Action? {
        for reply in replies {
            let match = actions.first { action in
                guard case .move(let move) = action else { return false }
                return "\(move.from)\(move.to)" == reply
            }
            if let match { return match }
        }
        return nil
    }
}

/// Who sits across the board.
public enum OpponentKind: Hashable, Sendable {
    case bot
    /// Two people, one device.
    case samePhone
    /// A friend on another device, through the referee.
    case remote
}

/// Configuration handed from the lobby (or rematch) into a live match.
public struct MatchSetup: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var mode: GameMode
    public var opponent: BotProfile?
    public var opponentName: String
    public var playerName: String
    public var timeControl: TimeControl
    public var draftStyle: DraftStyle
    public var playedWhite: Bool
    public var seed: UInt64?
    /// False plays classic chess: no drafts, so no augments.
    public var augmentsEnabled: Bool
    /// Nil for every real match; rematches and next matches never carry it over.
    public private(set) var scenario: MatchScenario?
    /// An online match against a friend. Rematches and next matches never carry it over: the
    /// referee starts those.
    public var isRemote = false
    /// The friend's picture in an online match, if the referee passed one on.
    public var opponentPicture: ProfilePicture?

    public init(id: UUID = UUID(), mode: GameMode, opponent: BotProfile?, opponentName: String,
                playerName: String, timeControl: TimeControl, draftStyle: DraftStyle,
                playedWhite: Bool = true, seed: UInt64? = nil, augmentsEnabled: Bool = true) {
        self.id = id
        self.mode = mode
        self.opponent = opponent
        self.opponentName = opponentName
        self.playerName = playerName
        self.timeControl = timeControl
        self.draftStyle = draftStyle
        self.playedWhite = playedWhite
        self.seed = seed
        self.augmentsEnabled = augmentsEnabled
    }

    public var opponentKind: OpponentKind {
        if isRemote { return .remote }
        return mode == .duel || opponent == nil ? .samePhone : .bot
    }

    public var kind: GameKind { augmentsEnabled ? .augmented : .classic }

    /// The draft schedule this match actually uses.
    public var effectiveDraftConfig: DraftConfig {
        augmentsEnabled && scenario?.cards.isEmpty != false ? draftStyle.draftConfig : .none
    }

    public var humanColor: PlayerColor { playedWhite ? .white : .black }
    public var opponentColor: PlayerColor { humanColor.opponent }

    /// Returns a fresh rematch setup with a new UUID and randomized seed.
    public func rematch(swapSides: Bool = false) -> MatchSetup {
        MatchSetup(mode: mode, opponent: opponent, opponentName: opponentName,
                   playerName: playerName, timeControl: timeControl, draftStyle: draftStyle,
                   playedWhite: swapSides ? !playedWhite : playedWhite, seed: nil,
                   augmentsEnabled: augmentsEnabled)
    }

    /// Fixed casual match for UI tests: same seed every run, untimed, plain chess, human plays White.
    public static var uiTest: MatchSetup {
        // A fixture, not the default opponent: the UI tests rely on this bot's replies and portrait.
        let bot = BotRoster.bot(id: "elena") ?? BotRoster.lowest
        return MatchSetup(mode: .casual, opponent: bot, opponentName: bot.name, playerName: "Player",
                          timeControl: .untimed, draftStyle: .classic, playedWhite: true, seed: 20261220,
                          augmentsEnabled: false)
    }

    /// The fixed UI-test match for two players on one phone (`-uiTestDuel`): a test plays both sides.
    public static var uiTestDuel: MatchSetup {
        var setup = uiTest
        setup.mode = .duel
        setup.opponent = nil
        setup.opponentName = "Guest"
        return setup
    }

    /// Two long names and more than an hour on the clocks (`-uiTestLongNames`): the fullest top bar.
    public static var uiTestLongNames: MatchSetup {
        var setup = uiTestDuel
        setup.playerName = "Maximiliana"
        setup.opponentName = "Bartholomew"
        setup.timeControl = TimeControl(minutes: 90, increment: 0)
        return setup
    }

    /// Same fixed UI-test match with augment drafts on (`-uiTestDraft`), used by `DraftOverlayUITests`.
    public static var uiTestDraft: MatchSetup {
        var setup = uiTest
        setup.augmentsEnabled = true
        return setup
    }

    /// The draft UI-test match in the Silver Rush style (`-uiTestSilver`).
    public static var uiTestSilver: MatchSetup {
        var setup = uiTestDraft
        setup.draftStyle = .silverRush
        return setup
    }

    /// The draft UI-test match with Gold cards (`-uiTestGold`): Ricochet Bishops, Knightly Majesty.
    public static var uiTestGold: MatchSetup {
        var setup = uiTestDraft
        setup.draftStyle = .goldRush
        return setup
    }

    /// The draft UI-test match with Prismatic cards (`-uiTestPrismatic`): Ascended Monarch, Sixfold Check.
    public static var uiTestPrismatic: MatchSetup {
        var setup = uiTestDraft
        setup.draftStyle = .prismaticChaos
        return setup
    }

    /// Ranked UI-test match two moves from a win (`-uiTestMate`), used by `BigMomentsUITests`:
    /// Qh5xf7 gives check, Ke8-d8 is the only answer, Qf7xf8 is mate.
    public static var uiTestMate: MatchSetup {
        var setup = uiTest
        setup.mode = .ranked
        setup.timeControl = .ranked
        setup.scenario = MatchScenario(startFEN: "r1b1kbnr/pppp1ppp/1qn5/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4",
                                       replies: ["e8d8"])
        return setup
    }

    /// UI-test matches with the new cards already in play (`-uiTestCards <name>`).
    public static func uiTestCards(_ name: String, startFEN: String? = nil) -> MatchSetup? {
        var scenario = MatchScenario(startFEN: startFEN ?? "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
                                     replies: ["a7a6", "a6a5"])
        let double = ScenarioCard(id: DoubleTime.id, counters: [DoubleTime.turnsKey: 4])
        let swap = ScenarioCard(id: VanguardSwap.id)
        var setup = uiTestDraft
        switch name {
        case "double": scenario.cards = [double]
        case "tactics":
            // The first step can capture (e4xd5) or castle.
            scenario = MatchScenario(startFEN: "rnbqkbnr/ppp1pppp/8/3p4/4P3/5N2/PPPPBPPP/RNBQK2R w KQkq - 0 1",
                                     replies: scenario.replies)
            scenario.cards = [double]
        case "swap": scenario.cards = [swap]
        case "sixfold":
            // Bf1-b5 is White's third check; Black already has four.
            scenario = MatchScenario(startFEN: "rnbqkbnr/ppp2ppp/3p4/8/8/8/PPPP1PPP/RNBQKBNR w KQkq - 0 1", replies: ["c7c6", "a7a6", "h7h6"])
            scenario.cards = [ScenarioCard(id: SixfoldCheck.id, counters: [SixfoldCheck.counterKey: 2]),
                              ScenarioCard(id: SixfoldCheck.id, owner: .black, counters: [SixfoldCheck.counterKey: 4])]
        case "sixthmate":
            // Ra1-a8 is White's sixth check and mate.
            scenario = MatchScenario(startFEN: "6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1", replies: [])
            scenario.cards = [ScenarioCard(id: SixfoldCheck.id, counters: [SixfoldCheck.counterKey: 5])]
        case "doublecheck":
            // Ne4-f6 opens the Rook's file: two vines, one of them from a Knight.
            scenario = MatchScenario(startFEN: "r2qk2r/ppp2ppp/8/8/4N3/8/PPPP1PPP/R1BQR1K1 w kq - 0 1", replies: ["e8f8", "a7a6"])
            // A card at the start keeps the draft away.
            scenario.cards = [ScenarioCard(id: SixfoldCheck.id)]
        case "cracks":
            // The corners: a Rook, an empty square it can go to, and a King that d4-d5 puts in check.
            scenario = MatchScenario(startFEN: startFEN ?? "r6k/pp3p1p/8/8/3P4/2Q5/PP2KPPP/R7 w - - 0 1",
                                     replies: scenario.replies)
            scenario.cards = [ScenarioCard(id: ShatteredBoard.id, owner: .black, counters: [ShatteredBoard.crackKey: 1])]
        case "collapse":
            // d1, e1, d8 and e8 fall after Black's reply: the Queens are lost and the Kings jump.
            scenario.cards = [ScenarioCard(id: ShatteredBoard.id, owner: .black,
                                           counters: [ShatteredBoard.crackKey: 4, ShatteredBoard.ticksKey: 4])]
        case "shatter":
            // From the pick to the first fall: cracks after the second turn, the fall after the third.
            setup.draftStyle = .prismaticChaos
            // Knights stand on the squares that go.
            scenario = MatchScenario(startFEN: "r1bqkb1r/pppppppp/n6n/8/8/N6N/PPPPPPPP/R1BQKB1R w KQkq - 0 1", replies: ["e7e6", "d7d6", "g7g6"])
            scenario.pool = [ShatteredBoard.id]
        case "heir":
            scenario = MatchScenario(startFEN: "4k3/p6p/8/2P5/8/8/5PPP/4K3 w - - 0 1", replies: scenario.replies)
            scenario.cards = [ScenarioCard(id: HeirApparent.id)]
            scenario.heirs = [.named("c5"), .named("f2")]
        case "black":
            // Seen from Black's side; White opens with a2-a3.
            setup.playedWhite = false
            scenario = MatchScenario(startFEN: "rnbqkbnr/pp1ppppp/8/8/2p5/8/PP1PPPPP/RNBQKBNR w KQkq - 0 1",
                                     replies: ["a2a3", "a3a4"])
            scenario.cards = [ScenarioCard(id: HeirApparent.id, owner: .black), ScenarioCard(id: GlassCannon.id, owner: .black)]
            scenario.heirs = [.named("c4"), .named("f7")]
            scenario.shields = [.named("a8"), .named("c8")]
            scenario.brokenShields = [.named("f8"), .named("h8")]
        case "toll":
            // e4xd5 is the fourth capture: the lost Rook returns to h1.
            scenario = MatchScenario(startFEN: "rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBN1 w Qkq - 0 1",
                                     replies: scenario.replies)
            scenario.cards = [ScenarioCard(id: NecromancersToll.id, counters: [NecromancersToll.soulsKey: 3])]
            scenario.lostByWhite = [.rook]
        case "rebuild":
            // The draft offers the two cards that rebuild an army at the pick.
            setup.draftStyle = .prismaticChaos
            scenario.pool = [Recombobulator.id, GlassCannon.id]
            scenario.opponentPick = Recombobulator.id
        case "glass":
            // The same pick; then h6xg5 runs into the armoured Bishop, whose glass grows back. The next draft offers the other card.
            setup.draftStyle = .prismaticChaos
            scenario = MatchScenario(startFEN: scenario.startFEN,
                                     replies: ["h7h6", "h6g5", "a7a6", "b7b6", "c7c6", "d7d6", "g7g6", "h6h5", "f7f6"])
            scenario.pool = [Recombobulator.id, GlassCannon.id]
            scenario.opponentPick = Recombobulator.id
        // One match for each of six cards: picked in a real draft, then used by plain moves.
        case "pick-cavalry":
            // Ng5 leaves a Ghost on f3: the Rook cannot go to f2 and stops in front of it.
            setup.draftStyle = .goldRush
            scenario = MatchScenario(startFEN: "3r1rk1/ppp1q1pp/2n1b3/4p3/8/2N2N2/PPP1Q1PP/2KR3R w - - 0 1",
                                     replies: ["f8f2", "f8f4"] + scenario.replies)
            scenario.pool = [PhantomCavalry.id, RicochetBishops.id]
            scenario.opponentPick = RicochetBishops.id
        case "pick-heir":
            // Two Pawns, so both are Heirs: c4-c5-c6 promotes.
            setup.draftStyle = .goldRush
            scenario = MatchScenario(startFEN: "r1bqkb1r/p2ppppp/5n2/8/2P5/5N2/5P2/R1BQKB1R w KQkq - 0 1", replies: scenario.replies)
            scenario.pool = [HeirApparent.id, RicochetBishops.id]
            scenario.opponentPick = RicochetBishops.id
        case "pick-toll":
            // Four captures in four turns: the Rook lost before comes back on a1.
            setup.draftStyle = .goldRush
            scenario = MatchScenario(startFEN: "r1bqkbnr/ppp2ppp/2n5/3pp3/4P3/5N2/PPPP1PPP/1NBQKB1R w Kkq - 0 1",
                                     replies: scenario.replies + ["h7h6", "h6h5"])
            scenario.pool = [NecromancersToll.id, RicochetBishops.id]
            scenario.opponentPick = RicochetBishops.id
            scenario.lostByWhite = [.rook]
        case "pick-swap":
            // The Pawn on d3 and the Bishop on e3 change places.
            setup.draftStyle = .goldRush
            scenario = MatchScenario(startFEN: "r2q1rk1/ppp2ppp/2np1n2/2b1p3/4P3/2NPBN2/PPP2PPP/R2QR1K1 w - - 0 1",
                                     replies: scenario.replies + ["h7h6", "h6h5"])
            scenario.pool = [VanguardSwap.id, RicochetBishops.id]
            scenario.opponentPick = RicochetBishops.id
        case "pick-rebuild":
            setup.draftStyle = .prismaticChaos
            scenario = MatchScenario(startFEN: "r2q1rk1/ppp1bppp/2n1bn2/1B1p2B1/3P4/2N2N2/PP2QPPP/R4RK1 w - - 0 1", replies: scenario.replies)
            scenario.pool = [Recombobulator.id, AscendedMonarch.id]
            scenario.opponentPick = AscendedMonarch.id
        case "pick-double":
            // The fifth turn is the double one: Ng5xe6.
            setup.draftStyle = .prismaticChaos
            scenario = MatchScenario(startFEN: "r2q1rk1/ppp2ppp/2npb3/2b1p3/2B1P3/3P1N2/PPP2PPP/R1BQ1RK1 w - - 0 1",
                                     replies: scenario.replies + ["a5a4", "b7b6", "b6b5"])
            scenario.pool = [DoubleTime.id, AscendedMonarch.id]
            scenario.opponentPick = AscendedMonarch.id
        case "badges":
            // Next to each other on the tallest pieces and the Knight.
            scenario.cards = [ScenarioCard(id: HeirApparent.id), ScenarioCard(id: GlassCannon.id)]
            scenario.heirs = [.named("a2"), .named("d2"), .named("e2"), .named("g2")]
            scenario.brokenShields = [.named("a1"), .named("b1"), .named("d1"), .named("e1"), .named("f1"), .named("g1")]
        case "marks":
            // Black's d5xc4 takes the Heir that has just moved.
            scenario = MatchScenario(startFEN: "rnbqkbnr/ppp1pppp/8/3p4/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
                                     replies: ["d5c4"] + scenario.replies)
            scenario.cards = [ScenarioCard(id: HeirApparent.id), ScenarioCard(id: GlassCannon.id)]
            scenario.heirs = [.named("c2"), .named("f2")]
            scenario.shields = [.named("a1"), .named("c1")]
            scenario.brokenShields = [.named("f1"), .named("h1")]
        case "frame":
            // Everything that lies on the frame beside the crack around the board; a1 falls with its armour.
            scenario.cards = [double, swap, ScenarioCard(id: GlassCannon.id),
                              ScenarioCard(id: ShatteredBoard.id, owner: .black, counters: [ShatteredBoard.crackKey: 1, ShatteredBoard.ticksKey: 4])]
            scenario.shields = [.named("a1"), .named("c1")]
            scenario.brokenShields = [.named("h1")]
        case "refused":
            // Plain chess: the Rook is pinned to the e-file; after Re2-e3 Black takes it with check.
            setup.augmentsEnabled = false
            scenario = MatchScenario(startFEN: "4r2k/7p/8/8/8/8/4R2P/4K1N1 w - - 0 1", replies: ["e8e3"])
        case "draw":
            // Plain chess: Ke1xd2 leaves two bare Kings.
            setup.augmentsEnabled = false
            scenario = MatchScenario(startFEN: "7k/8/8/8/8/8/3p4/4K3 w - - 0 1", replies: [])
        case "captured":
            // Plain chess, late: the widest counters on both sides, and e4xd5 takes the last Pawn.
            setup.augmentsEnabled = false
            scenario = MatchScenario(startFEN: "4k3/8/8/3p4/4P3/8/8/4K1N1 w - - 0 1", replies: ["e8e7", "e7d6"])
            let pieces: [PieceKind] = [.queen, .rook, .rook, .bishop, .bishop, .knight], pawns = [PieceKind](repeating: .pawn, count: 7)
            scenario.lostByWhite = pieces + pawns
            scenario.lostByBlack = pieces + [.knight] + pawns
        case "hud":
            scenario.cards = [double, swap, ScenarioCard(id: TwinStep.id, uses: 1)]
        case "foe":
            // The other player has three cards, with long names and a count.
            scenario.cards = [double, ScenarioCard(id: KnightlyMajesty.id, owner: .black), ScenarioCard(id: AscendedMonarch.id, owner: .black),
                              ScenarioCard(id: SixfoldCheck.id, owner: .black)]
        default: return nil
        }
        setup.scenario = scenario
        return setup
    }

    /// A fixed match with this moment's board, for the effect gallery.
    public static func effectGallery(_ freeze: EffectFreeze) -> MatchSetup {
        var setup = uiTest
        if let fen = EffectRegistry.cards[freeze.card]?.demo.fen {
            setup.scenario = MatchScenario(startFEN: fen.contains(" ") ? fen : fen + " w - - 0 1", replies: [])
        }
        return setup
    }
}

public struct MatchRecord: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var date: Date
    public var mode: GameMode
    public var opponentName: String
    public var opponentBotID: String?
    public var playedWhite: Bool
    public var result: MatchResult
    public var ratingBefore: Int?
    public var ratingAfter: Int?
    public var turns: Int
    public var durationSeconds: Int
    public var endReason: EndReason
    public var timeControl: TimeControl
    public var playerAugments: [String]
    public var opponentAugments: [String]
    public var stageTiers: [AugmentTier]
    /// True for a match against a friend online; nil otherwise (and in older saves).
    public var online: Bool?
    /// True for classic chess; nil otherwise (and in older saves).
    public var classic: Bool?

    public init(id: UUID = UUID(), date: Date, mode: GameMode, opponentName: String, opponentBotID: String?,
                playedWhite: Bool, result: MatchResult, ratingBefore: Int?, ratingAfter: Int?, turns: Int,
                durationSeconds: Int, endReason: EndReason, timeControl: TimeControl,
                playerAugments: [String], opponentAugments: [String], stageTiers: [AugmentTier], online: Bool? = nil,
                classic: Bool? = nil) {
        self.id = id
        self.date = date
        self.mode = mode
        self.opponentName = opponentName
        self.opponentBotID = opponentBotID
        self.playedWhite = playedWhite
        self.result = result
        self.ratingBefore = ratingBefore
        self.ratingAfter = ratingAfter
        self.turns = turns
        self.durationSeconds = durationSeconds
        self.endReason = endReason
        self.timeControl = timeControl
        self.playerAugments = playerAugments
        self.opponentAugments = opponentAugments
        self.stageTiers = stageTiers
        self.online = online
        self.classic = classic
    }

    public var ratingDelta: Int? {
        guard let a = ratingAfter, let b = ratingBefore else { return nil }
        return a - b
    }

    /// "Ranked · 12m ago", "Casual · Classic · 12m ago".
    public func meta(now: Date) -> String {
        let name = classic == true ? "\(mode.title) · Classic" : mode.title
        return "\(name) · \(Format.relative(date, now: now))"
    }

    /// What a match row shows: a mode that is switched off is not named.
    public func rowMeta(now: Date) -> String {
        GameMode.playable.contains(mode) ? meta(now: now) : Format.relative(date, now: now)
    }

    /// The rating change a match row shows: none while Ranked is off.
    public var rowRatingDelta: Int? { GameMode.rankedEnabled ? ratingDelta : nil }
}

extension MatchRecord {
    private enum CodingKeys: String, CodingKey {
        case id, date, mode, opponentName, opponentBotID, playedWhite, result, ratingBefore, ratingAfter, turns
        case durationSeconds, endReason, timeControl, playerAugments, opponentAugments, stageTiers, online
        case classic
        /// The end reason where `endReason` holds a stand-in for older apps.
        case exactEndReason
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Reasons are read as text: one this app does not know must not cost the whole history.
        let exact = try c.decodeIfPresent(String.self, forKey: .exactEndReason).flatMap(EndReason.init(rawValue:))
        let saved = EndReason(rawValue: try c.decode(String.self, forKey: .endReason))
        self.init(
            id: try c.decode(UUID.self, forKey: .id), date: try c.decode(Date.self, forKey: .date),
            mode: try c.decode(GameMode.self, forKey: .mode),
            opponentName: try c.decode(String.self, forKey: .opponentName),
            opponentBotID: try c.decodeIfPresent(String.self, forKey: .opponentBotID),
            playedWhite: try c.decode(Bool.self, forKey: .playedWhite),
            result: try c.decode(MatchResult.self, forKey: .result),
            ratingBefore: try c.decodeIfPresent(Int.self, forKey: .ratingBefore),
            ratingAfter: try c.decodeIfPresent(Int.self, forKey: .ratingAfter),
            turns: try c.decode(Int.self, forKey: .turns),
            durationSeconds: try c.decode(Int.self, forKey: .durationSeconds), endReason: exact ?? saved ?? .moveLimit,
            timeControl: try c.decode(TimeControl.self, forKey: .timeControl),
            playerAugments: try c.decode([String].self, forKey: .playerAugments),
            opponentAugments: try c.decode([String].self, forKey: .opponentAugments),
            stageTiers: try c.decode([AugmentTier].self, forKey: .stageTiers),
            online: try c.decodeIfPresent(Bool.self, forKey: .online),
            classic: try c.decodeIfPresent(Bool.self, forKey: .classic))
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(date, forKey: .date)
        try c.encode(mode, forKey: .mode)
        try c.encode(opponentName, forKey: .opponentName)
        try c.encodeIfPresent(opponentBotID, forKey: .opponentBotID)
        try c.encode(playedWhite, forKey: .playedWhite)
        try c.encode(result, forKey: .result)
        try c.encodeIfPresent(ratingBefore, forKey: .ratingBefore)
        try c.encodeIfPresent(ratingAfter, forKey: .ratingAfter)
        try c.encode(turns, forKey: .turns)
        try c.encode(durationSeconds, forKey: .durationSeconds)
        let saved = endReason.savedForOlderApps
        try c.encode(saved, forKey: .endReason)
        if saved != endReason { try c.encode(endReason.rawValue, forKey: .exactEndReason) }
        try c.encode(timeControl, forKey: .timeControl)
        try c.encode(playerAugments, forKey: .playerAugments)
        try c.encode(opponentAugments, forKey: .opponentAugments)
        try c.encode(stageTiers, forKey: .stageTiers)
        try c.encodeIfPresent(online, forKey: .online)
        try c.encodeIfPresent(classic, forKey: .classic)
    }
}

public enum BoardView: String, Codable, Sendable, CaseIterable {
    case threeD, topDown
    public var title: String { self == .threeD ? "3D" : "Top-down" }
}

public struct GameSettings: Codable, Equatable, Sendable {
    public var boardView: BoardView = .threeD
    public var showLegalMoves = true
    public var showCoordinates = true
    public var confirmMoves = false
    public var autoQueen = true
    public var soundVolume = 0.7
    public var haptics = true
    public var turnBoardToPlayer = true
    /// "3D effects". Optional so saves from older builds still decode; use `effects`.
    public var effects3D: EffectSetting?
    public var effects: EffectSetting {
        get { effects3D ?? .full }
        set { effects3D = newValue }
    }
    public init() {}
}

public struct PlayerProfile: Codable, Equatable, Sendable {
    /// The username, which other players see.
    public var name: String
    /// Not shown any more. Older builds cannot read a profile without it.
    public private(set) var crest = "crest-hooded"
    /// Raw value of a `ProfilePicture`. Optional so saves from older builds still decode; use `picture`.
    public var pictureID: String?
    /// The player's own picture, a small JPEG. It counts before `pictureID`.
    public var photo: Data?
    public var rating: Int
    public var peakRating: Int
    public var xp: Int
    public var rankedGames: Int
    public var boardTheme: String
    public var pieceTheme: String
    public var settings: GameSettings
    public var onboarded: Bool
    /// Remembered one-tap Play setup. Optional so saves from older builds still decode; use `prefs`.
    public var quickStart: QuickStartPrefs?
    /// The win streak the player last saw on the Play screen; growing past it pulses the flame.
    /// Optional so saves from older builds still decode.
    public var lastSeenStreak: Int?

    public init(name: String = "Player", rating: Int = Elo.startingRating) {
        self.name = name
        self.rating = rating
        peakRating = rating
        xp = 0
        rankedGames = 0
        boardTheme = BoardTheme.courtyard.rawValue
        pieceTheme = PieceTheme.classic.rawValue
        settings = GameSettings()
        onboarded = false
    }

    public static let xpPerLevel = 300
    public var level: Int { 1 + xp / Self.xpPerLevel }
    public var levelProgress: Double { Double(xp % Self.xpPerLevel) / Double(Self.xpPerLevel) }
    public var rank: Rank { Rank(rating: rating) }

    public static func xp(for result: MatchResult) -> Int {
        switch result {
        case .win: 120
        case .draw: 70
        case .loss: 45
        }
    }
}

public enum BoardTheme: String, Codable, Sendable, CaseIterable, Identifiable {
    case courtyard, porcelain, bamboo
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .courtyard: "Sunlit Courtyard"
        case .porcelain: "Morning Porcelain"
        case .bamboo: "Bamboo Garden"
        }
    }
    public var blurb: String {
        switch self {
        case .courtyard: "Ivory limestone and sage stone in a garden courtyard."
        case .porcelain: "White marble and blue-grey porcelain in soft window light."
        case .bamboo: "Honey wood and moss green under rustling bamboo."
        }
    }
    public var asset: String { "theme-\(rawValue)" }
}

public enum PieceTheme: String, Codable, Sendable, CaseIterable, Identifiable {
    case classic, boxwood
    public var id: String { rawValue }
    public var title: String { self == .classic ? "Ivory & Charcoal" : "Boxwood & Rosewood" }
}

