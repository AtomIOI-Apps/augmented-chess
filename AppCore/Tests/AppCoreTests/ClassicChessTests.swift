import Foundation
import XCTest
import ChessCore
import MatchLink
@testable import AppCore

/// Classic chess as a game mode: against a bot, on one phone and online.
@MainActor
final class ClassicChessTests: XCTestCase {
    private func classicPrefs() -> QuickStartPrefs {
        var prefs = QuickStartPrefs()
        prefs.kind = .classic
        return prefs
    }

    func testTheChoiceCoversBotsAndFriends() {
        let profile = PlayerProfile(name: "Rowan")
        for mode in [GameMode.casual, .duel] {
            let classic = QuickStart.setup(for: mode, prefs: classicPrefs(), profile: profile, augments: true)
            XCTAssertEqual(classic.kind, .classic)
            XCTAssertEqual(QuickStart.next(after: classic, profile: profile).kind, .classic, "a rematch stays classic")
            let usual = QuickStart.setup(for: mode, prefs: QuickStartPrefs(), profile: profile, augments: true)
            XCTAssertEqual(usual.kind, .augmented)
        }
        XCTAssertEqual(QuickStart.summary(for: .casual, prefs: classicPrefs(), profile: profile),
                       "5+3 Blitz · Classic Chess · Random side")
        XCTAssertEqual(QuickStart.summary(for: .duel, prefs: classicPrefs(), profile: profile),
                       "5+3 Blitz · Classic Chess")
    }

    func testTheChoiceIsRemembered() throws {
        let saved = try JSONEncoder().encode(classicPrefs())
        XCTAssertEqual(try JSONDecoder().decode(QuickStartPrefs.self, from: saved).kind, .classic)
        for old in ["{}", #"{"kind":"chess960"}"#] {
            XCTAssertEqual(try JSONDecoder().decode(QuickStartPrefs.self, from: Data(old.utf8)).kind, .augmented)
        }
        let setup = QuickStart.setup(for: .casual, prefs: classicPrefs(), profile: PlayerProfile(name: "A"), augments: true)
        let after = QuickStart.remembering(setup, in: QuickStartPrefs())
        XCTAssertEqual(after.kind, .classic)
        XCTAssertEqual(after.casual.draftStyle, .silverRush, "the draft style waits for the next augmented match")
    }

    /// A whole game against the bot, through the setup the Play button makes.
    func testABotMatchIsPlainChessToTheEnd() throws {
        var prefs = classicPrefs()
        prefs.casual.side = .white
        prefs.casual.timeControl = .untimed
        var setup = QuickStart.setup(for: .casual, prefs: prefs, profile: PlayerProfile(name: "Rowan"), augments: true)
        setup.seed = 5
        let c = MatchController(setup: setup, settings: settings())
        XCTAssertEqual(c.state.phase, .play)
        XCTAssertTrue(c.state.rules.isStandard, "check, checkmate and the draws of real chess")
        XCTAssertTrue(c.augmentSlots(for: .white).isEmpty)
        XCTAssertNil(c.nextDraftFullTurn)
        // Past turns 7 and 14, where an augmented match drafts.
        var dice = DeterministicRNG(seed: 11)
        while !c.isFinished, c.state.fullTurnsCompleted < 16 {
            if c.isHumanTurn {
                let moves = ChessEngine().legalActions(c.state, for: .white).compactMap { action -> Move? in
                    if case .move(let move) = action { move } else { nil }
                }
                let move = moves[Int(dice.next() % UInt64(moves.count))]
                c.tapSquare(move.from)
                c.tapSquare(move.to)
            } else {
                XCTAssertTrue(c.performBotActionIfNeeded())
            }
            XCTAssertNil(c.state.draft)
        }
        XCTAssertTrue(PlayerColor.allCases.allSatisfy { c.state[player: $0].augments.isEmpty })

        if !c.isFinished { c.resign() }
        let store = AppStore(fileURL: nil)
        let record = try XCTUnwrap(c.recordIfFinished(into: store))
        XCTAssertEqual(record.classic, true)
        XCTAssertEqual(record.stageTiers, [], "no draft gems in History")
        XCTAssertEqual(record.rowMeta(now: record.date), "Casual · Classic · \(Format.relative(record.date, now: record.date))")
        let reread = try JSONDecoder().decode(MatchRecord.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(reread.classic, true)
    }

    func testAnOnlineClassicMatchForBothPhones() throws {
        for kind in GameKind.allCases {
            let referee = LocalReferee()
            let phones = (0..<2).map { _ in
                OnlineSession(settings: settings(), seats: SavedSeatStore(fileURL: nil), wait: { _, _ in },
                              link: { referee.makeLink() })
            }
            phones[0].create(name: "Rowan", timeControl: .blitz5, kind: kind)
            referee.run()
            phones[1].join(code: referee.room?.code ?? "", name: "Morgan")
            referee.run()
            for phone in phones {
                let c = try XCTUnwrap(phone.controller)
                XCTAssertEqual(c.setup.kind, kind, "the friend's phone learns it from the referee")
                XCTAssertEqual(c.state.draft == nil, kind == .classic)
            }
        }
    }
}
