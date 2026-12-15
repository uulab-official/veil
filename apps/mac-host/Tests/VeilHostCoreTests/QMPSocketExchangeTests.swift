import Darwin
import Foundation
import Testing
@testable import VeilHostCore

/// A QMP server on a real unix socket that, like QEMU, greets, answers each command line by its id, and
/// never closes the connection itself.
private final class FakeQMPServer: @unchecked Sendable {
    let path: String
    private let listener: Int32
    private let answers: Bool

    init(answers: Bool = true) throws {
        // sun_path holds 104 bytes, so keep the path short.
        path = "/tmp/veil-qmp-\(UInt32.random(in: 0...UInt32.max)).sock"
        self.answers = answers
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
        write(client, #"{"QMP": {"version": {}, "capabilities": []}}"# + "\r\n")
        var pending = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = recv(client, &buffer, buffer.count, 0)
            guard count > 0 else { break }
            pending.append(contentsOf: buffer[0..<count])
            while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
                let line = pending[pending.startIndex..<newline]
                pending.removeSubrange(pending.startIndex...newline)
                guard answers,
                      let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                      let id = object["id"] as? String else { continue }
                write(client, #"{"return": {}, "id": "\#(id)"}"# + "\r\n")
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
}
