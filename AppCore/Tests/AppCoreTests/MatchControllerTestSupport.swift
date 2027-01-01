import Foundation
import XCTest
import ChessCore
@testable import AppCore

// MARK: - Fixtures

/// A do-nothing augment, so drafts have enough candidates per tier for 3 offers + rerolls
/// (the shipping catalog only has one augment per tier).
struct TestAugment: AugmentBehavior {
    var definition: AugmentDefinition
    init(_ id: String, _ tier: AugmentTier) {
        definition = AugmentDefinition(id: AugmentID(id), name: id, tier: tier,
                                       archetype: .boardControl, summary: "test augment")
    }
}

func richEngine() -> ChessEngine {
    var extra: [any AugmentBehavior] = []
    for tier in AugmentTier.allCases {
        for i in 0..<5 { extra.append(TestAugment("test-\(tier.rawValue)-\(i)", tier)) }
    }
    return ChessEngine(catalog: AugmentCatalog.standard.adding(extra))
}

/// The weakest bot that never misses a win.
let testBot = BotRoster.bot(id: "theo")!

let kingCaptureFEN = "4k3/8/8/8/8/8/4R3/4K3 w - - 0 1"
/// Ra1-a8 is mate.
let mateFEN = "6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1"
let promotionFEN = "4k3/P7/8/8/8/8/8/4K3 w - - 0 1"
let captureFEN = "4k3/8/8/3p4/4P3/8/8/4K3 w - - 0 1"

func settings(turn: Bool = true, confirm: Bool = false,
              autoQueen: Bool = true) -> GameSettings {
    var s = GameSettings()
    s.turnBoardToPlayer = turn
    s.confirmMoves = confirm
    s.autoQueen = autoQueen
    return s
}

func makeSetup(mode: GameMode = .casual, bot: BotProfile? = testBot,
                       style: DraftStyle = .classic, time: TimeControl = .untimed,
                       white: Bool = true, seed: UInt64 = 42) -> MatchSetup {
    MatchSetup(mode: mode, opponent: mode == .duel ? nil : bot,
               opponentName: mode == .duel ? "Morgan" : (bot?.name ?? "Bot"),
               playerName: "Rowan", timeControl: time, draftStyle: style,
               playedWhite: white, seed: seed)
}

func makeConfig(_ setup: MatchSetup, fen: String? = nil, drafts: Bool = false,
                        maxPlies: Int? = nil, rules number: Int = 2) -> MatchConfig {
    var rules = RuleConfig.forRules(number)!
    rules.maxPlies = maxPlies
    return MatchConfig(seed: MatchSeed(setup.seed ?? 1), rules: rules, clock: setup.timeControl.clock,
                       draft: drafts ? setup.draftStyle.draftConfig : .none, startFEN: fen, augmentPool: nil)
}

@MainActor
func duel(fen: String? = nil, time: TimeControl = .untimed, settings s: GameSettings = settings(),
                  drafts: Bool = false, maxPlies: Int? = nil, rules: Int = 2,
                  engine: ChessEngine = ChessEngine()) -> MatchController {
    let setup = makeSetup(mode: .duel, time: time)
    return MatchController(setup: setup, settings: s,
                           config: makeConfig(setup, fen: fen, drafts: drafts, maxPlies: maxPlies, rules: rules),
                           engine: engine)
}

@MainActor
func vsBot(mode: GameMode = .casual, bot: BotProfile = testBot, fen: String? = nil,
                   drafts: Bool = false, style: DraftStyle = .classic, time: TimeControl = .untimed,
                   white: Bool = true, settings s: GameSettings = settings(), maxPlies: Int? = nil,
                   rules: Int = 2, engine: ChessEngine = ChessEngine()) -> MatchController {
    let setup = makeSetup(mode: mode, bot: bot, style: style, time: time, white: white)
    return MatchController(setup: setup, settings: s,
                           config: makeConfig(setup, fen: fen, drafts: drafts, maxPlies: maxPlies, rules: rules),
                           engine: engine)
}

@MainActor
func tapMove(_ c: MatchController, _ from: String, _ to: String) {
    c.tapSquare(.named(from))
    c.tapSquare(.named(to))
}
