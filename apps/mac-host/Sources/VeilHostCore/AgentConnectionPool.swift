import Foundation

/// One WebSocket to the Windows agent, as the connection pool sees it.
protocol AgentSocketConnection: AnyObject, Sendable {
    func send(_ message: Data) async throws
    func receive() async throws -> Data
    func close()
}

enum AgentSocketError: Error, Equatable, Sendable {
    /// The agent sent a reply while nobody was waiting for one, so the connection's replies can no longer be
    /// matched to requests.
    case unexpectedReply
    /// More frames waited unread than a request can need.
    case inboxOverflow
    case closed
}

/// A request connection that is kept open between requests.
///
/// Opening a WebSocket for every request cost a TCP connection, an HTTP upgrade, and the token check before
/// each key press reached Windows. A pooled connection is reused instead, one request at a time: the agent
/// answers the requests on one connection in order, and stops sending events to a connection once it has
/// sent a request, so everything that arrives while a request waits belongs to that request.
///
/// A reader runs for the whole life of the connection, so a connection the agent closed, or one that
/// receives anything but an event while idle, is noticed and dropped before a request is sent on it.
final class PooledAgentSocket: @unchecked Sendable {
    /// Frames that may wait unread while a request is in flight.
    static let inboxLimit = 256

    private let connection: any AgentSocketConnection
    private let isUnsolicited: @Sendable (Data) -> Bool
    private let lock = NSLock()
    private var inbox: [Data] = []
    private var waiter: (id: UInt64, continuation: CheckedContinuation<Data?, any Error>)?
    private var nextWaiterId: UInt64 = 0
    private var failure: (any Error)?
    private var checkedOut = true
    private var idleSinceInstant = ContinuousClock.now

    init(connection: any AgentSocketConnection, isUnsolicited: @escaping @Sendable (Data) -> Bool) {
        self.connection = connection
        self.isUnsolicited = isUnsolicited
        Task { [self] in
            do {
                while true {
                    deliver(try await connection.receive())
                }
            } catch {
                fail(error)
            }
        }
    }

    var isUsable: Bool {
        lock.withLock { failure == nil }
    }

    var idleSince: ContinuousClock.Instant {
        lock.withLock { idleSinceInstant }
    }

    func send(_ message: Data) async throws {
        if let failure = lock.withLock({ failure }) {
            throw failure
        }
        do {
            try await connection.send(message)
        } catch {
            fail(error)
            throw error
        }
    }

    /// The next frame, or nil once `deadline` passes. Cancelling the calling task throws
    /// `CancellationError`.
    func next(until deadline: ContinuousClock.Instant?) async throws -> Data? {
        let id: UInt64 = lock.withLock {
            nextWaiterId += 1
            return nextWaiterId
        }
        let timer = deadline.map { deadline in
            Task { [self] in
                try? await Task.sleep(until: deadline, clock: .continuous)
                if !Task.isCancelled {
                    resumeWaiter(id: id, with: .success(nil))
                }
            }
        }
        defer { timer?.cancel() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if !inbox.isEmpty {
                    let frame = inbox.removeFirst()
                    lock.unlock()
                    continuation.resume(returning: frame)
                    return
                }
                if let failure {
                    lock.unlock()
                    continuation.resume(throwing: failure)
                    return
                }
                if let deadline, deadline <= .now {
                    lock.unlock()
                    continuation.resume(returning: nil)
                    return
                }
                waiter = (id, continuation)
                lock.unlock()
            }
        } onCancel: {
            resumeWaiter(id: id, with: .failure(CancellationError()))
        }
    }

    /// Takes the connection for one request. False when it failed or is already in use.
    func checkOut() -> Bool {
        lock.withLock {
            guard failure == nil, !checkedOut else {
                return false
            }
            checkedOut = true
            return true
        }
    }

    /// Gives the connection back after a request. False, and the connection is closed, when anything but
    /// events is still unread: those are replies the next request would take for its own.
    func checkIn() -> Bool {
        let usable: Bool = lock.withLock {
            inbox.removeAll(where: isUnsolicited)
            guard failure == nil, waiter == nil, inbox.isEmpty else {
                return false
            }
            checkedOut = false
            idleSinceInstant = .now
            return true
        }
        if !usable {
            fail(AgentSocketError.unexpectedReply)
        }
        return usable
    }

    func close() {
        fail(AgentSocketError.closed)
    }

    private func deliver(_ frame: Data) {
        lock.lock()
        if checkedOut {
            if let waiter {
                self.waiter = nil
                lock.unlock()
                waiter.continuation.resume(returning: frame)
                return
            }
            guard inbox.count < Self.inboxLimit else {
                lock.unlock()
                fail(AgentSocketError.inboxOverflow)
                return
            }
            inbox.append(frame)
            lock.unlock()
            return
        }
        lock.unlock()
        if !isUnsolicited(frame) {
            fail(AgentSocketError.unexpectedReply)
        }
    }

    private func resumeWaiter(id: UInt64, with result: Result<Data?, any Error>) {
        lock.lock()
        guard let waiter, waiter.id == id else {
            lock.unlock()
            return
        }
        self.waiter = nil
        lock.unlock()
        waiter.continuation.resume(with: result)
    }

    private func fail(_ error: any Error) {
        lock.lock()
        let firstFailure = failure == nil
        if firstFailure {
            failure = error
        }
        let pending = waiter
        waiter = nil
        lock.unlock()
        pending?.continuation.resume(throwing: error)
        if firstFailure {
            connection.close()
        }
    }
}

