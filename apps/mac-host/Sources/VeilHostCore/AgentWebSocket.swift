import Foundation

/// One WebSocket to the Windows agent.
///
/// Nothing a caller sends leaves, and nothing received reaches a caller, until the connection is open and,
/// for a Windows that carries an agent key, both ends have proved it (`GuestAgentChallenge`). Callers use it
/// like the task underneath; the first `send` or `receive` waits for that.
final class AgentWebSocket: @unchecked Sendable {
    typealias Message = URLSessionWebSocketTask.Message

    private let live: LiveTasks
    private let opening: Task<URLSessionWebSocketTask, any Error>

    init(
        url: URL,
        session: URLSession,
        maximumMessageSize: Int? = nil,
        access: GuestAgentAccessSource
    ) {
        let live = LiveTasks()
        self.live = live
        opening = Task {
            try await Self.open(
                url: url,
                session: session,
                maximumMessageSize: maximumMessageSize,
                access: access,
                live: live
            )
        }
    }

    func send(_ message: Message) async throws {
        try await opening.value.send(message)
    }

    func receive() async throws -> Message {
        try await opening.value.receive()
    }

    func cancel() {
        opening.cancel()
        live.cancelAll()
    }

    private static func open(
        url: URL,
        session: URLSession,
        maximumMessageSize: Int?,
        access: GuestAgentAccessSource,
        live: LiveTasks
    ) async throws -> URLSessionWebSocketTask {
        func start(_ request: URLRequest, observer: AgentHandshakeObserver?) throws -> URLSessionWebSocketTask {
            let task = session.webSocketTask(with: request)
            if let maximumMessageSize {
                task.maximumMessageSize = maximumMessageSize
            }
            task.delegate = observer
            guard live.add(task) else {
                task.cancel(with: .normalClosure, reason: nil)
                throw CancellationError()
            }
            task.resume()
            return task
        }

        let secrets = access.current()
        guard let key = secrets?.key else {
            // A Windows started by a Veil from before the challenge: the token, when it has one, is all its
            // agent checks, and nothing shows that an answer comes from it. So the port must be this
            // account's.
            guard access.accountHoldsPort(url) else {
                // Nothing listens, or another account does. Asked without the token, the first fails as a
                // connection to a Windows that is off always has, and the second learns nothing.
                let observer = AgentHandshakeObserver()
                let probe = try start(GuestAgentAccessToken.request(for: url, token: nil), observer: observer)
                try await observer.opened()
                probe.cancel(with: .policyViolation, reason: nil)
                throw GuestAgentAccessError.agentPortNotOwn
            }
            // The task queues what is sent until the handshake is done.
            return try start(GuestAgentAccessToken.request(for: url, token: secrets?.token), observer: nil)
        }

        // An agent that has proved this key cannot have become one that does not know the challenge. One
        // that has not may be older than the challenge, and Veil must still reach it to update it. Such
        // an agent proves nothing, so it is reached only on a port this account holds: while Windows is
        // off, another account could be the one answering.
        let agentMayPredateChallenge = !access.agentHasProven(key)
        let hostNonce = GuestAgentChallenge.newNonce()
        let observer = AgentHandshakeObserver()
        let task = try start(GuestAgentChallenge.request(for: url, hostNonce: hostNonce), observer: observer)
        do {
            try await observer.opened()
        } catch {
            // 401 is an agent that looks only for the token. The token is this boot's and opens nothing
            // on an agent that knows the challenge.
            guard (task.response as? HTTPURLResponse)?.statusCode == 401 else {
                throw error
            }
            guard agentMayPredateChallenge else {
                throw GuestAgentAccessError.agentStoppedProving
            }
            guard access.accountHoldsPort(url) else {
                throw GuestAgentAccessError.agentPortNotOwn
            }
            return try start(GuestAgentAccessToken.request(for: url, token: secrets?.token), observer: nil)
        }

        guard let response = task.response as? HTTPURLResponse, GuestAgentChallenge.offersChallenge(response) else {
            // Accepted with no word about the challenge: an agent from before the token, which checks
            // nothing.
            guard agentMayPredateChallenge else {
                task.cancel(with: .policyViolation, reason: nil)
                throw GuestAgentAccessError.agentStoppedProving
            }
            guard access.accountHoldsPort(url) else {
                task.cancel(with: .policyViolation, reason: nil)
                throw GuestAgentAccessError.agentPortNotOwn
            }
            return task
        }
        guard let agentNonce = GuestAgentChallenge.provenAgentNonce(
            in: response,
            key: key,
            hostNonce: hostNonce
        ) else {
            task.cancel(with: .policyViolation, reason: nil)
            throw GuestAgentAccessError.agentProofInvalid
        }
        try await task.send(
            .string(GuestAgentChallenge.proofMessage(key: key, hostNonce: hostNonce, agentNonce: agentNonce))
        )
        access.recordAgentProved(key)
        return task
    }
}

/// The tasks one `AgentWebSocket` has started, so cancelling it reaches whichever is in use.
private final class LiveTasks: @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [URLSessionWebSocketTask] = []
    private var isCancelled = false

    /// False when the socket was cancelled first; the task must not be used.
    func add(_ task: URLSessionWebSocketTask) -> Bool {
        lock.withLock {
            guard !isCancelled else {
                return false
            }
            tasks.append(task)
            return true
        }
    }

    func cancelAll() {
        let started = lock.withLock {
            isCancelled = true
            return tasks
        }
        for task in started {
            task.cancel(with: .normalClosure, reason: nil)
        }
    }
}

/// Reports when one task's handshake ends. `URLSessionWebSocketTask` queues sends and receives until then
/// and says nothing by itself, and the answer's headers are needed before the first message goes out.
final class AgentHandshakeObserver: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var outcome: Result<Void, any Error>?
    private var waiter: CheckedContinuation<Void, any Error>?

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        settle(.success(()))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        settle(.failure(error ?? URLError(.networkConnectionLost)))
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        settle(.failure(URLError(.networkConnectionLost)))
    }

    /// Returns once the handshake succeeded; throws what ended the task when it did not.
    func opened() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let known: Result<Void, any Error>? = lock.withLock {
                if let outcome {
                    return outcome
                }
                waiter = continuation
                return nil
            }
            if let known {
                continuation.resume(with: known)
            }
        }
    }

    private func settle(_ result: Result<Void, any Error>) {
        let waiting: CheckedContinuation<Void, any Error>? = lock.withLock {
            guard outcome == nil else {
                return nil
            }
            outcome = result
            let waiting = waiter
            waiter = nil
            return waiting
        }
        waiting?.resume(with: result)
    }
}
