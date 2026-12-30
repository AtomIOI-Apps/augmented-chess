// Checks the identity token a phone gets from Sign in with Apple: signed by Apple, meant for this
// app, still valid, and asked for by the phone that sends it.

import Crypto
import CryptoExtras
import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public enum IdentityProblem: Error, Equatable, Sendable {
    /// The token is not good. The player has to sign in again.
    case refused
    /// Apple's keys cannot be read right now.
    case unavailable
}

/// Says who a token belongs to: Apple's own number for this person and this app.
public protocol IdentityVerifier: Sendable {
    func subject(of token: String, nonce: String) async throws(IdentityProblem) -> String
}

struct AppleKey: Decodable, Sendable {
    let kid: String
    let kty: String
    let n: String
    let e: String
}

private struct AppleKeys: Decodable { let keys: [AppleKey] }

public actor AppleIdentityVerifier: IdentityVerifier {
    static let issuer = "https://appleid.apple.com"
    static let keysURL = URL(string: "https://appleid.apple.com/auth/keys")!
    /// Keys are asked for again after a day, and for an unknown key at most once a minute.
    static let keysLast = 24.0 * 3600
    static let askAgain = 60.0
    /// The clocks here and at Apple may differ by so much.
    static let leeway = 60.0

    private let audience: String
    private let loadKeys: @Sendable () async throws -> Data
    private let now: @Sendable () -> Date
    private var keys: [String: AppleKey] = [:]
    private var loadedAt = Date.distantPast
    private var askedAt = Date.distantPast

    /// `audience`: the app's bundle identifier.
    public init(
        audience: String, now: @escaping @Sendable () -> Date = { Date() },
        loadKeys: @escaping @Sendable () async throws -> Data = AppleIdentityVerifier.download
    ) {
        self.audience = audience
        self.now = now
        self.loadKeys = loadKeys
    }

    @Sendable public static func download() async throws -> Data {
        var request = URLRequest(url: keysURL)
        request.timeoutInterval = 10
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw IdentityProblem.unavailable }
        return data
    }

    private struct Header: Decodable {
        let alg: String
        let kid: String
    }

    private struct Claims: Decodable {
        let iss: String
        let aud: String
        let sub: String
        let exp: Double
        let nonce: String?
    }

    public func subject(of token: String, nonce: String) async throws(IdentityProblem) -> String {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let header: Header = Self.json(parts[0]), header.alg == "RS256",
            let signature = Data(base64URL: parts[2])
        else { throw .refused }
        guard let key = try await key(header.kid), key.kty == "RSA", let n = Data(base64URL: key.n),
            let e = Data(base64URL: key.e), let rsa = try? _RSA.Signing.PublicKey(n: n, e: e)
        else { throw .refused }
        let signed = Data("\(parts[0]).\(parts[1])".utf8)
        guard
            rsa.isValidSignature(
                _RSA.Signing.RSASignature(rawRepresentation: signature), for: SHA256.hash(data: signed),
                padding: .insecurePKCS1v1_5)
        else { throw .refused }
        // Read only now that the signature is known to be Apple's.
        guard let claims: Claims = Self.json(parts[1]), claims.iss == Self.issuer, claims.aud == audience,
            claims.exp + Self.leeway > now().timeIntervalSince1970, !claims.sub.isEmpty,
            !nonce.isEmpty, claims.nonce == Secrets.sha256(nonce)
        else { throw .refused }
        return claims.sub
    }

    private func key(_ id: String) async throws(IdentityProblem) -> AppleKey? {
        let current = now()
        if let known = keys[id], current.timeIntervalSince(loadedAt) < Self.keysLast { return known }
        guard current.timeIntervalSince(askedAt) >= Self.askAgain else {
            if keys.isEmpty { throw .unavailable }
            return keys[id]
        }
        askedAt = current
        guard let data = try? await loadKeys(), let fresh = try? JSONDecoder().decode(AppleKeys.self, from: data) else {
            // Yesterday's key is better than nobody signing in.
            if let known = keys[id] { return known }
            throw .unavailable
        }
        keys = Dictionary(fresh.keys.map { ($0.kid, $0) }, uniquingKeysWith: { $1 })
        loadedAt = current
        return keys[id]
    }

    private static func json<T: Decodable>(_ part: Substring) -> T? {
        Data(base64URL: part).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}

extension Data {
    init?(base64URL text: some StringProtocol) {
        var plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        plain += String(repeating: "=", count: (4 - plain.count % 4) % 4)
        self.init(base64Encoded: plain)
    }
}

extension Secrets {
    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { byte in
            let hex = String(byte, radix: 16)
            return hex.count == 1 ? "0" + hex : hex
        }.joined()
    }
}
