import Foundation
import XCTest
@testable import AppCore

@MainActor
final class AccountTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 1_000_000)

    private func match(_ result: MatchResult = .win, at seconds: Double, id: UUID = UUID()) -> MatchRecord {
        MatchRecord(id: id, date: Date(timeIntervalSince1970: seconds), mode: .casual, opponentName: "Isla", opponentBotID: "isla",
                    playedWhite: true, result: result, ratingBefore: nil, ratingAfter: nil, turns: 20, durationSeconds: 300,
                    endReason: .checkmate, timeControl: .blitz5, playerAugments: [], opponentAugments: [], stageTiers: [])
    }

    private func phone() -> AppStore {
        let store = AppStore(fileURL: nil)
        store.now = { [unowned self] in clock }
        return store
    }

    private func session(_ store: AppStore, _ server: LocalAccountServer, _ logins: MemoryLoginStore = MemoryLoginStore(),
                         delay: Duration = .seconds(3600)) -> AccountSession {
        AccountSession(store: store, server: server, logins: logins, delay: delay)
    }

    private func signIn(_ session: AccountSession, name: String? = nil) async {
        await session.signIn(identityToken: "t", nonce: "n", name: name)
        XCTAssertTrue(session.isSignedIn)
    }

    func testASecondPhoneGetsEverything() async {
        let server = LocalAccountServer()
        let first = phone(), second = phone()
        let game = UUID()
        first.record(match(at: 10, id: game))
        first.archive.save(Data("moves".utf8), id: game)
        let a = session(first, server), b = session(second, server)
        await signIn(a, name: "Rowan")
        XCTAssertEqual(first.profile.name, "Rowan")
        first.update { $0.boardTheme = "bamboo"; $0.settings.autoQueen = false }
        await a.syncNow()

        // Only looking at a new phone changes its profile. That must not win.
        clock += 100
        second.update { $0.lastSeenStreak = 0 }
        await signIn(b, name: "Other")
        XCTAssertEqual(second.profile, first.profile)
        XCTAssertEqual(second.matches, first.matches)
        XCTAssertEqual(second.archive.data(game), Data("moves".utf8))
        guard case .done = b.sync else { return XCTFail("\(b.sync)") }
    }

    func testTheWelcomeKnowsANewAccountFromAnOldOne() async {
        let server = LocalAccountServer()
        let first = phone(), second = phone()
        XCTAssertTrue(first.awaitsFirstPlayer)
        let a = session(first, server), b = session(second, server)
        await signIn(a, name: "Rowan")
        XCTAssertEqual(a.found, .newAccount)
        clock += 1
        first.update { $0.onboarded = true }
        XCTAssertFalse(first.awaitsFirstPlayer)
        await a.syncNow()
        XCTAssertEqual(a.found, .newAccount)
        await signIn(b)
        XCTAssertEqual(b.found, .existing)
        XCTAssertEqual(second.profile.name, "Rowan")
        XCTAssertFalse(second.awaitsFirstPlayer)
        _ = await b.signOut()
        XCTAssertNil(b.found)
    }

    func testAnUnreadAccountIsNotCalledNew() async {
        let server = LocalAccountServer()
        await server.replace(Data(#"{"version": 99}"#.utf8))
        let a = session(phone(), server)
        await signIn(a)
        XCTAssertNil(a.found)
    }

    func testOnlyAPhoneWithoutHistoryAwaitsAPlayer() {
        let store = phone()
        store.record(match(at: 10))
        XCTAssertFalse(store.awaitsFirstPlayer)
        XCTAssertFalse(AppStore.demo().awaitsFirstPlayer)
    }

    func testBothPhonesPlayedWhileApart() async {
        let server = LocalAccountServer()
        let first = phone(), second = phone()
        let a = session(first, server), b = session(second, server)
        await signIn(a)
        await signIn(b)
        first.record(match(at: 10))
        second.record(match(.loss, at: 20))
        clock += 1
        first.update { $0.name = "Old" }
        clock += 1
        second.update { $0.name = "New" }
        await a.syncNow()
        await b.syncNow()
        await a.syncNow()
        XCTAssertEqual(first.accountDocument, second.accountDocument)
        XCTAssertEqual(first.matches.map(\.result), [.loss, .win])
        XCTAssertEqual(first.profile.xp, PlayerProfile.xp(for: .win) + PlayerProfile.xp(for: .loss))
        XCTAssertEqual(first.profile.name, "New")
        // In step: nothing is written any more.
        let revision = await server.copy?.revision
        await b.syncNow()
        await a.syncNow()
        let after = await server.copy?.revision
        XCTAssertEqual(revision, after)
    }

    func testAnotherPhoneIsFasterThanThePut() async throws {
        let server = LocalAccountServer()
        let store = phone()
        let a = session(store, server)
        await signIn(a)
        store.record(match(at: 10))
        var other = store.accountDocument
        other.matches = [match(at: 30)]
        let data = try AppStore.encoder.encode(other)
        await server.setBeforePut { await $0.replace(data) }
        await a.syncNow()
        XCTAssertEqual(store.matches.count, 2)
        let copy = await server.copy
        let kept = try AccountDocument.read(try XCTUnwrap(copy).document)
        XCTAssertEqual(kept.matches.count, 2)
    }

    func testANewerDocumentIsNotWrittenOver() async {
        let server = LocalAccountServer()
        let newer = Data(#"{"version": 99}"#.utf8)
        await server.replace(newer)
        let store = phone()
        store.record(match(at: 10))
        let a = session(store, server)
        await signIn(a)
        XCTAssertEqual(a.sync, .failed(.updateNeeded))
        XCTAssertEqual(store.matches.count, 1)
        let kept = await server.copy?.document
        XCTAssertEqual(kept, newer)
    }

    func testSignOutTakesTheDataOffThePhoneOnlyWhenTheAccountHasIt() async {
        let server = LocalAccountServer()
        let store = phone(), logins = MemoryLoginStore()
        let a = session(store, server, logins)
        await signIn(a)
        let game = UUID()
        store.record(match(at: 10, id: game))
        store.archive.save(Data("moves".utf8), id: game)
        await server.fail(with: .offline)
        var left = await a.signOut()
        XCTAssertFalse(left)
        XCTAssertTrue(a.isSignedIn)
        XCTAssertEqual(store.matches.count, 1)

        await server.fail(with: nil)
        left = await a.signOut()
        XCTAssertTrue(left)
        XCTAssertNil(logins.login)
        XCTAssertFalse(a.isSignedIn)
        XCTAssertEqual(store.profile, PlayerProfile())
        XCTAssertTrue(store.matches.isEmpty)
        XCTAssertFalse(store.archive.has(game))

        await signIn(a)
        XCTAssertEqual(store.matches.count, 1)
        XCTAssertTrue(store.archive.has(game))
    }

    func testSignOutAnyway() async {
        let server = LocalAccountServer()
        let store = phone()
        let a = session(store, server)
        await signIn(a)
        await server.fail(with: .offline)
        let left = await a.signOut(anyway: true)
        XCTAssertTrue(left)
        XCTAssertFalse(a.isSignedIn)
    }

    func testAnEndedSessionKeepsTheData() async {
        let server = LocalAccountServer()
        let store = phone()
        let a = session(store, server)
        await signIn(a)
        store.record(match(at: 10))
        await server.forgetSessions()
        await a.syncNow()
        XCTAssertFalse(a.isSignedIn)
        XCTAssertEqual(a.problem, .signedOut)
        XCTAssertEqual(store.matches.count, 1)
        await signIn(a)
        XCTAssertNil(a.problem)
        XCTAssertEqual(store.matches.count, 1)
    }

    func testDeletingTheAccountKeepsThePhone() async {
        let server = LocalAccountServer()
        let store = phone()
        store.record(match(at: 10))
        let a = session(store, server)
        await signIn(a)
        await server.fail(with: .offline)
        var deleted = await a.deleteAccount()
        XCTAssertFalse(deleted)
        XCTAssertTrue(a.isSignedIn)
        await server.fail(with: nil)
        deleted = await a.deleteAccount()
        XCTAssertTrue(deleted)
        let copy = await server.copy
        XCTAssertNil(copy)
        XCTAssertFalse(a.isSignedIn)
        XCTAssertNil(store.syncedAccount)
        XCTAssertEqual(store.matches.count, 1)
    }

    func testAChangeSyncsByItself() async throws {
        let server = LocalAccountServer()
        let store = phone()
        let a = session(store, server, delay: .milliseconds(10))
        await signIn(a)
        store.record(match(at: 10))
        for _ in 0..<200 {
            if let copy = await server.copy, try AccountDocument.read(copy.document).matches.count == 1 { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("the match never reached the account")
    }

    func testOnlyTheNewestGamesKeepTheirMoves() async {
        let server = LocalAccountServer()
        let store = phone()
        let a = session(store, server)
        let old = UUID()
        store.record(match(at: 1, id: old))
        store.archive.save(Data("moves".utf8), id: old)
        await signIn(a)
        var games = await server.games
        XCTAssertNotNil(games[old])
        for i in 0..<GameArchive.limit { store.record(match(at: 10 + Double(i))) }
        await a.syncNow()
        games = await server.games
        XCTAssertNil(games[old])
    }

    func testTheAccountIsRememberedInTheFile() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ac-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let server = LocalAccountServer()
        let store = AppStore(fileURL: url)
        let a = session(store, server)
        await signIn(a)
        store.update { $0.name = "Rowan" }
        let again = AppStore(fileURL: url)
        XCTAssertEqual(again.syncedAccount, store.syncedAccount)
        XCTAssertNotNil(again.syncedAccount)
        XCTAssertEqual(again.profileChangedAt, store.profileChangedAt)
    }

    func testMergeNeverLosesExperience() {
        var a = AccountDocument(profile: PlayerProfile(), matches: [match(at: 1)])
        // More than the history explains: an older history was lost.
        a.profile.xp = 5_000
        let b = AccountDocument(profile: PlayerProfile(), matches: [match(at: 2)])
        for merged in [AccountDocument.merge(phone: a, account: b, joining: false), .merge(phone: b, account: a, joining: true)] {
            XCTAssertEqual(merged.profile.xp, 5_000)
            XCTAssertEqual(merged.matches.count, 2)
            XCTAssertEqual(AccountDocument.merge(phone: merged, account: merged, joining: false), merged)
        }
    }

    func testTheAddressOfTheAccounts() throws {
        XCTAssertEqual(HTTPAccountServer(try XCTUnwrap(RefereeAddress("wss://chess.example")))?.base.absoluteString,
                       "https://chess.example/v1/account")
        XCTAssertEqual(HTTPAccountServer(try XCTUnwrap(RefereeAddress("ws://127.0.0.1:9/v1/match")))?.base.absoluteString,
                       "http://127.0.0.1:9/v1/account")
    }
}
