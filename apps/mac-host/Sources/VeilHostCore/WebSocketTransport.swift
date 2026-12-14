import Foundation

public enum URLSessionWebSocketTransportError: Error, LocalizedError, Equatable, Sendable {
    /// The bounded control-event queue dropped a lifecycle/clipboard/notification message. Reconnect so
    /// the host can resume from a fresh event channel; silently continuing would leave a closed HWND or
    /// a guest notification permanently out of sync.
    case eventBufferOverflow

    public var errorDescription: String? {
        switch self {
        case .eventBufferOverflow:
            "The Windows agent sent control events faster than the host could process them; reconnecting the event channel."
        }
    }
}

public struct URLSessionWebSocketTransport: HostTransport, HostEventSource {
    private let url: URL
    private let session: URLSession
    /// Sent with every connection; see `GuestAgentAccessToken`.
    private let accessToken: @Sendable () -> String?
    /// Request connections kept open between requests; see `PooledAgentSocket`.
    let pool: AgentConnectionPool

    public init(
        url: URL,
        session: URLSession = .shared,
        accessToken: @escaping @Sendable () -> String? = { GuestAgentAccessToken.current() }
    ) {
        self.url = url
        self.session = session
        self.accessToken = accessToken
        self.pool = Self.makePool(url: url, session: session, accessToken: accessToken)
    }

    public init(
        url: URL,
        requestTimeout: TimeInterval,
        accessToken: @escaping @Sendable () -> String? = { GuestAgentAccessToken.current() }
    ) {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = requestTimeout
        let session = URLSession(configuration: configuration)
        self.url = url
        self.session = session
        self.accessToken = accessToken
        self.pool = Self.makePool(url: url, session: session, accessToken: accessToken)
    }

    init(url: URL, pool: AgentConnectionPool) {
        self.url = url
        self.session = .shared
        self.accessToken = { nil }
        self.pool = pool
    }

    private static func makePool(
        url: URL,
        session: URLSession,
        accessToken: @escaping @Sendable () -> String?
    ) -> AgentConnectionPool {
        AgentConnectionPool(isUnsolicited: isUnsolicitedEvent) {
            URLSessionAgentSocket(
                task: session.webSocketTask(with: GuestAgentAccessToken.request(for: url, token: accessToken())),
                maximumMessageSize: maximumMessageByteCount
            )
        }
    }

    private func webSocketTask() -> URLSessionWebSocketTask {
        session.webSocketTask(with: GuestAgentAccessToken.request(for: url, token: accessToken()))
    }

    public func send(_ message: Data, expectedReplies: Int) async throws -> [Data] {
        try await send(message, expectedReplies: expectedReplies, replyTimeout: nil)
    }

    /// Sends one message and reads up to `expectedReplies` frames.
    ///
    /// When `replyTimeout` is set, one deadline bounds the whole reply phase, including
    /// unsolicited events. The caller decides whether incomplete replies prove delivery.
    ///
    /// The message goes out on a pooled connection. The connection goes back to the pool only when exactly
    /// `expectedReplies` replies arrived; after a timeout, an early error, a cancellation, or a request that
    /// expects no reply, a late reply could still come, so the connection is closed instead.
    public func send(
        _ message: Data,
        expectedReplies: Int,
        replyTimeout: TimeInterval?
    ) async throws -> [Data] {
        if let replyTimeout, !replyTimeout.isFinite || replyTimeout < 0 {
            throw VeilHostError.missingReply("reply timeout must be finite and nonnegative")
        }
        try Task.checkCancellation()

        var (socket, reused) = pool.checkOut()
        do {
            try await socket.send(message)
        } catch {
            pool.checkIn(socket, reusable: false)
            // A connection that sat idle can have closed without its reader noticing yet. Nothing was
            // written, so the request goes out once more, on a new connection.
            guard reused, !(error is CancellationError) else {
                throw error
            }
            socket = pool.checkOutNew()
            reused = false
            do {
                try await socket.send(message)
            } catch {
                pool.checkIn(socket, reusable: false)
                throw error
            }
        }

        var reusable = false
        defer { pool.checkIn(socket, reusable: reusable) }

        let requestId = Self.requestId(of: message)
        let deadline = replyTimeout.map { ContinuousClock.now + .seconds($0) }
        var replies: [Data] = []
        var ignoredEventCount = 0
        while replies.count < expectedReplies {
            guard let reply = try await socket.next(until: deadline) else {
                return replies
            }

            if Self.isUnsolicitedEvent(reply) || Self.isStaleReply(reply, requestId: requestId) {
                ignoredEventCount += 1
                if ignoredEventCount > 64 {
                    throw VeilHostError.missingReply("too many unsolicited websocket events while waiting for replies")
                }
                continue
            }

            replies.append(reply)
            if Self.isProtocolError(reply) {
                break
            }
        }

        reusable = expectedReplies > 0 && replies.count == expectedReplies
        return replies
    }

