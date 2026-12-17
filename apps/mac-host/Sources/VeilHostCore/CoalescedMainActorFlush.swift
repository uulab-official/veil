/// Runs `flush` once for every key marked since the last run, after the main actor finishes what it is
/// doing.
///
/// A capture of one Windows frame arrives as several tiles back to back. Presenting the window after each
/// one rebuilt its SwiftUI content once per tile; marking it instead presents it once, when the tiles that
/// were already waiting have been composited.
@MainActor
public final class CoalescedMainActorFlush<Key: Hashable> {
    private let flush: @MainActor (Key) -> Void
    private var pending: [Key] = []
    private var pendingSet: Set<Key> = []
    private var isScheduled = false

    public init(flush: @escaping @MainActor (Key) -> Void) {
        self.flush = flush
    }

    public func mark(_ key: Key) {
        if pendingSet.insert(key).inserted {
            pending.append(key)
        }
        guard !isScheduled else {
            return
        }
        isScheduled = true
        Task { @MainActor in
            isScheduled = false
            let keys = pending
            pending.removeAll()
            pendingSet.removeAll()
            for key in keys {
                flush(key)
            }
        }
    }
}
