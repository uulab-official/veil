import Darwin
import Foundation
import Testing
@testable import VeilHostCore

/// A monitor server on a real unix socket that, like QEMU, greets, answers each line, and never closes
/// the connection itself.
private final class FakeQMPServer: @unchecked Sendable {
    let path: String
    private let listener: Int32
    private let greeting: String
    private let respond: @Sendable (Data) -> String?

    /// QMP that answers each command by its id, or never when `answers` is false.
    convenience init(answers: Bool = true) throws {
        try self.init(greeting: #"{"QMP": {"version": {}, "capabilities": []}}"# + "\r\n") { line in
            guard answers,
                  let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let id = object["id"] as? String else { return nil }
            return #"{"return": {}, "id": "\#(id)"}"# + "\r\n"
        }
    }

    init(greeting: String, respond: @escaping @Sendable (Data) -> String?) throws {
        // sun_path holds 104 bytes, so keep the path short.
        path = "/tmp/veil-qmp-\(UInt32.random(in: 0...UInt32.max)).sock"
        self.greeting = greeting
        self.respond = respond
        unlink(path)
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(listener, 1) == 0 else {
            throw POSIXError(.EADDRINUSE)
        }
        Thread.detachNewThread { [self] in serve() }
    }

    private func serve() {
        let client = accept(listener, nil, nil)
        guard client >= 0 else { return }
        write(client, greeting)
        var pending = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = recv(client, &buffer, buffer.count, 0)
            guard count > 0 else { break }
            pending.append(contentsOf: buffer[0..<count])
            while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
                let line = pending[pending.startIndex..<newline]
                pending.removeSubrange(pending.startIndex...newline)
                if let reply = respond(Data(line)) {
                    write(client, reply)
                }
            }
        }
        close(client)
    }

    private func write(_ client: Int32, _ text: String) {
        _ = text.withCString { send(client, $0, strlen($0), 0) }
    }

    deinit {
        close(listener)
        unlink(path)
    }
}

@Suite struct QMPSocketExchangeTests {
    @Test func returnsAsSoonAsEveryReplyArrivesThoughQEMUKeepsTheConnection() throws {
        let server = try FakeQMPServer()
        let started = Date()

        let output = QMPSocketExchange.exchange(
            socketPath: server.path,
            lines: [#"{"execute": "qmp_capabilities", "id": "a"}"#, #"{"execute": "stop", "id": "b"}"#],
            expectedIds: ["a", "b"],
            idleTimeout: 5
        )

        #expect(Date().timeIntervalSince(started) < 1)
        let replies = QEMUQMPClient.parseReplies(from: output ?? "")
        #expect(Set(replies.compactMap(\.id)) == ["a", "b"])
    }

    @Test func stopsAtTheIdleTimeoutWhenAReplyNeverComes() throws {
        let server = try FakeQMPServer(answers: false)
        let started = Date()

        let output = QMPSocketExchange.exchange(
            socketPath: server.path,
            lines: [#"{"execute": "stop", "id": "b"}"#],
            expectedIds: ["b"],
            idleTimeout: 0.3
        )

        let elapsed = Date().timeIntervalSince(started)
        #expect(elapsed >= 0.25 && elapsed < 2)
        #expect(output?.contains("QMP") == true)
    }

    @Test func returnsNilWhenNothingListens() {
        #expect(QMPSocketExchange.exchange(
            socketPath: "/tmp/veil-qmp-nobody-\(UUID().uuidString.prefix(8)).sock",
            lines: ["{}"],
            expectedIds: ["x"],
            idleTimeout: 0.1
        ) == nil)
    }

    @Test func theClientRunsOverTheRealSocket() async throws {
        let server = try FakeQMPServer()
        let reply = try await QEMUQMPClient().run(.stop, socketPath: server.path)
        #expect(reply.isSuccess)
    }

    @Test func sendQMPWaitsForOneReplyPerIdlessLineAndReportsErrors() throws {
        // Veil's input commands carry no ids, so the sender counts replies instead.
        let server = try FakeQMPServer(greeting: #"{"QMP": {}}"# + "\r\n") { line in
            String(decoding: line, as: UTF8.self).contains("bad")
                ? #"{"error": {"class": "GenericError", "desc": "no"}}"# + "\r\n"
                : #"{"return": {}}"# + "\r\n"
        }
        let started = Date()

        #expect(QMPSocketExchange.sendQMP(socketPath: server.path, lines: ["caps", "move", "click"]) == 0)
        #expect(Date().timeIntervalSince(started) < 1)
        #expect(QMPSocketExchange.sendQMP(socketPath: server.path, lines: ["caps", "bad"]) == 1)
        #expect(QMPSocketExchange.sendQMP(socketPath: "/tmp/veil-qmp-nobody.sock", lines: ["caps"]) == nil)
    }

    @Test func sendHMPWaitsForThePromptAfterTheLastCommand() throws {
        let server = try FakeQMPServer(greeting: "QEMU 9.2.0 monitor - type 'help' for more information\r\n(qemu) ") { line in
            // Like HMP: echo the command, then print the prompt once it has finished.
            String(decoding: line, as: UTF8.self) + "\r\n(qemu) "
        }
        let started = Date()

        #expect(QMPSocketExchange.sendHMP(socketPath: server.path, lines: ["sendkey spc", "sendkey ret"]) == 0)
        #expect(Date().timeIntervalSince(started) < 1)
    }

    @Test func sendHMPReportsAMonitorThatNeverFinishes() throws {
        let server = try FakeQMPServer(greeting: "(qemu) ") { _ in nil }

        #expect(QMPSocketExchange.sendHMP(socketPath: server.path, lines: ["quit"], idleTimeout: 0.2) == 1)
    }

    @Test func replyCountIgnoresTheGreetingEventsAndAPartialLine() {
        let lines: [String] = [#"{"QMP": {}}"#, #"{"return": {}}"#, #"{"event": "STOP"}"#, #"{"error": {}}"#]
        let data = Data((lines.joined(separator: "\n") + "\n" + #"{"return": {}"#).utf8)
        let count = QMPSocketExchange.replyCount(in: data)
        #expect(count.returns == 1)
        #expect(count.errors == 1)
        #expect(QMPSocketExchange.promptCount(in: Data("(qemu) x\r\n(qemu) ".utf8)) == 2)
    }
}
