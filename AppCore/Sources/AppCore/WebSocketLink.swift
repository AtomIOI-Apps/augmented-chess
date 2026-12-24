// The phone's connection to the referee: one JSON message per text frame. The address, codes and
// tokens pass through here and are never logged.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import MatchLink

@MainActor
public final class WebSocketLink: OnlineLink {
    static let pingSeconds = 10
    static let closeSeconds = 10
    /// A rejoin carries the whole log.
    static let maxMessageBytes = 4 * 1024 * 1024

    private let url: URL
    private let outgoing: AsyncStream<String>
    private let queue: AsyncStream<String>.Continuation
    private var urlSession: URLSession?
    private var task: URLSessionWebSocketTask?
    private var receive: (@MainActor (ServerMessage?) -> Void)?
    private var heartbeat: Task<Void, Never>?
    private var pongDue = false
    private var closed = false

    public init(url: URL) {
        self.url = url
        (outgoing, queue) = AsyncStream.makeStream(of: String.self)
    }

    public func connect(_ receive: @escaping @MainActor (ServerMessage?) -> Void) {
        guard task == nil, !closed else { return }
        self.receive = receive
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        let task = session.webSocketTask(with: url)
        task.maximumMessageSize = Self.maxMessageBytes
        urlSession = session
        self.task = task
        task.resume()
        startSending(task, session)
        startReceiving(task)
        startPinging(task)
    }

    public func send(_ message: ClientMessage) {
        guard !closed else { return }
        guard let data = try? JSONEncoder().encode(message) else { return lose() }
        queue.yield(String(decoding: data, as: UTF8.self))
    }

    public func close() {
        guard !closed else { return }
        closed = true
        receive = nil
        heartbeat?.cancel()
        queue.finish()
        // The sender closes the socket once the queue is empty; this is for one that never opens.
        guard let task, let session = urlSession else { return }
        self.task = nil
        urlSession = nil
        Task {
            try? await Task.sleep(for: .seconds(Self.closeSeconds))
            task.cancel()
            session.invalidateAndCancel()
        }
    }

    /// The connection is gone: tells the session, once.
    func lose() {
        let receive = receive
        self.receive = nil
        closed = true
        heartbeat?.cancel()
        queue.finish()
        task?.cancel()
        task = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        receive?(nil)
    }

    /// One sender, so messages leave in order. It holds the socket, not the link.
    private func startSending(_ task: URLSessionWebSocketTask, _ session: URLSession) {
        let outgoing = outgoing
        Task { [weak self] in
            for await text in outgoing {
                do {
                    try await task.send(.string(text))
                } catch {
                    self?.lose()
                    return
                }
            }
            task.cancel(with: .normalClosure, reason: nil)
            session.finishTasksAndInvalidate()
        }
    }

    private func startReceiving(_ task: URLSessionWebSocketTask) {
        Task { [weak self] in
            while true {
                do {
                    let frame = try await task.receive()
                    guard let self, !self.closed else { return }
                    self.deliver(frame)
                } catch {
                    self?.lose()
                    return
                }
            }
        }
    }

    private func deliver(_ frame: URLSessionWebSocketTask.Message) {
        let data: Data
        switch frame {
        case .string(let text): data = Data(text.utf8)
        case .data(let bytes): data = bytes
        @unknown default: return lose()
        }
        guard let message = try? JSONDecoder().decode(ServerMessage.self, from: data) else { return lose() }
        receive?(message)
    }

    /// A ping every `pingSeconds`; one still unanswered when the next is due means the link is lost.
    private func startPinging(_ task: URLSessionWebSocketTask) {
        heartbeat = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(Self.pingSeconds))
                guard !Task.isCancelled, let self else { return }
                guard !self.pongDue else { return self.lose() }
                self.pongDue = true
                task.sendPing { @Sendable [weak self] error in
                    let failed = error != nil
                    Task { @MainActor [weak self] in
                        if failed { self?.lose() } else { self?.pongDue = false }
                    }
                }
            }
        }
    }
}
