// The phone's end of the socket, for the robot and the tests.

import Foundation
import HTTPTypes
import Logging
import MatchLink
import WSClient

/// What arrives on a `ClientLink`.
public enum LinkEvent: Sendable {
    case message(ServerMessage)
    /// The connection is over, or never opened.
    case closed
    case timeout
}

private actor Mailbox {
    private var waiting: [LinkEvent] = []
    private var finished = false
    private var reader: (id: Int, continuation: CheckedContinuation<LinkEvent, Never>)?
    private var reads = 0

    func push(_ event: LinkEvent) {
        if let reader {
            self.reader = nil
            reader.continuation.resume(returning: event)
        } else {
            waiting.append(event)
        }
    }

    func finish() {
        finished = true
        if let reader {
            self.reader = nil
            reader.continuation.resume(returning: .closed)
        }
    }

    /// One reader at a time.
    func next(timeout: Duration) async -> LinkEvent {
        if !waiting.isEmpty { return waiting.removeFirst() }
        if finished { return .closed }
        reads += 1
        let id = reads
        let timer = Task {
            try await Task.sleep(for: timeout)
            self.expire(id)
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { reader = (id, $0) }
    }

    private func expire(_ id: Int) {
        guard let reader, reader.id == id else { return }
        self.reader = nil
        reader.continuation.resume(returning: .timeout)
    }
}

public final class ClientLink: Sendable {
    private let mailbox: Mailbox
    private let outgoing: AsyncStream<String>.Continuation
    private let task: Task<Void, Never>

    /// Starts connecting; what is sent before the socket is open is sent once it is.
    public init(url: String, headers: [String: String] = [:]) {
        let mailbox = Mailbox()
        let (stream, outgoing) = AsyncStream.makeStream(of: String.self)
        self.mailbox = mailbox
        self.outgoing = outgoing
        task = Task {
            var configuration = WebSocketClientConfiguration(maxFrameSize: 1 << 22)
            for (name, value) in headers {
                if let field = HTTPField.Name(name) { configuration.additionalHeaders[field] = value }
            }
            let silent = Logger(label: "link", factory: { _ in SwiftLogNoOpLogHandler() })
            _ = try? await WebSocketClient.connect(url: url, configuration: configuration, logger: silent) {
                inbound, outbound, _ in
                await withTaskGroup(of: Void.self) { group in
                    group.addTask {
                        for await text in stream {
                            guard (try? await outbound.write(.text(text))) != nil else { return }
                        }
                        try? await outbound.close(.normalClosure, reason: nil)
                    }
                    group.addTask {
                        do {
                            for try await message in inbound.messages(maxSize: 1 << 22) {
                                guard case .text(let text) = message,
                                    let decoded = try? JSONDecoder().decode(
                                        ServerMessage.self, from: Data(text.utf8))
                                else { continue }
                                await mailbox.push(.message(decoded))
                            }
                        } catch {}
                    }
                    await group.next()
                    group.cancelAll()
                }
            }
            await mailbox.finish()
        }
    }

    public func send(_ message: ClientMessage) {
        guard let data = try? JSONEncoder().encode(message) else { return }
        send(text: String(decoding: data, as: UTF8.self))
    }

    public func send(text: String) {
        outgoing.yield(text)
    }

    public func next(timeout: Duration) async -> LinkEvent {
        await mailbox.next(timeout: timeout)
    }

    /// Drops the connection without a goodbye, like a phone losing its network.
    public func cut() {
        task.cancel()
        outgoing.finish()
    }
}
