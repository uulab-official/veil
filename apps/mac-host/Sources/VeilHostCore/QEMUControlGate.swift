import Foundation

/// Lets one Veil task at a time change a QEMU's run state (pause, continue, save) through its QMP socket.
///
/// The disk space guard, the stalled-runtime recovery, and suspend each read QEMU's status and then send
/// `stop` or `cont`. Run side by side they undid each other: recovery read `running`, the guard then paused
/// Windows for a nearly full disk, and recovery's `cont` continued it, so Windows wrote to a full volume. Each
/// now holds the gate from its first status read to its last command, so every decision is made on a state
/// no other Veil task can change underneath it.
///
/// The gate is not reentrant, and `QEMUQMPClient` does not take it: a holder sends its own commands freely.
public actor QEMUControlGate {
    public static let shared = QEMUControlGate()

    private var held: Set<String> = []
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]

    public init() {}

    /// Runs `body` while no other task controls the QEMU behind `socketPath`.
    public nonisolated func withExclusiveControl<T: Sendable>(
        socketPath: String,
        _ body: () async throws -> T
    ) async rethrows -> T {
        let key = Self.key(socketPath)
        await acquire(key)
        do {
            let result = try await body()
            await release(key)
            return result
        } catch {
            await release(key)
            throw error
        }
    }

    private func acquire(_ key: String) async {
        guard held.contains(key) else {
            held.insert(key)
            return
        }
        await withCheckedContinuation { continuation in
            waiting[key, default: []].append(continuation)
        }
    }

    private func release(_ key: String) {
        if var queue = waiting[key], !queue.isEmpty {
            // Ownership passes straight to the next waiter, so no third task can slip in between.
            let next = queue.removeFirst()
            waiting[key] = queue.isEmpty ? nil : queue
            next.resume()
        } else {
            held.remove(key)
        }
    }

    private static func key(_ socketPath: String) -> String {
        socketPath.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
