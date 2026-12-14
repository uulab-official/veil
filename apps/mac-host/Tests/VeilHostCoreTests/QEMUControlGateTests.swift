import Foundation
import Testing
@testable import VeilHostCore

@Suite("QEMU control gate")
struct QEMUControlGateTests {
    private actor Log {
        var entries: [String] = []
        func append(_ entry: String) { entries.append(entry) }
    }

    @Test("a second task waits until the first has made its decision and sent its command")
    func serializesTasksOnOneQEMU() async {
        let gate = QEMUControlGate()
        let log = Log()
        let (firstEntered, firstEnteredContinuation) = AsyncStream<Void>.makeStream()

        async let first: Void = gate.withExclusiveControl(socketPath: "/tmp/a.qmp") {
            await log.append("first read")
            firstEnteredContinuation.yield()
            // Give the second task every chance to run if the gate let it.
            for _ in 0..<50 { await Task.yield() }
            await log.append("first command")
        }
        var iterator = firstEntered.makeAsyncIterator()
        _ = await iterator.next()
        async let second: Void = gate.withExclusiveControl(socketPath: "/tmp/a.qmp") {
            await log.append("second read")
        }
        _ = await (first, second)

        #expect(await log.entries == ["first read", "first command", "second read"])
    }

    @Test("different QEMUs do not wait on each other, and a failure releases the gate")
    func separateSocketsAndFailures() async throws {
        let gate = QEMUControlGate()
        struct Failure: Error {}

        await #expect(throws: Failure.self) {
            try await gate.withExclusiveControl(socketPath: "/tmp/a.qmp") { throw Failure() }
        }
        let value = await gate.withExclusiveControl(socketPath: "/tmp/a.qmp") {
            await gate.withExclusiveControl(socketPath: "/tmp/b.qmp") { 7 }
        }
        #expect(value == 7)
    }
}
