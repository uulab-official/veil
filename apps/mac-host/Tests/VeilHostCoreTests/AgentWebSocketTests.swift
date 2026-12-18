import CryptoKit
import Foundation
import Network
import Testing

@testable import VeilHostCore

/// A loopback WebSocket server standing in for the agent's handshake: one that proves a key, or one from
/// before the challenge that accepts without a word about it. Records each handshake's headers and every
/// message, and answers a request with a response carrying its `requestId`.
final class ChallengeAgentServer: @unchecked Sendable {
    enum Behavior: Sendable {
        case proves(Data)
        case predatesChallenge
    }

    private final class Record: @unchecked Sendable {
        let lock = NSLock()
        var handshakes: [[String: String]] = []
        var agentNonces: [String] = []
        var messages: [String] = []
        var open: [NWConnection] = []
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "ChallengeAgentServer")
    private let record = Record()

    init(_ behavior: Behavior) throws {
        let record = record
        let options = NWProtocolWebSocket.Options()
        options.setClientRequestHandler(queue) { _, headers in
            var received: [String: String] = [:]
            for header in headers {
                received[header.name.lowercased()] = header.value
            }
            var answer: [(name: String, value: String)] = []
            var agentNonce = ""
            if case .proves(let key) = behavior {
                agentNonce = GuestAgentChallenge.newNonce()
                answer = [
                    (GuestAgentChallenge.authHeaderName, GuestAgentChallenge.scheme),
                    (GuestAgentChallenge.agentNonceHeaderName, agentNonce),
                    (
                        GuestAgentChallenge.agentProofHeaderName,
                        GuestAgentChallenge.agentProof(
                            key: key,
                            hostNonce: received["x-veil-host-nonce"] ?? "",
                            agentNonce: agentNonce
                        )
                    ),
                ]
            }
            record.lock.withLock {
                record.handshakes.append(received)
                record.agentNonces.append(agentNonce)
            }
            return NWProtocolWebSocket.Response(status: .accept, subprotocol: nil, additionalHeaders: answer)
        }
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    var handshakes: [[String: String]] { record.lock.withLock { record.handshakes } }
    var agentNonces: [String] { record.lock.withLock { record.agentNonces } }
    var messages: [String] { record.lock.withLock { record.messages } }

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
        record.lock.withLock { record.open }.forEach { $0.cancel() }
    }

    private func accept(_ connection: NWConnection) {
        record.lock.withLock { record.open.append(connection) }
        connection.start(queue: queue)
        receive(on: connection)
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self, error == nil, let data else { return }
            let text = String(decoding: data, as: UTF8.self)
            self.record.lock.withLock { self.record.messages.append(text) }
            if !text.contains(#""auth.proof""#) {
                let id = URLSessionWebSocketTransport.requestId(of: data) ?? ""
                let reply = Data(#"{"type":"agent.health.response","requestId":"\#(id)"}"#.utf8)
                let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
                let context = NWConnection.ContentContext(identifier: "message", metadata: [metadata])
                connection.send(content: reply, contentContext: context, isComplete: true, completion: .idempotent)
            }
            self.receive(on: connection)
        }
    }
}

