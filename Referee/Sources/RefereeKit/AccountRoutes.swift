// The HTTP side of accounts. Everything but signing in needs `Authorization: Bearer <token>`.
//
//   POST   /v1/account/apple        {"identityToken", "nonce"} -> {"accountID", "token", "isNew"}
//   GET    /v1/account/data         the document, its number in `Account-Revision`; 204 = none yet
//   PUT    /v1/account/data         with `Account-Base`; 200 and the new number, 409 = not the newest
//   GET    /v1/account/games        ["<game id>", ...]
//   GET, PUT, DELETE /v1/account/games/<game id>
//   POST   /v1/account/signout
//   DELETE /v1/account

import Foundation
import HTTPTypes
import Hummingbird
import NIOCore

struct AccountRoutes: Sendable {
    let accounts: Accounts
    let verifier: any IdentityVerifier
    let limits: Limits
    let trustedProxies: Set<String>

    static let revision = HTTPField.Name("Account-Revision")!
    static let base = HTTPField.Name("Account-Base")!

    struct AppleSignIn: Codable {
        var identityToken: String
        var nonce: String
    }

    func add(to router: Router<AccountContext>) {
        let group = router.group("v1/account")
        group.post("apple") { request, context in
            try await answer {
                try await accounts.countTry(address(request, context))
                let body = try await body(request, limit: 16 * 1024)
                guard let ask = try? JSONDecoder().decode(AppleSignIn.self, from: body) else {
                    throw AccountProblem.badRequest
                }
                let subject = try await verifier.subject(of: ask.identityToken, nonce: ask.nonce)
                return json(try JSONEncoder().encode(try await accounts.signIn("apple:" + subject)))
            }
        }
        group.get("data") { request, _ in
            try await answer {
                guard let data = try await accounts.data(token(request)) else { return Response(status: .noContent) }
                var response = json(data.document)
                response.headers[Self.revision] = "\(data.revision)"
                return response
            }
        }
        group.put("data") { request, _ in
            try await answer {
                let token = try token(request)
                guard let base = request.headers[Self.base].flatMap(Int.init), base >= 0 else {
                    throw AccountProblem.badRequest
                }
                // A token that is no good must not make the server read megabytes.
                _ = try await accounts.gameIDs(token)
                let document = try await body(request, limit: limits.maxDocumentBytes)
                guard let revision = try await accounts.put(token, document: document, base: base) else {
                    return Response(status: .conflict)
                }
                var response = Response(status: .ok)
                response.headers[Self.revision] = "\(revision)"
                return response
            }
        }
        group.get("games") { request, _ in
            try await answer { json(try JSONEncoder().encode(try await accounts.gameIDs(token(request)))) }
        }
        group.get("games/:id") { request, context in
            try await answer {
                json(try await accounts.game(token(request), id: try context.parameters.require("id")))
            }
        }
        group.put("games/:id") { request, context in
            try await answer {
                let token = try token(request)
                _ = try await accounts.gameIDs(token)
                let game = try await body(request, limit: limits.maxGameBytes)
                try await accounts.putGame(token, id: try context.parameters.require("id"), game)
                return Response(status: .ok)
            }
        }
        group.delete("games/:id") { request, context in
            try await answer {
                try await accounts.deleteGame(token(request), id: try context.parameters.require("id"))
                return Response(status: .ok)
            }
        }
        group.post("signout") { request, _ in
            try await answer {
                try await accounts.signOut(token(request))
                return Response(status: .ok)
            }
        }
        group.delete { request, _ in
            try await answer {
                try await accounts.delete(token(request))
                return Response(status: .ok)
            }
        }
    }

    private func address(_ request: Request, _ context: AccountContext) -> String {
        visitorAddress(
            peer: context.peer, forwarded: request.headers[HTTPField.Name("CF-Connecting-IP")!],
            trustedProxies: trustedProxies)
    }

    private func token(_ request: Request) throws(AccountProblem) -> String {
        guard let value = request.headers[.authorization], value.hasPrefix("Bearer ") else { throw .unauthorized }
        return String(value.dropFirst("Bearer ".count))
    }

    private func body(_ request: Request, limit: Int) async throws -> Data {
        do {
            return Data(buffer: try await request.body.collect(upTo: limit))
        } catch is NIOTooManyBytesError {
            throw AccountProblem.tooBig
        }
    }

    private func json(_ data: Data) -> Response {
        Response(
            status: .ok, headers: [.contentType: "application/json", .cacheControl: "no-store"],
            body: .init(byteBuffer: ByteBuffer(bytes: data)))
    }

    /// Problems become a status, never a text that says more.
    private func answer(_ body: () async throws -> Response) async throws -> Response {
        do {
            return try await body()
        } catch let problem as AccountProblem {
            return Response(status: Self.status(problem))
        } catch let problem as IdentityProblem {
            return Response(status: problem == .refused ? .unauthorized : .serviceUnavailable)
        }
    }

    static func status(_ problem: AccountProblem) -> HTTPResponse.Status {
        switch problem {
        case .unauthorized: .unauthorized
        case .tooManyTries: .tooManyRequests
        case .full, .diskFailed: .serviceUnavailable
        case .tooBig: .contentTooLarge
        case .missing: .notFound
        case .badRequest: .badRequest
        }
    }
}

/// Knows the socket's peer, which the limits are counted against.
struct AccountContext: RequestContext {
    var coreContext: CoreRequestContextStorage
    let peer: String

    init(source: ApplicationRequestContextSource) {
        coreContext = .init(source: source)
        peer = source.channel.remoteAddress?.ipAddress ?? "unknown"
    }
}
