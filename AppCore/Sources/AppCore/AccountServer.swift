// The phone's side of the account routes. Tokens pass through here and are never logged.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum AccountError: Error, Equatable, Sendable {
    case offline
    /// The server does not know this phone's session any more.
    case signedOut
    /// Signing in was not accepted.
    case refused
    case busy
    /// The account was written by a later version of the app.
    case updateNeeded
    case missing
    case tooBig

    public var message: String {
        switch self {
        case .offline: "Can\u{2019}t reach the server. Your progress is safe on this phone and syncs later."
        case .signedOut: "You were signed out. Your progress is still on this phone."
        case .refused: "Signing in didn\u{2019}t work. Please try again."
        case .busy, .missing, .tooBig: "The server is busy. Please try again in a few minutes."
        case .updateNeeded: "Update the app to sync with your account."
        }
    }
}

public struct AccountLogin: Codable, Equatable, Sendable {
    public let accountID: String
    let token: String
}

struct AccountCopy: Equatable, Sendable {
    var revision: Int
    var document: Data
}

protocol AccountServer: Sendable {
    func signInWithApple(identityToken: String, nonce: String) async throws(AccountError) -> AccountLogin
    /// Nil when the account is still empty.
    func data(_ token: String) async throws(AccountError) -> AccountCopy?
    /// False when another phone has written since `base`.
    func put(_ token: String, document: Data, base: Int) async throws(AccountError) -> Bool
    func gameIDs(_ token: String) async throws(AccountError) -> [UUID]
    func game(_ token: String, id: UUID) async throws(AccountError) -> Data
    func putGame(_ token: String, id: UUID, _ game: Data) async throws(AccountError)
    func deleteGame(_ token: String, id: UUID) async throws(AccountError)
    func signOut(_ token: String) async throws(AccountError)
    func deleteAccount(_ token: String) async throws(AccountError)
}

struct HTTPAccountServer: AccountServer {
    let base: URL
    private let session: URLSession

    /// On the same host as the online matches.
    init?(_ address: RefereeAddress) {
        guard var parts = URLComponents(url: address.url, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = parts.scheme?.lowercased() == "ws" ? "http" : "https"
        parts.path = "/v1/account"
        parts.query = nil
        guard let url = parts.url else { return nil }
        base = url
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        session = URLSession(configuration: configuration)
    }

    private func send(_ method: String, _ path: String, token: String? = nil, body: Data? = nil,
                      headers: [String: String] = [:]) async throws(AccountError) -> (Int, Data, HTTPURLResponse) {
        var request = URLRequest(url: path.isEmpty ? base : base.appendingPathComponent(path))
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw .offline
        }
        guard let http = response as? HTTPURLResponse else { throw .offline }
        switch http.statusCode {
        case 200..<300, 409: return (http.statusCode, data, http)
        case 401: throw token == nil ? .refused : .signedOut
        case 404: throw .missing
        case 413: throw .tooBig
        default: throw .busy
        }
    }

    private static func read<T: Decodable>(_ data: Data) throws(AccountError) -> T {
        guard let value = try? JSONDecoder().decode(T.self, from: data) else { throw .busy }
        return value
    }

    func signInWithApple(identityToken: String, nonce: String) async throws(AccountError) -> AccountLogin {
        let body = try? JSONEncoder().encode(["identityToken": identityToken, "nonce": nonce])
        return try Self.read(try await send("POST", "apple", body: body).1)
    }

    func data(_ token: String) async throws(AccountError) -> AccountCopy? {
        let (status, data, response) = try await send("GET", "data", token: token)
        if status == 204 { return nil }
        guard let revision = response.value(forHTTPHeaderField: "Account-Revision").flatMap(Int.init) else { throw .busy }
        return AccountCopy(revision: revision, document: data)
    }

    func put(_ token: String, document: Data, base: Int) async throws(AccountError) -> Bool {
        try await send("PUT", "data", token: token, body: document, headers: ["Account-Base": "\(base)"]).0 != 409
    }

    func gameIDs(_ token: String) async throws(AccountError) -> [UUID] {
        try Self.read(try await send("GET", "games", token: token).1)
    }

    func game(_ token: String, id: UUID) async throws(AccountError) -> Data {
        try await send("GET", "games/\(id.uuidString)", token: token).1
    }