/// Request connections to one agent endpoint that are kept open and reused.
final class AgentConnectionPool: @unchecked Sendable {
    /// Idle connections kept open. More requests at once than this still each get a connection; the extra
    /// ones are closed when their request ends.
    static let idleLimit = 4

    /// An idle connection older than this is closed rather than reused. The agent pings every 30 seconds,
    /// so a closed connection is normally noticed long before; this bounds the case where it is not.
    static let idleLifetime: Duration = .seconds(60)

    private let makeConnection: @Sendable () -> any AgentSocketConnection
    private let isUnsolicited: @Sendable (Data) -> Bool
    private let lock = NSLock()
    private var idle: [PooledAgentSocket] = []

    init(
        isUnsolicited: @escaping @Sendable (Data) -> Bool,
        makeConnection: @escaping @Sendable () -> any AgentSocketConnection
    ) {
        self.isUnsolicited = isUnsolicited
        self.makeConnection = makeConnection
    }

    var idleCount: Int {
        lock.withLock { idle.count }
    }

    /// A connection for one request, and whether it was used before.
    func checkOut() -> (socket: PooledAgentSocket, reused: Bool) {
        var stale: [PooledAgentSocket] = []
        let reused: PooledAgentSocket? = lock.withLock {
            while let candidate = idle.popLast() {
                if candidate.idleSince.duration(to: .now) < Self.idleLifetime, candidate.checkOut() {
                    return candidate
                }
                stale.append(candidate)
            }
            return nil
        }
        stale.forEach { $0.close() }
        if let reused {
            return (reused, true)
        }
        return (checkOutNew(), false)
    }

    /// A new connection for one request.
    func checkOutNew() -> PooledAgentSocket {
        PooledAgentSocket(connection: makeConnection(), isUnsolicited: isUnsolicited)
    }

    /// Ends one request. A connection is kept only when the request read exactly the replies it asked for.
    func checkIn(_ socket: PooledAgentSocket, reusable: Bool) {
        guard reusable, socket.checkIn() else {
            socket.close()
            return
        }
        let overflow: PooledAgentSocket? = lock.withLock {
            idle.removeAll { !$0.isUsable }
            idle.append(socket)
            return idle.count > Self.idleLimit ? idle.removeFirst() : nil
        }
        overflow?.close()
    }

    func closeAll() {
        let sockets = lock.withLock {
            defer { idle.removeAll() }
            return idle
        }
        sockets.forEach { $0.close() }
    }
}

final class URLSessionAgentSocket: AgentSocketConnection, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    init(task: URLSessionWebSocketTask, maximumMessageSize: Int) {
        self.task = task
        task.maximumMessageSize = maximumMessageSize
        task.resume()
    }

    func send(_ message: Data) async throws {
        try await task.send(.data(message))
    }

    func receive() async throws -> Data {
        switch try await task.receive() {
        case .data(let data):
            return data
        case .string(let text):
            return Data(text.utf8)
        @unknown default:
            throw VeilHostError.missingReply("unsupported websocket message type")
        }
    }

    func close() {
        task.cancel(with: .normalClosure, reason: nil)
    }
}
