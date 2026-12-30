// The HTTP side: `GET /v1/match` becomes a WebSocket, `GET /healthz` says ok, `/v1/account` is in
// `AccountRoutes`.

import Foundation
import HTTPTypes
import Hummingbird
import HummingbirdWebSocket
import Logging
import NIOCore
import NIOPosix
import Synchronization

/// The address limits are counted against: the socket's peer, or what a trusted proxy says it is.
func visitorAddress(peer: String, forwarded: String?, trustedProxies: Set<String>) -> String {
    guard trustedProxies.contains(peer), let forwarded, !forwarded.isEmpty else { return peer }
    return forwarded
}

public final class RefereeServer: Sendable {
    public let port: Int
    private let hub: Hub
    private let tasks: [Task<Void, Never>]
    private let log: Log

    private init(port: Int, hub: Hub, tasks: [Task<Void, Never>], log: Log) {
        self.port = port
        self.hub = hub
        self.tasks = tasks
        self.log = log
    }

    public struct CouldNotListen: Error {}

    /// Restores the rooms on disk and returns once the server is listening.
    public static func start(
        _ settings: Settings, time: RefereeTime = RefereeTime(), log: Log = .standardError,
        verifier: (any IdentityVerifier)? = nil
    ) async throws -> RefereeServer {
        let limits = settings.limits
        let store = try Store(folder: settings.dataFolder)
        let hub = Hub(limits: limits, store: store, time: time, log: log)
        await hub.restore()
        await hub.sweep()
        await hub.beat()

        // The library's own log could name peers, so it goes nowhere.
        let silent = Logger(label: "referee", factory: { _ in SwiftLogNoOpLogHandler() })
        let router = Router(context: AccountContext.self)
        router.get("healthz") { _, _ in "ok" }
        let trusted = settings.trustedProxies
        var accounts: Accounts?
        if let check = verifier ?? settings.appleAudience.map({ AppleIdentityVerifier(audience: $0) }) {
            let opened = try Accounts(
                folder: settings.dataFolder + "/accounts", limits: limits, time: time, log: log)
            await opened.restore()
            AccountRoutes(accounts: opened, verifier: check, limits: limits, trustedProxies: trusted).add(to: router)
            accounts = opened
        }
        let keptAccounts = accounts
        let forwardedName = HTTPField.Name("CF-Connecting-IP")!
        // Our own pings, see `Hub.serve`: the built-in ones give up after one.
        let socketConfiguration = WebSocketServerConfiguration(
            maxFrameSize: limits.maxMessageBytes, autoPing: .disabled)

        let upgrade: @Sendable (HTTPRequest, any Channel, Logger) throws -> ShouldUpgradeResult<
            WebSocketDataHandler<HTTP1WebSocketUpgradeChannel.Context>
        > = { request, channel, _ in
            guard request.path?.split(separator: "?").first == "/v1/match" else { return .dontUpgrade }
            let address = visitorAddress(
                peer: channel.remoteAddress?.ipAddress ?? "unknown", forwarded: request.headerFields[forwardedName],
                trustedProxies: trusted)
            let activity = Activity()
            try channel.pipeline.syncOperations.addHandler(ActivityHandler(activity), position: .first)
            if let bytes = limits.sendBufferBytes {
                _ = channel.setOption(ChannelOptions.socketOption(.so_sndbuf), value: .init(bytes))
            }
            return .upgrade([:]) { inbound, outbound, _ in
                await hub.serve(
                    inbound: inbound, outbound: outbound, channel: channel, address: address, activity: activity)
            }
        }

        let (ports, running) = AsyncStream.makeStream(of: Int.self)
        let application = Application(
            router: router,
            server: .http1WebSocketUpgrade(
                configuration: .init(http1: .init(idleTimeout: .seconds(30)), ws: socketConfiguration),
                shouldUpgrade: upgrade),
            configuration: .init(address: .hostname(settings.host, port: settings.port)),
            onServerRunning: { channel in
                running.yield(channel.localAddress?.port ?? 0)
            },
            logger: silent)

        let listening = Task {
            do {
                try await application.runService(gracefulShutdownSignals: [])
            } catch is CancellationError {
            } catch {
                log("error: the server stopped listening")
            }
            running.finish()
        }
        var iterator = ports.makeAsyncIterator()
        guard let port = await iterator.next() else { throw CouldNotListen() }

        let heartbeat = Task {
            while (try? await Task.sleep(for: limits.heartbeat)) != nil { await hub.beat() }
        }
        let sweeper = Task {
            while (try? await Task.sleep(for: limits.sweep)) != nil {
                await hub.sweep()
                await keptAccounts?.sweep()
            }
        }
        log("start: port \(port), rooms \(await hub.counts.rooms)")
        return RefereeServer(port: port, hub: hub, tasks: [heartbeat, sweeper, listening], log: log)
    }

    /// Saves every room, closes every socket and stops listening.
    public func stop() async {
        // Heartbeat and sweeper end first, so the last heartbeat is the one `Hub.stop` writes.
        for task in tasks.dropLast() {
            task.cancel()
            await task.value
        }
        let rooms = await hub.counts.rooms
        await hub.stop()
        tasks.last?.cancel()
        await tasks.last?.value
        log("stop: rooms \(rooms)")
    }
}
