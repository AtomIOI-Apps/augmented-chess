import Crypto
import CryptoExtras
import Foundation
import XCTest

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@testable import RefereeKit

/// The token is the person's name; "bad" is refused.
private struct AnyoneVerifier: IdentityVerifier {
    func subject(of token: String, nonce: String) async throws(IdentityProblem) -> String {
        if token == "bad" { throw .refused }
        return token
    }
}

final class AccountTests: XCTestCase {
    private func start(folder: String = temporaryFolder(), _ change: (inout Limits) -> Void = { _ in }) async throws
        -> (RefereeServer, String)
    {
        let settings = TestServer.settings(folder: folder, change)
        return (try await RefereeServer.start(settings, log: Lines().log, verifier: AnyoneVerifier()), folder)
    }

    private func call(
        _ server: RefereeServer, _ method: String, _ path: String, token: String? = nil, body: Data? = nil,
        base: Int? = nil
    ) async throws -> (status: Int, data: Data, revision: Int?) {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(server.port)/v1/account" + path)!)
        request.httpMethod = method
        request.httpBody = body
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let base { request.setValue("\(base)", forHTTPHeaderField: "Account-Base") }
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as! HTTPURLResponse
        return (http.statusCode, data, http.value(forHTTPHeaderField: "Account-Revision").flatMap(Int.init))
    }

    private func signIn(_ server: RefereeServer, _ person: String) async throws -> SignedIn {
        let body = try JSONEncoder().encode(["identityToken": person, "nonce": "n"])
        let reply = try await call(server, "POST", "/apple", body: body)
        XCTAssertEqual(reply.status, 200)
        return try JSONDecoder().decode(SignedIn.self, from: reply.data)
    }

    func testDataFollowsThePlayerAndSurvivesARestart() async throws {
        let (server, folder) = try await start()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let first = try await signIn(server, "ann")
        XCTAssertTrue(first.isNew)
        var reply = try await call(server, "GET", "/data", token: first.token)
        XCTAssertEqual(reply.status, 204)
        reply = try await call(server, "PUT", "/data", token: first.token, body: Data("one".utf8), base: 0)
        XCTAssertEqual(reply.status, 200)
        XCTAssertEqual(reply.revision, 1)
        // Another phone that has not seen it.
        let second = try await signIn(server, "ann")
        XCTAssertFalse(second.isNew)
        XCTAssertEqual(second.accountID, first.accountID)
        reply = try await call(server, "PUT", "/data", token: second.token, body: Data("two".utf8), base: 0)
        XCTAssertEqual(reply.status, 409)
        let game = UUID().uuidString
        reply = try await call(server, "PUT", "/games/\(game)", token: second.token, body: Data("moves".utf8))
        XCTAssertEqual(reply.status, 200)
        await server.stop()

        let (again, _) = try await start(folder: folder)
        reply = try await call(again, "GET", "/data", token: first.token)
        XCTAssertEqual(reply.data, Data("one".utf8))
        XCTAssertEqual(reply.revision, 1)
        reply = try await call(again, "GET", "/games", token: first.token)
        XCTAssertEqual(try JSONDecoder().decode([String].self, from: reply.data), [game])
        reply = try await call(again, "GET", "/games/\(game)", token: first.token)
        XCTAssertEqual(reply.data, Data("moves".utf8))
        await again.stop()

        // No token is on disk, only its hash.
        let saved = try String(contentsOfFile: folder + "/accounts/\(first.accountID)/account.json", encoding: .utf8)
        XCTAssertFalse(saved.contains(first.token))
    }

    func testNobodyReadsAnothersData() async throws {
        let (server, folder) = try await start()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let ann = try await signIn(server, "ann")
        let bob = try await signIn(server, "bob")
        XCTAssertNotEqual(ann.accountID, bob.accountID)
        _ = try await call(server, "PUT", "/data", token: ann.token, body: Data("ann".utf8), base: 0)
        var status = try await call(server, "GET", "/data", token: bob.token).status
        XCTAssertEqual(status, 204)
        for (method, path) in [("GET", "/data"), ("PUT", "/data"), ("GET", "/games"), ("POST", "/signout"), ("DELETE", "")] {
            for token in [nil, "", "nonsense", ann.accountID] {
                status = try await call(server, method, path, token: token, body: method == "PUT" ? Data() : nil, base: 0).status
                XCTAssertEqual(status, 401, "\(method) \(path)")
            }
        }
        status = try await call(server, "PUT", "/games/..%2F..%2Faccount", token: bob.token, body: Data()).status
        XCTAssertEqual(status, 400)
        let refused = try await call(
            server, "POST", "/apple", body: try JSONEncoder().encode(["identityToken": "bad", "nonce": "n"]))
        XCTAssertEqual(refused.status, 401)
        await server.stop()
    }

