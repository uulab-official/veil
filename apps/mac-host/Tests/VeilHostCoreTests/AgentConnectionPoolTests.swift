import Foundation
import Network
import Testing

@testable import VeilHostCore

/// A WebSocket stand-in: what is sent is recorded and answered by `respond`, and `push` delivers a frame
/// as if the agent had sent it on its own.
final class FakeAgentConnection: AgentSocketConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var sentMessages: [Data] = []
    private var isClosed = false
    private var sendFails = false
    private let respond: @Sendable (Data) -> [Data]
    private let continuation: AsyncThrowingStream<Data, any Error>.Continuation
    private var iterator: AsyncThrowingStream<Data, any Error>.AsyncIterator

    init(respond: @escaping @Sendable (Data) -> [Data]) {
        self.respond = respond
        let (stream, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
        self.continuation = continuation
        self.iterator = stream.makeAsyncIterator()
    }

    var sent: [Data] { lock.withLock { sentMessages } }
    var closed: Bool { lock.withLock { isClosed } }

    func failSends() {
        lock.withLock { sendFails = true }
    }

    func push(_ frame: Data) {
        continuation.yield(frame)
    }

    func send(_ message: Data) async throws {
        let fails = lock.withLock { sendFails }
        if fails {
            throw URLError(.networkConnectionLost)
        }
        lock.withLock { sentMessages.append(message) }
        for reply in respond(message) {
            continuation.yield(reply)
        }
    }

    /// Called by the socket's one reader, one call at a time.
    func receive() async throws -> Data {
        guard let frame = try await iterator.next() else {
            throw AgentSocketError.closed
        }
        return frame
    }

    func close() {
        lock.withLock { isClosed = true }
        continuation.finish(throwing: AgentSocketError.closed)
    }
}

final class FakeConnectionFactory: @unchecked Sendable {
    private let lock = NSLock()
    private var made: [FakeAgentConnection] = []
    let respond: @Sendable (Data) -> [Data]

    init(respond: @escaping @Sendable (Data) -> [Data] = FakeConnectionFactory.echo) {
        self.respond = respond
    }

    var connections: [FakeAgentConnection] { lock.withLock { made } }

    func make() -> any AgentSocketConnection {
        let connection = FakeAgentConnection(respond: respond)
        lock.withLock { made.append(connection) }
        return connection
    }

