// Player accounts: who may sign in, and what the app keeps for them. The player's data is stored
// as the app sends it; the server never looks inside.
//
// On disk, under `accounts/<account id>/`: `account.json` (ways to sign in and the hashes of the
// session tokens), `data.json` (profile and history) and `games/<game id>.json` (moves).

import Foundation

#if canImport(Glibc)
    import Glibc
#else
    import Darwin
#endif

struct SavedAccount: Codable, Sendable {
    struct Session: Codable, Sendable {
        /// SHA-256 of the token. The token itself is only on the phone.
        var hash: String
        var madeAt: Int
    }

    var id: String
    var madeAt: Int
    /// "apple:<number>". One account can have several.
    var identities: [String]
    var sessions: [Session]
}

/// The player's data and its number, which grows with every change.
struct AccountData: Codable, Sendable {
    var revision: Int
    var document: Data
}

enum AccountProblem: Error, Equatable {
    /// Not signed in, or not any more.
    case unauthorized
    case tooManyTries
    case full
    case tooBig
    case missing
    case badRequest
    case diskFailed
}

struct SignedIn: Codable, Sendable {
    var accountID: String
    var token: String
    var isNew: Bool
}

actor Accounts {
    private let folder: String
    private let limits: Limits
    private let time: RefereeTime
    private let log: Log
    private let files: Store

    private var accounts: [String: SavedAccount] = [:]
    private var byIdentity: [String: String] = [:]
    private var bySession: [String: String] = [:]
    private var tries: [String: [Int]] = [:]

    init(folder: String, limits: Limits, time: RefereeTime, log: Log) throws {
        self.folder = folder
        self.limits = limits
        self.time = time
        self.log = log
        files = try Store(folder: folder)
    }

    var count: Int { accounts.count }

    private func home(_ id: String) -> String { folder + "/" + id }
    private func games(_ id: String) -> String { home(id) + "/games" }

    /// Reads who has an account. A damaged one is left on disk, reported and out of reach.
    func restore() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        for name in names.sorted() where Self.isID(name) {
            guard let data = FileManager.default.contents(atPath: home(name) + "/account.json"),
                let account = try? JSONDecoder().decode(SavedAccount.self, from: data), account.id == name
            else {
                log("error: an account could not be read")
                continue
            }
            index(account)
        }
    }

    private static func isID(_ name: String) -> Bool {
        name.count == 32 && name.allSatisfy { $0.isHexDigit }
    }

    private func index(_ account: SavedAccount) {
        accounts[account.id] = account
        for identity in account.identities { byIdentity[identity] = account.id }
        for session in account.sessions { bySession[session.hash] = account.id }
    }

    private func save(_ account: SavedAccount) throws(AccountProblem) {
        guard let data = try? JSONEncoder().encode(account) else { throw .diskFailed }
        try write(data, to: home(account.id) + "/account.json")
    }

    private func write(_ data: Data, to path: String) throws(AccountProblem) {
        do {
            try files.write(data, to: path)
        } catch {
            log("error: account data not written (errno \((error as? StoreError)?.code ?? 0))")
            throw .diskFailed
        }
    }

    // MARK: Signing in

    /// Counts a try to sign in from this address.
    func countTry(_ address: String) throws(AccountProblem) {
        let now = time.now()
        let recent = (tries[address] ?? []).filter { now - $0 < limits.signInWindowMs }
        guard recent.count < limits.signInTries else { throw .tooManyTries }
        tries[address] = recent + [now]
    }

    func sweep() {
        let now = time.now()
        tries = tries.filter { $0.value.contains { now - $0 < limits.signInWindowMs } }
    }

    /// `identity` has been checked. Opens its account, or makes one.
    func signIn(_ identity: String) throws(AccountProblem) -> SignedIn {
        let now = time.now()
        let token = Secrets.hex(bytes: 32)
        let session = SavedAccount.Session(hash: Secrets.sha256(token), madeAt: now)
        if let id = byIdentity[identity], var account = accounts[id] {
            account.sessions.append(session)
            let dropped = account.sessions.dropLast(limits.sessionsPerAccount)
            account.sessions.removeFirst(dropped.count)
            try save(account)
            for old in dropped { bySession[old.hash] = nil }
            index(account)
            return SignedIn(accountID: id, token: token, isNew: false)
        }
        guard accounts.count < limits.maxAccounts else { throw .full }
        let account = SavedAccount(id: Secrets.hex(bytes: 16), madeAt: now, identities: [identity], sessions: [session])
        do {
            try FileManager.default.createDirectory(
                atPath: games(account.id), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            throw .diskFailed
        }
        try save(account)
        index(account)
        return SignedIn(accountID: account.id, token: token, isNew: true)
    }

    private func account(_ token: String) throws(AccountProblem) -> SavedAccount {
        guard let id = bySession[Secrets.sha256(token)], let account = accounts[id] else { throw .unauthorized }
        return account
    }

    /// Ends this phone's session. The other phones stay signed in.
    func signOut(_ token: String) throws(AccountProblem) {
        var account = try account(token)
        let hash = Secrets.sha256(token)
        account.sessions.removeAll { $0.hash == hash }
        try save(account)
        accounts[account.id] = account
        bySession[hash] = nil
    }

    /// Removes the account and everything in it, on every phone.
    func delete(_ token: String) throws(AccountProblem) {
        let account = try account(token)
        do {
            try FileManager.default.removeItem(atPath: home(account.id))
        } catch {
            log("error: an account could not be deleted")
            throw .diskFailed
        }
        accounts[account.id] = nil
        for identity in account.identities { byIdentity[identity] = nil }
        for session in account.sessions { bySession[session.hash] = nil }
    }

    // MARK: Data

    /// Nil before the first `put`.
    func data(_ token: String) throws(AccountProblem) -> AccountData? {
        let account = try account(token)
        let path = home(account.id) + "/data.json"
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        guard let raw = FileManager.default.contents(atPath: path),
            let data = try? JSONDecoder().decode(AccountData.self, from: raw)
        else {
            // Never as "no data yet": the phone would write over it.
            log("error: account data could not be read")
            throw .diskFailed
        }
        return data
    }

    /// Takes the document only if the phone has seen the newest one: `base` is its revision, 0 for none.
    /// The new revision, or nil when another phone was faster.
    func put(_ token: String, document: Data, base: Int) throws(AccountProblem) -> Int? {
        guard document.count <= limits.maxDocumentBytes else { throw .tooBig }
        let account = try account(token)
        let revision = try data(token)?.revision ?? 0
        guard revision == base else { return nil }
        guard let raw = try? JSONEncoder().encode(AccountData(revision: revision + 1, document: document)) else {
            throw .badRequest
        }
        try write(raw, to: home(account.id) + "/data.json")
        return revision + 1
    }

    // MARK: Games

    private func gamePath(_ account: SavedAccount, _ game: String) throws(AccountProblem) -> String {
        // Only a real UUID becomes part of a path.
        guard let id = UUID(uuidString: game) else { throw .badRequest }
        return games(account.id) + "/" + id.uuidString + ".json"
    }

    func gameIDs(_ token: String) throws(AccountProblem) -> [String] {
        let account = try account(token)
        return stored(account).sorted()
    }

    private func stored(_ account: SavedAccount) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: games(account.id))) ?? []
        return names.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }
    }

    func game(_ token: String, id: String) throws(AccountProblem) -> Data {
        let path = try gamePath(try account(token), id)
        guard let data = FileManager.default.contents(atPath: path) else { throw .missing }
        return data
    }

    func putGame(_ token: String, id: String, _ game: Data) throws(AccountProblem) {
        guard game.count <= limits.maxGameBytes else { throw .tooBig }
        let account = try account(token)
        let path = try gamePath(account, id)
        guard FileManager.default.fileExists(atPath: path) || stored(account).count < limits.gamesPerAccount else {
            throw .full
        }
        try write(game, to: path)
    }

    func deleteGame(_ token: String, id: String) throws(AccountProblem) {
        unlink(try gamePath(try account(token), id))
    }
}
