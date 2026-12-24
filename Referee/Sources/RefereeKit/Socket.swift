// One phone's connection: a bounded outgoing queue, the first-message timeout, the message rate,
// and the pings.

import Foundation
import HummingbirdWebSocket
import Logging
import MatchLink
import NIOCore
import Synchronization

/// The sending side of a connection. `send` never waits, so a slow phone holds up nobody.
final class Socket: Sendable {
    let messages: AsyncStream<String>
    private let queue: AsyncStream<String>.Continuation
    private let channel: any Channel

    init(channel: any Channel, capacity: Int) {
        self.channel = channel
        (messages, queue) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingOldest(capacity))
    }

    func send(_ message: ServerMessage) {
        guard let data = try? JSONEncoder().encode(message) else { return }
        if case .dropped = queue.yield(String(decoding: data, as: UTF8.self)) { drop() }
    }

    /// Sends what is queued, then closes. A phone that does not answer is cut off shortly after.
    func close() {
        queue.finish()
        let channel = self.channel
        channel.eventLoop.scheduleTask(in: .seconds(3)) { channel.close(promise: nil) }
    }

    /// Closes at once.
    func drop() {
        queue.finish()
        channel.close(promise: nil)
    }
}

/// Counts pings since the last byte from the phone.
final class Activity: Sendable {
    private let unanswered = Mutex(0)

    func heard() { unanswered.withLock { $0 = 0 } }
    var count: Int { unanswered.withLock { $0 } }
    func pinged() { unanswered.withLock { $0 += 1 } }
}

/// Sits first in the channel's pipeline: a pong, like anything else, shows the phone is there.
final class ActivityHandler: ChannelInboundHandler, Sendable {
    typealias InboundIn = ByteBuffer
    typealias InboundOut = ByteBuffer

    private let activity: Activity

    init(_ activity: Activity) {
        self.activity = activity
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        activity.heard()
        context.fireChannelRead(data)
    }
}

/// A token bucket.
private struct RateLimit {
    var tokens: Double
    var last = ContinuousClock.now
    let perSecond: Double
    let burst: Double

    init(perSecond: Int, burst: Int) {
        self.perSecond = Double(perSecond)
        self.burst = Double(burst)
        tokens = Double(burst)
    }

    mutating func take() -> Bool {
        let now = ContinuousClock.now
        let parts = (now - last).components
        last = now
        tokens = min(burst, tokens + (Double(parts.seconds) + Double(parts.attoseconds) / 1e18) * perSecond)
        guard tokens >= 1 else { return false }
        tokens -= 1
        return true
    }
}

extension Hub {
    /// Runs one WebSocket until it closes.
    nonisolated func serve(
        inbound: WebSocketInboundStream, outbound: WebSocketOutboundWriter, channel: any Channel,
        address: String, activity: Activity
    ) async {
        let limits = self.limits
        let socket = Socket(channel: channel, capacity: limits.outgoingQueue)
        let writer = Task {
            do {
                for await text in socket.messages { try await outbound.write(.text(text)) }
                try await outbound.close(.normalClosure, reason: nil)
            } catch {
                socket.drop()
            }
        }
        guard await enter() else {
            socket.send(.refused(.tryLater))
            socket.close()
            await writer.value
            return
        }

        let spoke = Mutex(false)
        let silence = Task {
            try await Task.sleep(for: limits.firstMessageTimeout)
            if !spoke.withLock({ $0 }) { socket.drop() }
        }
        let pings = Task {
            while true {
                try await Task.sleep(for: limits.pingInterval)
                if activity.count >= limits.unansweredPings {
                    socket.drop()
                    return
                }
                activity.pinged()
                // Not awaited: a full send buffer must not stop the check above.
                Task {
                    try? await outbound.write(
                        .custom(.init(fin: true, opcode: .ping, data: ByteBuffer(string: "ping"))))
                }
            }
        }

        var seated: (room: RoomHost, seat: Seat)?
        var rate = RateLimit(perSecond: limits.messagesPerSecond, burst: limits.messageBurst)
        do {
            for try await message in inbound.messages(maxSize: limits.maxMessageBytes) {
                spoke.withLock { $0 = true }
                guard rate.take() else {
                    socket.send(.refused(.tryLater))
                    break
                }
                guard case .text(let text) = message,
                    let decoded = try? JSONDecoder().decode(ClientMessage.self, from: Data(text.utf8))
                else {
                    socket.send(.refused(.badRequest))
                    break
                }
                if let seated {
                    await seated.room.handle(decoded, from: seated.seat, on: socket)
                } else {
                    switch await enterRoom(decoded, on: socket, address: address) {
                    case .success(let place):
                        seated = place
                    case .failure(let reason):
                        socket.send(.refused(reason))
                    }
                    if seated == nil { break }
                }
            }
        } catch {
            // A cut connection or an oversized frame; either way the socket is done.
        }

        silence.cancel()
        pings.cancel()
        socket.close()
        if let seated { await seated.room.gone(socket, seat: seated.seat) }
        await writer.value
        await exit()
    }
}