    /// Answers every request with one response carrying its `requestId`.
    static let echo: @Sendable (Data) -> [Data] = { message in
        let id = URLSessionWebSocketTransport.requestId(of: message) ?? ""
        return [Data(#"{"type":"health.response","requestId":"\#(id)"}"#.utf8)]
    }
}

private func request(_ id: String) -> Data {
    Data(#"{"type":"health.request","requestId":"\#(id)"}"#.utf8)
}

private func transport(_ factory: FakeConnectionFactory) -> (URLSessionWebSocketTransport, AgentConnectionPool) {
    let pool = AgentConnectionPool(isUnsolicited: URLSessionWebSocketTransport.isUnsolicitedEvent) {
        factory.make()
    }
    return (URLSessionWebSocketTransport(url: URL(string: "ws://127.0.0.1:1")!, pool: pool), pool)
}

private func waitUntil(isolation: isolated (any Actor)? = #isolation, _ condition: () -> Bool) async {
    for _ in 0..<200 where !condition() {
        try? await Task.sleep(for: .milliseconds(5))
    }
}

@Suite("Agent connection pool")
struct AgentConnectionPoolTests {
    @Test("Requests that get their replies share one connection")
    func reusesConnection() async throws {
        let factory = FakeConnectionFactory()
        let (transport, pool) = transport(factory)

        let first = try await transport.send(request("a"), expectedReplies: 1)
        let second = try await transport.send(request("b"), expectedReplies: 1)

        #expect(URLSessionWebSocketTransport.requestId(of: first[0]) == "a")
        #expect(URLSessionWebSocketTransport.requestId(of: second[0]) == "b")
        #expect(factory.connections.count == 1)
        #expect(pool.idleCount == 1)
    }

    @Test("A request that timed out closes its connection, since its reply may still come")
    func timeoutClosesConnection() async throws {
        let factory = FakeConnectionFactory(respond: { _ in [] })
        let (transport, pool) = transport(factory)

        let replies = try await transport.send(request("a"), expectedReplies: 1, replyTimeout: 0.05)

        #expect(replies.isEmpty)
        #expect(factory.connections.first?.closed == true)
        #expect(pool.idleCount == 0)
    }

    @Test("A request that expects no reply does not leave its connection for the next one")
    func noReplyClosesConnection() async throws {
        let factory = FakeConnectionFactory()
        let (transport, pool) = transport(factory)

        _ = try await transport.send(request("a"), expectedReplies: 0)

        #expect(factory.connections.first?.closed == true)
        #expect(pool.idleCount == 0)
    }

    @Test("A reply naming another request is skipped")
    func skipsStaleReply() async throws {
        let factory = FakeConnectionFactory(respond: { message in
            let id = URLSessionWebSocketTransport.requestId(of: message) ?? ""
            return [
                Data(#"{"type":"health.response","requestId":"earlier"}"#.utf8),
                Data(#"{"type":"window.layout","windows":[]}"#.utf8),
                Data(#"{"type":"health.response","requestId":"\#(id)"}"#.utf8),
            ]
        })
        let (transport, _) = transport(factory)

        let replies = try await transport.send(request("b"), expectedReplies: 1)

        #expect(replies.count == 1)
        #expect(URLSessionWebSocketTransport.requestId(of: replies[0]) == "b")
    }

    @Test("An idle connection that receives a reply is dropped; events while idle are ignored")
    func idleReplyDropsConnection() async throws {
        let factory = FakeConnectionFactory()
        let (transport, pool) = transport(factory)
        _ = try await transport.send(request("a"), expectedReplies: 1)
        let connection = try #require(factory.connections.first)

        connection.push(Data(#"{"type":"window.layout","windows":[]}"#.utf8))
        try await Task.sleep(for: .milliseconds(20))
        #expect(!connection.closed)

        connection.push(Data(#"{"type":"health.response","requestId":"late"}"#.utf8))
        await waitUntil { connection.closed }
        #expect(connection.closed)

        _ = try await transport.send(request("b"), expectedReplies: 1)
        #expect(factory.connections.count == 2)
        #expect(pool.idleCount == 1)
    }

    @Test("A connection the agent closed while idle is replaced")
    func closedIdleConnectionIsReplaced() async throws {
        let factory = FakeConnectionFactory()
        let (transport, _) = transport(factory)
        _ = try await transport.send(request("a"), expectedReplies: 1)
        let connection = try #require(factory.connections.first)

        connection.close()
        try await Task.sleep(for: .milliseconds(20))
        let replies = try await transport.send(request("b"), expectedReplies: 1)

        #expect(replies.count == 1)
        #expect(factory.connections.count == 2)
    }

    @Test("A reused connection that cannot send gets the request again on a new one")
    func retriesFailedSendOnNewConnection() async throws {
        let factory = FakeConnectionFactory()
        let (transport, _) = transport(factory)
        _ = try await transport.send(request("a"), expectedReplies: 1)
        let first = try #require(factory.connections.first)
        first.failSends()

        let replies = try await transport.send(request("b"), expectedReplies: 1)

        #expect(URLSessionWebSocketTransport.requestId(of: replies[0]) == "b")
        #expect(factory.connections.count == 2)
        #expect(factory.connections[1].sent == [request("b")])
    }

    @Test("Requests at the same time each get their own connection")
    func concurrentRequestsUseSeparateConnections() async throws {
        let factory = FakeConnectionFactory(respond: { _ in [] })
        let (transport, _) = transport(factory)

        async let first = transport.send(request("a"), expectedReplies: 1, replyTimeout: 0.1)
        async let second = transport.send(request("b"), expectedReplies: 1, replyTimeout: 0.1)
        _ = try await (first, second)

        #expect(factory.connections.count == 2)
    }

    @Test("Cancelling a waiting request ends it and closes its connection")
    func cancellationClosesConnection() async throws {
        let factory = FakeConnectionFactory(respond: { _ in [] })
        let (transport, pool) = transport(factory)

        let task = Task { try await transport.send(request("a"), expectedReplies: 1) }
        await waitUntil { factory.connections.first?.sent.isEmpty == false }
        task.cancel()

        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(factory.connections.first?.closed == true)
        #expect(pool.idleCount == 0)
    }
}

@Suite("Latest value sender")
@MainActor
struct LatestValueSenderTests {
    @Test("Values that arrive while a send is on its way collapse to the newest")
    func collapsesWaitingValues() async {
        var sent: [Int] = []
        var release: CheckedContinuation<Void, Never>?
        let sender = LatestValueSender<String, Int> { _, value in
            sent.append(value)
            if value == 1 {
                await withCheckedContinuation { release = $0 }
            }
        }

        sender.submit(1, for: "w")
        await waitUntil { release != nil }
        sender.submit(2, for: "w")
        sender.submit(3, for: "w")
        release?.resume()
        await waitUntil { sent.count == 2 }
        try? await Task.sleep(for: .milliseconds(20))

        #expect(sent == [1, 3])
    }

    @Test("Each key keeps its own newest value")
    func keysAreIndependent() async {
        var sent: [String] = []
        let sender = LatestValueSender<String, Int> { key, value in
            sent.append("\(key)\(value)")
        }

        sender.submit(1, for: "a")
        sender.submit(2, for: "b")
        await waitUntil { sent.count == 2 }

        #expect(Set(sent) == ["a1", "b2"])
    }
}

/// A loopback WebSocket server that answers like the agent: the current layout first, then one response per
/// request carrying its `requestId`. Counts the connections it accepted.
final class LoopbackAgentServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "LoopbackAgentServer")
    private let lock = NSLock()
    private var accepted = 0
    private var open: [NWConnection] = []

    init() throws {
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    var connectionCount: Int { lock.withLock { accepted } }

    func start() async throws -> URL {
        let ready = AsyncStream<UInt16>.makeStream()
        listener.stateUpdateHandler = { [listener] state in
            if case .ready = state, let port = listener.port?.rawValue {
                ready.continuation.yield(port)
                ready.continuation.finish()
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.start(queue: queue)
        var iterator = ready.stream.makeAsyncIterator()
        let port = try #require(await iterator.next())
        return URL(string: "ws://127.0.0.1:\(port)")!
    }

    func stop() {
        listener.cancel()
        lock.withLock { open }.forEach { $0.cancel() }
    }

    private func accept(_ connection: NWConnection) {
        lock.withLock {
            accepted += 1
            open.append(connection)
        }
        connection.start(queue: queue)
        send(Data(#"{"type":"window.layout","windows":[]}"#.utf8), on: connection)
        receive(on: connection)
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self, error == nil, let data else { return }
            let id = URLSessionWebSocketTransport.requestId(of: data) ?? ""
            self.send(Data(#"{"type":"health.response","requestId":"\#(id)"}"#.utf8), on: connection)
            self.receive(on: connection)
        }
    }

    private func send(_ data: Data, on connection: NWConnection) {
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "message", metadata: [metadata])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .idempotent)
    }
}

@Suite("Agent connection pool over URLSession")
struct AgentConnectionPoolURLSessionTests {
    @Test("Requests over a real WebSocket reuse one connection")
    func reusesRealWebSocket() async throws {
        let server = try LoopbackAgentServer()
        let url = try await server.start()
        defer { server.stop() }
        let transport = URLSessionWebSocketTransport(url: url, accessToken: { nil })

        for id in ["a", "b", "c"] {
            let replies = try await transport.send(request(id), expectedReplies: 1, replyTimeout: 5)
            #expect(URLSessionWebSocketTransport.requestId(of: try #require(replies.first)) == id)
        }

        #expect(server.connectionCount == 1)
        transport.pool.closeAll()
    }
}
