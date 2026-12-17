import Darwin
import Foundation

/// Ends a process with SIGTERM and, if it is still there after a grace period, SIGKILL.
///
/// Stopping QEMU sent SIGTERM and then waited for it without a limit. A QEMU stuck in the hypervisor or
/// on a disk write never answered, and the wait held the runtime actor, so Veil could neither stop
/// Windows nor start it again. QEMU normally exits on SIGTERM within a second, after flushing its disks.
public enum ProcessTermination {
    /// How long a process gets to exit after SIGTERM before it is killed.
    public static let defaultGrace: TimeInterval = 15
    /// How long to wait for the kill to take effect.
    static let killWait: TimeInterval = 3
    static let pollInterval: TimeInterval = 0.1

    public enum Outcome: Equatable, Sendable {
        /// It exited after SIGTERM, or was already gone.
        case exited
        /// It ignored SIGTERM and was killed.
        case killed
        /// It was still there after SIGKILL, which happens only to a process stuck in the kernel.
        case stillRunning
    }

    /// Whether a process with this id exists. A process that exists but belongs to another user counts.
    public static func isAlive(pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return Darwin.kill(pid, 0) == 0 || errno == EPERM
    }

    /// The blocking form, for callers that cannot await. Takes up to `grace` plus ``killWait``.
    @discardableResult
    public static func terminateAndWait(
        pid: Int32,
        grace: TimeInterval = defaultGrace,
        isRunning: (Int32) -> Bool = { isAlive(pid: $0) },
        send: (Int32, Int32) -> Void = { _ = Darwin.kill($0, $1) },
        sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    ) -> Outcome {
        guard isRunning(pid) else { return .exited }
        send(pid, SIGTERM)
        if wait(for: grace, until: { !isRunning(pid) }, sleep: sleep) { return .exited }
        send(pid, SIGKILL)
        return wait(for: killWait, until: { !isRunning(pid) }, sleep: sleep) ? .killed : .stillRunning
    }

    /// The awaiting form, which does not hold its caller's thread while it waits.
    @discardableResult
    public static func terminate(
        pid: Int32,
        grace: TimeInterval = defaultGrace,
        isRunning: @Sendable (Int32) -> Bool = { isAlive(pid: $0) },
        send: @Sendable (Int32, Int32) -> Void = { _ = Darwin.kill($0, $1) }
    ) async -> Outcome {
        guard isRunning(pid) else { return .exited }
        send(pid, SIGTERM)
        if await wait(for: grace, until: { !isRunning(pid) }) { return .exited }
        send(pid, SIGKILL)
        return await wait(for: killWait, until: { !isRunning(pid) }) ? .killed : .stillRunning
    }

    private static func wait(for limit: TimeInterval, until done: () -> Bool, sleep: (TimeInterval) -> Void) -> Bool {
        var waited: TimeInterval = 0
        while !done() {
            guard waited < limit else { return false }
            sleep(pollInterval)
            waited += pollInterval
        }
        return true
    }

    private static func wait(for limit: TimeInterval, until done: () -> Bool) async -> Bool {
        var waited: TimeInterval = 0
        while !done() {
            guard waited < limit else { return false }
            try? await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))
            waited += pollInterval
        }
        return true
    }
}
