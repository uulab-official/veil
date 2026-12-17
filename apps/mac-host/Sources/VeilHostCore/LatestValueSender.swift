/// Sends only the newest value per key while an earlier send for that key is still on its way.
///
/// A mouse hover produces a move every few milliseconds, and each move waits for the agent's
/// acknowledgement. Sent one after another they queued up, and the Windows pointer trailed the Mac one by
/// however long the queue had grown. Only the last position matters for a hover, so a move that arrives
/// while another is in flight replaces any move still waiting instead of joining a queue.
@MainActor
public final class LatestValueSender<Key: Hashable, Value> {
    private let send: @MainActor (Key, Value) async -> Void
    private var waiting: [Key: Value] = [:]
    private var sending: Set<Key> = []

    public init(send: @escaping @MainActor (Key, Value) async -> Void) {
        self.send = send
    }

    public func submit(_ value: Value, for key: Key) {
        waiting[key] = value
        guard sending.insert(key).inserted else {
            return
        }
        Task { @MainActor in
            while let next = waiting.removeValue(forKey: key) {
                await send(key, next)
            }
            sending.remove(key)
        }
    }
}