    /// The request's `requestId`, when it has one.
    static func requestId(of message: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: message) as? [String: Any],
              let requestId = object["requestId"] as? String,
              !requestId.isEmpty else {
            return nil
        }
        return requestId
    }

    /// A reply that names another request. The agent echoes each request's `requestId`, so such a reply
    /// was meant for an earlier request on the same connection and must not be taken as this one's.
    static func isStaleReply(_ data: Data, requestId: String?) -> Bool {
        guard let requestId,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let replyId = object["requestId"] as? String,
              !replyId.isEmpty else {
            return false
        }
        return replyId != requestId
    }

    private static func isProtocolError(_ data: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else {
            return false
        }
        return type == MessageType.error.rawValue
    }

    static func isUnsolicitedEvent(_ data: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else {
            return false
        }

        // Every guest-initiated event that can arrive on a request/response connection has to be
        // listed here, otherwise it gets consumed as the reply to the in-flight request and the
        // caller decodes the wrong message. `notification.listener.response` is deliberately absent
        // because it *is* a reply.
        return type == MessageType.windowFrame.rawValue
            || type == MessageType.windowUpdated.rawValue
            || type == MessageType.windowClosed.rawValue
            || type == MessageType.clipboardTextSet.rawValue
            || type == MessageType.clipboardImageSet.rawValue
            || type == MessageType.notificationReceived.rawValue
            || type == MessageType.windowFrameUnchanged.rawValue
            || type == MessageType.windowLayout.rawValue
    }

    /// How many undelivered control messages the event stream will hold.
    ///
    /// The default policy is `.unbounded`. Control messages are low volume in normal use — window lifecycle,
    /// clipboard, notifications — so this bound is never reached by a working guest. It exists so a guest
    /// flooding the connection cannot grow host memory without limit.
    ///
    /// Dropping is genuinely lossy here, unlike frames: a discarded `window.closed` leaves a mirrored window
    /// the guest has already forgotten. There is no policy that avoids that under a flood, so the choice is
    /// which failure to take, and losing events beats exhausting memory.
    public static let eventBufferMessageCount = 1_024

    /// Bytes of events received and not yet taken by the consumer. The count bound alone let 1,024
    /// messages of up to 32 MiB each wait in memory, 32 GiB, while the app was busy; a working guest stays
    /// far below this, since a large clipboard image is one message of about 11 MB.
    public static let eventBufferByteBudget = 96 * 1_024 * 1_024

    /// Largest single message either socket will receive. URLSession's default is 1 MiB, and a guest
    /// clipboard image of up to 8 MiB arrives as about 11.2 MB of base64 JSON; at the default the receive
    /// fails and the event stream would reconnect on every large copy instead of delivering it.
    public static let maximumMessageByteCount = 32 * 1_024 * 1_024

    /// Enqueues one control event and turns a lossy buffer eviction into a reconnectable stream error.
    /// The event stream carries lifecycle messages, so silently dropping one is worse than reconnecting:
    /// a lost `window.closed` would leave a macOS window for an HWND the guest has already forgotten.
    /// Kept separate from the URLSession receive loop so the overflow contract is deterministic to test.
    static func yieldEventMessage(
        _ message: Data,
        to continuation: AsyncThrowingStream<Data, any Error>.Continuation,
        budget: EventByteBudget? = nil
    ) -> Bool {
        if let budget, !budget.reserve(message.count) {
            continuation.finish(throwing: URLSessionWebSocketTransportError.eventBufferOverflow)
            return false
        }
        switch continuation.yield(message) {
        case .enqueued:
            return true
        case .dropped:
            continuation.finish(throwing: URLSessionWebSocketTransportError.eventBufferOverflow)
            return false
        case .terminated:
            return false
        @unknown default:
            continuation.finish(throwing: URLSessionWebSocketTransportError.eventBufferOverflow)
            return false
        }
    }

    static let windowListRequestText = #"{"type":"window.list.request","requestId":"events"}"#

    /// How long the guest has to answer the window list before its connection is given up.
    static let windowListTimeout: Duration = .seconds(15)

    public func eventMessages() -> AsyncThrowingStream<Data, any Error> {
        let budget = EventByteBudget(limit: Self.eventBufferByteBudget)
        return EventByteBudget.releasing(receivedEventMessages(budget: budget), into: budget)
    }

    private func receivedEventMessages(budget: EventByteBudget) -> AsyncThrowingStream<Data, any Error> {
        AsyncThrowingStream(
            Data.self,
            bufferingPolicy: .bufferingNewest(Self.eventBufferMessageCount)
        ) { continuation in
            // This connection only listens. The agent stops sending events to a connection once that
            // connection has sent a request, so nothing may be sent on it.
            let task = webSocketTask()
            task.maximumMessageSize = Self.maximumMessageByteCount
            task.resume()
            // Asks for the windows already open in Windows, on a connection of its own. The answers are
            // passed into this stream as the `window.created` events they are, so they are handled like any
            // window that opens later. When the request went out on the listening connection, every event
            // after the answer was lost: layouts, new and closed windows, the clipboard, notifications.
            let listTask = webSocketTask()
            listTask.maximumMessageSize = Self.maximumMessageByteCount
            listTask.resume()

            continuation.onTermination = { @Sendable _ in
                task.cancel(with: .normalClosure, reason: nil)
                listTask.cancel(with: .normalClosure, reason: nil)
            }

            let listTimeout = Task {
                try? await Task.sleep(for: Self.windowListTimeout)
                listTask.cancel(with: .normalClosure, reason: nil)
            }
            Task {
                defer {
                    listTimeout.cancel()
                    listTask.cancel(with: .normalClosure, reason: nil)
                }
                // Best effort: without the list, windows still arrive as the guest reports them.
                guard (try? await listTask.send(.string(Self.windowListRequestText))) != nil else {
                    return
                }
                var reader = WindowListReplyReader()
                while !Task.isCancelled, let message = try? await listTask.receive() {
                    let data: Data
                    switch message {
                    case .data(let received): data = received
                    case .string(let text): data = Data(text.utf8)
                    @unknown default: return
                    }
                    let step = reader.accept(data)
                    if step.forward, !Self.yieldEventMessage(data, to: continuation, budget: budget) {
                        return
                    }
                    if step.done {
                        return
                    }
                }
            }

            Task {
                do {
                    while !Task.isCancelled {
                        switch try await task.receive() {
                        case .data(let data):
                            guard Self.yieldEventMessage(data, to: continuation, budget: budget) else { return }
                        case .string(let text):
                            guard Self.yieldEventMessage(Data(text.utf8), to: continuation, budget: budget) else { return }
                        @unknown default:
                            continuation.finish(throwing: VeilHostError.missingReply("unsupported websocket message type"))
                            return
                        }
                    }
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
}

/// Counts the bytes of events waiting between the socket and the consumer.
final class EventByteBudget: @unchecked Sendable {
    let limit: Int
    private let lock = NSLock()
    private var buffered = 0

    init(limit: Int) {
        self.limit = limit
    }

    var bufferedBytes: Int {
        lock.withLock { buffered }
    }

    /// False when the message would take the waiting bytes past the limit. A single message larger than the
    /// limit still passes when nothing else waits, so one large clipboard copy is never refused.
    func reserve(_ byteCount: Int) -> Bool {
        lock.withLock {
            guard buffered == 0 || buffered + byteCount <= limit else {
                return false
            }
            buffered += byteCount
            return true
        }
    }

    func release(_ byteCount: Int) {
        lock.withLock {
            buffered = max(0, buffered - byteCount)
        }
    }

    /// The same messages, giving their bytes back to the budget as the consumer takes each one.
    static func releasing(
        _ stream: AsyncThrowingStream<Data, any Error>,
        into budget: EventByteBudget
    ) -> AsyncThrowingStream<Data, any Error> {
        let source = IteratorBox(stream.makeAsyncIterator(), budget: budget)
        return AsyncThrowingStream(unfolding: { try await source.next() })
    }

    private final class IteratorBox: @unchecked Sendable {
        private var iterator: AsyncThrowingStream<Data, any Error>.AsyncIterator
        private let budget: EventByteBudget

        init(_ iterator: AsyncThrowingStream<Data, any Error>.AsyncIterator, budget: EventByteBudget) {
            self.iterator = iterator
            self.budget = budget
        }

        /// Called by one consumer at a time, as an async sequence's iterator is.
        func next() async throws -> Data? {
            let message = try await iterator.next()
            if let message {
                budget.release(message.count)
            }
            return message
        }
    }
}

/// Picks the answer to `window.list.request` out of what arrives on the connection that asked: the
/// `window.list.response` and the one `window.created` per window that follows it. Anything else there is
/// an event the listening connection also receives, and is left to it.
struct WindowListReplyReader {
    /// `window.created` messages still to come, or nil before the response.
    private var remaining: Int?

    /// Whether to pass the message on as an event, and whether the answer is complete.
    mutating func accept(_ message: Data) -> (forward: Bool, done: Bool) {
        guard let object = try? JSONSerialization.jsonObject(with: message) as? [String: Any],
              let type = object["type"] as? String else {
            return (false, false)
        }

        guard let remaining else {
            switch type {
            case MessageType.windowListResponse.rawValue:
                let count = (object["windowIds"] as? [Any])?.count ?? 0
                self.remaining = count
                return (true, count == 0)
            case MessageType.error.rawValue:
                // An agent without `capabilities.desktopWindows` does not know the request.
                return (false, true)
            default:
                return (false, false)
            }
        }

        guard type == MessageType.windowCreated.rawValue else {
            return (false, false)
        }
        self.remaining = remaining - 1
        return (true, remaining <= 1)
    }
}
