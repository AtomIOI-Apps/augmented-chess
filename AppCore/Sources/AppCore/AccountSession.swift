// The player's account on this phone: signing in and out, and keeping both sides the same.

import Foundation
import Observation

@MainActor
@Observable
public final class AccountSession {
    public enum Sync: Equatable, Sendable {
        case idle
        case running
        case done(Date)
        case failed(AccountError)
    }

    /// What the account held when this phone joined it.
    public enum Found: Equatable, Sendable {
        /// Nothing: this phone filled it.
        case newAccount
        /// The player's data, which is on this phone now.
        case existing
    }

    public private(set) var isSignedIn: Bool
    public private(set) var isSigningIn = false
    public private(set) var sync: Sync = .idle
    /// Why the last try to sign in failed, or why the player is signed out.
    public private(set) var problem: AccountError?

    /// Nil until the account and this phone agree for the first time after signing in.
    public private(set) var found: Found?

    @ObservationIgnored private let store: AppStore
    @ObservationIgnored private let server: any AccountServer
    @ObservationIgnored private let logins: any AccountLoginStore
    /// How long to wait after a change, so that several go together.
    @ObservationIgnored private let delay: Duration
    @ObservationIgnored private var login: AccountLogin?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var runAgain = false
    @ObservationIgnored private var waiting: Task<Void, Never>?

    init(store: AppStore, server: any AccountServer, logins: any AccountLoginStore, delay: Duration = .seconds(2)) {
        self.store = store
        self.server = server
        self.logins = logins
        self.delay = delay
        login = logins.login
        isSignedIn = login != nil
        store.onChange = { [weak self] in self?.syncSoon() }
    }

    /// The session the app is built with. Nil where accounts are not offered. `-uiTestAccount` uses a
    /// server inside the app; no other test or sample launch may touch the player's account.
    public static func make(enabled: Bool, arguments: [String], address: String?, store: AppStore) -> AccountSession? {
        if arguments.contains("-uiTestAccount") {
            return AccountSession(store: store, server: LocalAccountServer.forUITests(arguments), logins: MemoryLoginStore())
        }
        #if canImport(Security)
        guard enabled, !arguments.contains("-demo"), !arguments.contains(where: { $0.hasPrefix("-uiTest") }),
              let address = RefereeAddress(address), let server = HTTPAccountServer(address) else { return nil }
        return AccountSession(store: store, server: server, logins: KeychainLoginStore())
        #else
        return nil
        #endif
    }

    // MARK: Signing in

    /// `nonce`: the text whose SHA-256 was given to Apple. `name`: only there the first time.
    public func signIn(identityToken: String, nonce: String, name: String?) async {
        guard !isSignedIn, !isSigningIn else { return }
        isSigningIn = true
        problem = nil
        found = nil
        defer { isSigningIn = false }
        do {
            let login = try await server.signInWithApple(identityToken: identityToken, nonce: nonce)
            let given = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !given.isEmpty, store.profile.name == PlayerProfile().name {
                store.update { $0.name = String(given.prefix(18)) }
            }
            logins.login = login
            self.login = login
            isSignedIn = true
            await syncNow()
        } catch {
            problem = error
        }
    }

    public func signInFailed() { problem = .refused }

    /// Takes the player's data off this phone once the account has it. False when the account could
    /// not be reached, so something may be only here; `anyway` signs out all the same.
    public func signOut(anyway: Bool = false) async -> Bool {
        guard let login else { return true }
        await syncNow()
        guard self.login == login else { return true }
        guard case .done = sync else {
            guard anyway else { return false }
            return await finishSignOut(login)
        }
        return await finishSignOut(login)
    }

    private func finishSignOut(_ login: AccountLogin) async -> Bool {
        forgetLogin()
        store.reset()
        // The token is gone from the phone; the server's copy of it is only tidied up.
        try? await server.signOut(login.token)
        return true
    }