    func testSignOutAndDelete() async throws {
        let (server, folder) = try await start()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let one = try await signIn(server, "ann")
        let two = try await signIn(server, "ann")
        var status = try await call(server, "POST", "/signout", token: one.token).status
        XCTAssertEqual(status, 200)
        status = try await call(server, "GET", "/data", token: one.token).status
        XCTAssertEqual(status, 401)
        status = try await call(server, "GET", "/data", token: two.token).status
        XCTAssertEqual(status, 204)
        status = try await call(server, "DELETE", "", token: two.token).status
        XCTAssertEqual(status, 200)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder + "/accounts/" + one.accountID))
        status = try await call(server, "GET", "/data", token: two.token).status
        XCTAssertEqual(status, 401)
        let fresh = try await signIn(server, "ann")
        XCTAssertTrue(fresh.isNew)
        XCTAssertNotEqual(fresh.accountID, one.accountID)
        await server.stop()
    }

    func testLimits() async throws {
        let (server, folder) = try await start {
            $0.signInTries = 4
            $0.sessionsPerAccount = 2
            $0.maxDocumentBytes = 1_000
            $0.maxGameBytes = 100
            $0.gamesPerAccount = 1
        }
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let tokens = [
            try await signIn(server, "ann").token, try await signIn(server, "ann").token,
            try await signIn(server, "ann").token,
        ]
        // The oldest phone is signed out.
        var status = try await call(server, "GET", "/data", token: tokens[0]).status
        XCTAssertEqual(status, 401)
        status = try await call(server, "GET", "/data", token: tokens[1]).status
        XCTAssertEqual(status, 204)
        let big = Data(repeating: 65, count: 1_001)
        status = try await call(server, "PUT", "/data", token: tokens[2], body: big, base: 0).status
        XCTAssertEqual(status, 413)
        status = try await call(server, "PUT", "/games/\(UUID().uuidString)", token: tokens[2], body: big).status
        XCTAssertEqual(status, 413)
        let game = UUID().uuidString
        for _ in 0..<2 {
            status = try await call(server, "PUT", "/games/\(game)", token: tokens[2], body: Data("a".utf8)).status
            XCTAssertEqual(status, 200)
        }
        status = try await call(server, "PUT", "/games/\(UUID().uuidString)", token: tokens[2], body: Data("a".utf8)).status
        XCTAssertEqual(status, 503)
        _ = try await signIn(server, "ann")
        let body = try JSONEncoder().encode(["identityToken": "ann", "nonce": "n"])
        status = try await call(server, "POST", "/apple", body: body).status
        XCTAssertEqual(status, 429)
        await server.stop()
    }

    func testWithoutASettingThereAreNoAccounts() async throws {
        let server = try await TestServer()
        let status = try await call(server.server, "GET", "/data", token: "x").status
        XCTAssertEqual(status, 404)
        await server.stop()
    }

    // MARK: Apple's tokens

    private func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func token(_ claims: [String: Any], key: _RSA.Signing.PrivateKey, kid: String = "k1", alg: String = "RS256") throws
        -> String
    {
        let head = base64URL(try JSONSerialization.data(withJSONObject: ["alg": alg, "kid": kid]))
        let body = base64URL(try JSONSerialization.data(withJSONObject: claims))
        let signature = try key.signature(
            for: SHA256.hash(data: Data("\(head).\(body)".utf8)), padding: .insecurePKCS1v1_5)
        return "\(head).\(body).\(base64URL(signature.rawRepresentation))"
    }

    func testAppleTokens() async throws {
        let key = try _RSA.Signing.PrivateKey(keySize: .bits2048)
        let other = try _RSA.Signing.PrivateKey(keySize: .bits2048)
        let parts = try key.publicKey.getKeyPrimitives()
        let keys = try JSONSerialization.data(withJSONObject: [
            "keys": [["kid": "k1", "kty": "RSA", "n": base64URL(parts.modulus), "e": base64URL(parts.publicExponent)]]
        ])
        let verifier = AppleIdentityVerifier(audience: "app", loadKeys: { keys })
        let good: [String: Any] = [
            "iss": "https://appleid.apple.com", "aud": "app", "sub": "001.abc",
            "exp": Date().timeIntervalSince1970 + 600, "nonce": Secrets.sha256("raw"),
        ]
        let subject = try await verifier.subject(of: try token(good, key: key), nonce: "raw")
        XCTAssertEqual(subject, "001.abc")

        func refused(_ token: String, nonce: String = "raw", _ what: String) async {
            do {
                _ = try await verifier.subject(of: token, nonce: nonce)
                XCTFail("accepted: \(what)")
            } catch {
                XCTAssertEqual(error, .refused, what)
            }
        }
        for (name, value) in [
            ("iss", "https://evil.example"), ("aud", "other"), ("exp", Date().timeIntervalSince1970 - 120), ("nonce", "raw"),
            ("sub", ""),
        ] as [(String, Any)] {
            var claims = good
            claims[name] = value
            await refused(try token(claims, key: key), name)
        }
        await refused(try token(good, key: key), nonce: "other", "another nonce")
        await refused(try token(good, key: other), "another key")
        await refused(try token(good, key: key, kid: "k2"), "unknown key")
        await refused(try token(good, key: key, alg: "none"), "no algorithm")
        await refused("a.b", "not a token")
        let pieces = try token(good, key: key).split(separator: ".")
        var changed = good
        changed["sub"] = "someone else"
        await refused(
            "\(pieces[0]).\(base64URL(try JSONSerialization.data(withJSONObject: changed))).\(pieces[2])", "changed claims")

        let offline = AppleIdentityVerifier(audience: "app", loadKeys: { throw URLError(.timedOut) })
        do {
            _ = try await offline.subject(of: try token(good, key: key), nonce: "raw")
            XCTFail("accepted without keys")
        } catch {
            XCTAssertEqual(error as? IdentityProblem, .unavailable)
        }
    }
}