    func putGame(_ token: String, id: UUID, _ game: Data) async throws(AccountError) {
        _ = try await send("PUT", "games/\(id.uuidString)", token: token, body: game)
    }

    func deleteGame(_ token: String, id: UUID) async throws(AccountError) {
        _ = try await send("DELETE", "games/\(id.uuidString)", token: token)
    }

    func signOut(_ token: String) async throws(AccountError) {
        _ = try await send("POST", "signout", token: token)
    }

    func deleteAccount(_ token: String) async throws(AccountError) {
        _ = try await send("DELETE", "", token: token)
    }
}

/// An account server inside the app, for tests. Everybody who signs in is the same player.
actor LocalAccountServer: AccountServer {
    private(set) var copy: AccountCopy?
    private(set) var games: [UUID: Data] = [:]
    private var tokens: Set<String> = []
    private var accountID = UUID().uuidString
    private var failure: AccountError?
    /// Runs once, just before the next `put` looks at the revision: another phone being faster.
    private var beforePut: (@Sendable (LocalAccountServer) async -> Void)?

    private let signInTakes: Duration

    init(copy: AccountCopy? = nil, failure: AccountError? = nil, signInTakes: Duration = .zero) {
        self.copy = copy
        self.failure = failure
        self.signInTakes = signInTakes
    }

    /// `-uiTestAccountReturning`: the player has an account already. `-uiTestAccountOffline`: no answer.
    /// `-uiTestAccountSlow`: signing in takes a few seconds.
    static func forUITests(_ arguments: [String]) -> LocalAccountServer {
        var copy: AccountCopy?
        if arguments.contains("-uiTestAccountReturning") {
            let document = AccountDocument(profile: DemoData.profile(), matches: DemoData.matches(now: DemoData.defaultNow),
                                           profileChangedAt: DemoData.defaultNow)
            copy = (try? AppStore.encoder.encode(document)).map { AccountCopy(revision: 1, document: $0) }
        }
        return LocalAccountServer(copy: copy, failure: arguments.contains("-uiTestAccountOffline") ? .offline : nil,
                                  signInTakes: arguments.contains("-uiTestAccountSlow") ? .seconds(4) : .zero)
    }

    func fail(with failure: AccountError?) { self.failure = failure }
    func setBeforePut(_ action: @escaping @Sendable (LocalAccountServer) async -> Void) { beforePut = action }
    func replace(_ document: Data) { copy = AccountCopy(revision: (copy?.revision ?? 0) + 1, document: document) }
    func forgetSessions() { tokens = [] }

    private func check(_ token: String) throws(AccountError) {
        if let failure { throw failure }
        guard tokens.contains(token) else { throw .signedOut }
    }

    func signInWithApple(identityToken: String, nonce: String) async throws(AccountError) -> AccountLogin {
        try? await Task.sleep(for: signInTakes)
        if let failure { throw failure }
        let token = UUID().uuidString
        tokens.insert(token)
        return AccountLogin(accountID: accountID, token: token)
    }

    func data(_ token: String) async throws(AccountError) -> AccountCopy? {
        try check(token)
        return copy
    }

    func put(_ token: String, document: Data, base: Int) async throws(AccountError) -> Bool {
        try check(token)
        if let action = beforePut {
            beforePut = nil
            await action(self)
        }
        guard base == copy?.revision ?? 0 else { return false }
        copy = AccountCopy(revision: base + 1, document: document)
        return true
    }

    func gameIDs(_ token: String) async throws(AccountError) -> [UUID] {
        try check(token)
        return Array(games.keys)
    }

    func game(_ token: String, id: UUID) async throws(AccountError) -> Data {
        try check(token)
        guard let game = games[id] else { throw .missing }
        return game
    }

    func putGame(_ token: String, id: UUID, _ game: Data) async throws(AccountError) {
        try check(token)
        games[id] = game
    }

    func deleteGame(_ token: String, id: UUID) async throws(AccountError) {
        try check(token)
        games[id] = nil
    }

    func signOut(_ token: String) async throws(AccountError) {
        try check(token)
        tokens.remove(token)
    }

    func deleteAccount(_ token: String) async throws(AccountError) {
        try check(token)
        (copy, games, tokens, accountID) = (nil, [:], [], UUID().uuidString)
    }
}