/// A loopback server that answers handshakes the way an agent that only knows the token does: `401` without
/// the token, the upgrade with it. Records each handshake's headers.
final class TokenOnlyAgentServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "TokenOnlyAgentServer")
    private let lock = NSLock()
    private let token: String
    private var received: [[String: String]] = []
    private var open: [NWConnection] = []

    init(token: String) throws {
        self.token = token
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    var handshakes: [[String: String]] { lock.withLock { received } }

    func start() async throws -> URL {
        let ready = AsyncStream<UInt16>.makeStream()
        listener.stateUpdateHandler = { [listener] state in
            if case .ready = state, let port = listener.port?.rawValue {
                ready.continuation.yield(port)
                ready.continuation.finish()
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.lock.withLock { self.open.append(connection) }
            connection.start(queue: self.queue)
            self.readHandshake(on: connection, collected: Data())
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

    private func readHandshake(on connection: NWConnection, collected: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { [weak self] data, _, _, error in
            guard let self, error == nil, let data else { return }
            let all = collected + data
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else {
                self.readHandshake(on: connection, collected: all)
                return
            }
            var headers: [String: String] = [:]
            for line in String(decoding: all[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n").dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { continue }
                headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            self.lock.withLock { self.received.append(headers) }

            guard headers["x-veil-agent-token"] == self.token, let key = headers["sec-websocket-key"] else {
                let body = "no token"
                let reply = "HTTP/1.1 401 Unauthorized\r\nConnection: close\r\nContent-Length: \(body.count)\r\n\r\n\(body)"
                connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
                return
            }
            let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
            let reply = "HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n"
                + "Sec-WebSocket-Accept: \(Data(digest).base64EncodedString())\r\n\r\n"
            connection.send(content: Data(reply.utf8), completion: .idempotent)
        }
    }
}

@Suite("Agent WebSocket, proved before use")
struct AgentWebSocketTests {
    private let key = Data(0 ..< 32)
    private let token = String(repeating: "ab", count: 32)
    private let request = #"{"type":"agent.health.request","requestId":"a"}"#

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0 ..< 400 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func text(_ message: URLSessionWebSocketTask.Message) -> String {
        switch message {
        case .string(let text): text
        case .data(let data): String(decoding: data, as: UTF8.self)
        @unknown default: ""
        }
    }

    @Test("Both ends prove the key before the first request moves")
    func provesBothEnds() async throws {
        let server = try ChallengeAgentServer(.proves(key))
        let url = try await server.start()
        defer { server.stop() }
        let access = GuestAgentAccessSource.fixed(GuestAgentAccess(token: token, key: key))
        let socket = AgentWebSocket(url: url, session: .shared, access: access)
        defer { socket.cancel() }

        try await socket.send(.string(request))
        let reply = text(try await socket.receive())

        #expect(reply.contains(#""requestId":"a""#))
        let handshake = try #require(server.handshakes.first)
        #expect(server.handshakes.count == 1)
        #expect(handshake["x-veil-agent-auth"] == "challenge-v1")
        let hostNonce = try #require(handshake["x-veil-host-nonce"])
        #expect(GuestAgentChallenge.isNonce(hostNonce))
        // Neither secret crossed the connection.
        #expect(handshake["x-veil-agent-token"] == nil)
        #expect(!handshake.values.contains { $0.contains(token) || $0.contains(GuestAgentChallenge.hex(key)) })

        #expect(server.messages.count == 2)
        let proof = GuestAgentChallenge.proofMessage(key: key, hostNonce: hostNonce, agentNonce: server.agentNonces[0])
        #expect(server.messages.first == proof)
        #expect(server.messages.last == request)
        #expect(access.agentHasProven(key))
    }

    @Test("An answer that cannot prove the key gets nothing")
    func refusesAnUnprovenAgent() async throws {
        let server = try ChallengeAgentServer(.proves(Data(1 ... 32)))
        let url = try await server.start()
        defer { server.stop() }
        let access = GuestAgentAccessSource.fixed(GuestAgentAccess(token: token, key: key))
        let socket = AgentWebSocket(url: url, session: .shared, access: access)
        defer { socket.cancel() }

        await #expect(throws: GuestAgentAccessError.agentProofInvalid) {
            try await socket.send(.string(request))
        }
        await #expect(throws: GuestAgentAccessError.agentProofInvalid) {
            _ = try await socket.receive()
        }

        try? await Task.sleep(for: .milliseconds(200))
        #expect(server.messages.isEmpty)
        #expect(!access.agentHasProven(key))
    }

    @Test("An agent from before the challenge is still reached, until this Windows' agent has proved the key")
    func reachesAnOlderAgentOnce() async throws {
        let server = try ChallengeAgentServer(.predatesChallenge)
        let url = try await server.start()
        defer { server.stop() }
        let access = GuestAgentAccessSource.fixed(GuestAgentAccess(token: token, key: key))

        let socket = AgentWebSocket(url: url, session: .shared, access: access)
        try await socket.send(.string(request))
        #expect(text(try await socket.receive()).contains(#""requestId":"a""#))
        socket.cancel()
        // It was sent no proof and no token: it never asked for either.
        #expect(server.messages == [request])
        #expect(server.handshakes.first?["x-veil-agent-token"] == nil)

        // Once the agent has proved the key, something that no longer does is not that agent.
        access.recordAgentProved(key)
        let later = AgentWebSocket(url: url, session: .shared, access: access)
        defer { later.cancel() }
        await #expect(throws: GuestAgentAccessError.agentStoppedProving) {
            try await later.send(.string(request))
        }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(server.messages == [request])
    }

    @Test("An agent that only checks the token is given this boot's token, after it turned the challenge down")
    func fallsBackToTheToken() async throws {
        let server = try TokenOnlyAgentServer(token: token)
        let url = try await server.start()
        defer { server.stop() }
        let access = GuestAgentAccessSource.fixed(GuestAgentAccess(token: token, key: key))
        let socket = AgentWebSocket(url: url, session: .shared, access: access)
        defer { socket.cancel() }

        try await socket.send(.string(request))

        await waitUntil { server.handshakes.count == 2 }
        let handshakes = server.handshakes
        #expect(handshakes.count == 2)
        #expect(handshakes.first?["x-veil-agent-auth"] == "challenge-v1")
        #expect(handshakes.first?["x-veil-agent-token"] == nil)
        #expect(handshakes.last?["x-veil-agent-token"] == token)
        #expect(handshakes.last?["x-veil-agent-auth"] == nil)
        #expect(!access.agentHasProven(key))
    }

    @Test("The token is never sent once this Windows' agent has proved the key")
    func keepsTheTokenFromWhateverRefusesLater() async throws {
        let server = try TokenOnlyAgentServer(token: token)
        let url = try await server.start()
        defer { server.stop() }
        let access = GuestAgentAccessSource.fixed(GuestAgentAccess(token: token, key: key))
        access.recordAgentProved(key)
        let socket = AgentWebSocket(url: url, session: .shared, access: access)
        defer { socket.cancel() }

        await #expect(throws: GuestAgentAccessError.agentStoppedProving) {
            try await socket.send(.string(request))
        }

        try? await Task.sleep(for: .milliseconds(200))
        #expect(server.handshakes.count == 1)
        #expect(server.handshakes.first?["x-veil-agent-token"] == nil)
    }

    @Test("A Windows started before the challenge is sent its token, as before")
    func sendsOnlyTheTokenWithoutAKey() async throws {
        let server = try ChallengeAgentServer(.predatesChallenge)
        let url = try await server.start()
        defer { server.stop() }
        let socket = AgentWebSocket(
            url: url,
            session: .shared,
            access: .fixed(GuestAgentAccess(token: token, key: nil))
        )
        defer { socket.cancel() }

        try await socket.send(.string(request))
        _ = try await socket.receive()

        #expect(server.handshakes.first?["x-veil-agent-token"] == token)
        #expect(server.handshakes.first?["x-veil-agent-auth"] == nil)
        #expect(server.messages == [request])
    }

    @Test("An agent that proves the key is reached whoever holds the port")
    func provesTheKeyOnAnyPort() async throws {
        let server = try ChallengeAgentServer(.proves(key))
        let url = try await server.start()
        defer { server.stop() }
        let access = GuestAgentAccessSource.fixed(
            GuestAgentAccess(token: token, key: key),
            accountHoldsPort: { _ in false }
        )
        let socket = AgentWebSocket(url: url, session: .shared, access: access)
        defer { socket.cancel() }

        try await socket.send(.string(request))

        #expect(text(try await socket.receive()).contains(#""requestId":"a""#))
        #expect(access.agentHasProven(key))
    }

    @Test("An answer without the challenge is not used on a port this account does not hold")
    func refusesAnOlderAgentOnAnotherAccountsPort() async throws {
        let server = try ChallengeAgentServer(.predatesChallenge)
        let url = try await server.start()
        defer { server.stop() }
        let socket = AgentWebSocket(
            url: url,
            session: .shared,
            access: .fixed(GuestAgentAccess(token: token, key: key), accountHoldsPort: { _ in false })
        )
        defer { socket.cancel() }

        await #expect(throws: GuestAgentAccessError.agentPortNotOwn) {
            try await socket.send(.string(request))
        }

        try? await Task.sleep(for: .milliseconds(200))
        #expect(server.messages.isEmpty)
        #expect(server.handshakes.count == 1)
        #expect(server.handshakes.first?["x-veil-agent-token"] == nil)
    }

    @Test("The token is not sent after a refused challenge on a port this account does not hold")
    func keepsTheTokenFromAnotherAccountsPort() async throws {
        let server = try TokenOnlyAgentServer(token: token)
        let url = try await server.start()
        defer { server.stop() }
        let socket = AgentWebSocket(
            url: url,
            session: .shared,
            access: .fixed(GuestAgentAccess(token: token, key: key), accountHoldsPort: { _ in false })
        )
        defer { socket.cancel() }

        await #expect(throws: GuestAgentAccessError.agentPortNotOwn) {
            try await socket.send(.string(request))
        }

        try? await Task.sleep(for: .milliseconds(200))
        #expect(server.handshakes.count == 1)
        #expect(server.handshakes.first?["x-veil-agent-token"] == nil)
    }

    @Test("A Windows started before the challenge keeps its token from a port this account does not hold")
    func sendsNoTokenToAnotherAccountsPortWithoutAKey() async throws {
        let server = try ChallengeAgentServer(.predatesChallenge)
        let url = try await server.start()
        defer { server.stop() }
        let socket = AgentWebSocket(
            url: url,
            session: .shared,
            access: .fixed(GuestAgentAccess(token: token, key: nil), accountHoldsPort: { _ in false })
        )
        defer { socket.cancel() }

        await #expect(throws: GuestAgentAccessError.agentPortNotOwn) {
            try await socket.send(.string(request))
        }

        try? await Task.sleep(for: .milliseconds(200))
        #expect(server.messages.isEmpty)
        #expect(server.handshakes.count == 1)
        #expect(server.handshakes.first?["x-veil-agent-token"] == nil)
    }

    @Test("Without a key, what refuses a request without the token never sees the token on such a port")
    func asksWithoutTheTokenFirstOnAnotherAccountsPort() async throws {
        let server = try TokenOnlyAgentServer(token: token)
        let url = try await server.start()
        defer { server.stop() }
        let socket = AgentWebSocket(
            url: url,
            session: .shared,
            access: .fixed(GuestAgentAccess(token: token, key: nil), accountHoldsPort: { _ in false })
        )
        defer { socket.cancel() }

        // The refusal is reported as it is: nothing was reached.
        let error = await #expect(throws: (any Error).self) {
            try await socket.send(.string(request))
        }
        #expect(error as? GuestAgentAccessError == nil)

        try? await Task.sleep(for: .milliseconds(200))
        #expect(server.handshakes.count == 1)
        #expect(server.handshakes.first?["x-veil-agent-token"] == nil)
    }

    @Test("A port nothing listens on fails as a connection, not as another account's port")
    func reportsAClosedPortAsBefore() async throws {
        // Bound and closed again, so nothing listens there.
        let server = try ChallengeAgentServer(.predatesChallenge)
        let url = try await server.start()
        server.stop()
        try? await Task.sleep(for: .milliseconds(200))

        for access in [GuestAgentAccess(token: token, key: nil), GuestAgentAccess(token: token, key: key)] {
            let socket = AgentWebSocket(url: url, session: .shared, access: .fixed(access))
            defer { socket.cancel() }
            let error = await #expect(throws: (any Error).self) {
                try await socket.send(.string(request))
            }
            #expect(error as? GuestAgentAccessError == nil)
        }
    }

    @Test("Cancelling ends a connection that is still proving itself")
    func cancelsWhileOpening() async throws {
        // Nothing listens on the discard port, and the socket is cancelled before the refusal comes back.
        let socket = AgentWebSocket(
            url: URL(string: "ws://127.0.0.1:9/")!,
            session: .shared,
            access: .fixed(GuestAgentAccess(token: token, key: key))
        )
        socket.cancel()

        await #expect(throws: (any Error).self) {
            try await socket.send(.string(request))
        }
    }

    @Test("Requests through the transport reuse one proved connection")
    func transportReusesAProvedConnection() async throws {
        let server = try ChallengeAgentServer(.proves(key))
        let url = try await server.start()
        defer { server.stop() }
        let transport = URLSessionWebSocketTransport(
            url: url,
            access: .fixed(GuestAgentAccess(token: token, key: key))
        )

        for id in ["a", "b", "c"] {
            let message = Data(#"{"type":"agent.health.request","requestId":"\#(id)"}"#.utf8)
            let replies = try await transport.send(message, expectedReplies: 1, replyTimeout: 5)
            #expect(URLSessionWebSocketTransport.requestId(of: try #require(replies.first)) == id)
        }

        #expect(server.handshakes.count == 1)
        // One proof, then the three requests.
        #expect(server.messages.count == 4)
        #expect(server.messages.filter { $0.contains(#""auth.proof""#) }.count == 1)
        transport.pool.closeAll()
    }
}