    /// Deletes the account on the server. What is on this phone stays.
    public func deleteAccount() async -> Bool {
        guard let login else { return true }
        do {
            try await server.deleteAccount(login.token)
        } catch AccountError.signedOut {
            // It may still exist: the player has to sign in again to delete it.
            sessionEnded()
            return false
        } catch {
            sync = .failed(error)
            return false
        }
        forgetLogin()
        store.leaveAccount()
        return true
    }

    private func forgetLogin() {
        waiting?.cancel()
        waiting = nil
        logins.login = nil
        login = nil
        isSignedIn = false
        found = nil
        sync = .idle
    }

    private func sessionEnded() {
        forgetLogin()
        store.leaveAccount()
        problem = .signedOut
    }

    // MARK: Syncing

    private func syncSoon() {
        guard isSignedIn, waiting == nil else { return }
        waiting = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.waiting = nil
            await self.syncNow()
        }
    }

    /// The app is on the screen again, or leaves it.
    public func syncInBackground() {
        guard isSignedIn else { return }
        Task { await syncNow() }
    }

    /// Returns when everything known at the call has been handled.
    public func syncNow() async {
        guard isSignedIn else { return }
        if let running {
            runAgain = true
            return await running.value
        }
        let task = Task {
            repeat {
                runAgain = false
                await syncOnce()
            } while runAgain && isSignedIn
            running = nil
        }
        running = task
        await task.value
    }

    private func syncOnce() async {
        guard let login else { return }
        sync = .running
        do throws(AccountError) {
            try await syncDocument(login)
            try await syncGames(login)
            guard self.login == login else { return }
            sync = .done(store.now())
        } catch {
            guard self.login == login else { return }
            if error == .signedOut { return sessionEnded() }
            sync = .failed(error)
        }
    }

    private func syncDocument(_ login: AccountLogin) async throws(AccountError) {
        var first: Found?
        for _ in 0..<5 {
            let copy = try await server.data(login.token)
            // Signed out in the meantime: nothing may come back onto the phone.
            guard self.login == login else { return }
            var merged = store.accountDocument
            var account: AccountDocument?
            if let copy {
                let read = try AccountDocument.read(copy.document)
                merged = .merge(phone: merged, account: read, joining: store.syncedAccount != login.accountID)
                account = read
            }
            if first == nil, store.syncedAccount != login.accountID { first = copy == nil ? .newAccount : .existing }
            if merged != store.accountDocument || store.syncedAccount != login.accountID {
                store.adopt(merged, account: login.accountID)
            }
            if merged == account {
                if let first { found = first }
                return
            }
            guard let data = try? AppStore.encoder.encode(merged) else { throw .busy }
            let written = try await server.put(login.token, document: data, base: copy?.revision ?? 0)
            guard self.login == login else { return }
            if written {
                if let first { found = first }
                return
            }
        }
        throw .busy
    }

    /// The moves of the newest games. After the document, so no phone finds moves without a match.
    private func syncGames(_ login: AccountLogin) async throws(AccountError) {
        guard self.login == login else { return }
        let there = Set(try await server.gameIDs(login.token))
        guard self.login == login else { return }
        let all = store.matches.map(\.id)
        let newest = all.prefix(GameArchive.limit)
        for old in all.dropFirst(GameArchive.limit) where there.contains(old) {
            try await server.deleteGame(login.token, id: old)
        }
        for id in newest {
            guard self.login == login else { return }
            if there.contains(id) {
                guard !store.archive.has(id) else { continue }
                do throws(AccountError) {
                    let game = try await server.game(login.token, id: id)
                    guard self.login == login else { return }
                    store.archive.save(game, id: id)
                } catch {
                    // One game less to review is no reason to stop.
                    guard error == .missing else { throw error }
                }
            } else if let game = store.archive.data(id) {
                do throws(AccountError) {
                    try await server.putGame(login.token, id: id, game)
                } catch {
                    guard error == .tooBig else { throw error }
                }
            }
        }
    }
}
