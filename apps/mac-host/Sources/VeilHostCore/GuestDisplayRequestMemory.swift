/// Decides whether the apps view asks Windows for its display size again.
///
/// A guest that cannot take a size keeps reporting the one it had, so the same request is not repeated on
/// every layout. A guest whose size changed since the request, though, has moved on: the desktop view
/// sized it to its window, Windows restarted at its own size, or the user picked one in Settings. The
/// request is then made again, once per size Windows reports.
public struct GuestDisplayRequestMemory: Equatable, Sendable {
    private var wanted: GuestDisplaySize?
    private var reportedWhenAsked: GuestDisplaySize?

    public init() {}

    /// True when `size` should be asked for while Windows reports `reported`; records the request.
    public mutating func shouldRequest(_ size: GuestDisplaySize, reported: GuestDisplaySize) -> Bool {
        guard size != reported else {
            // Windows has the size: whatever it reports next is a change worth answering.
            wanted = nil
            reportedWhenAsked = nil
            return false
        }
        guard wanted != size || reportedWhenAsked != reported else {
            return false
        }
        wanted = size
        reportedWhenAsked = reported
        return true
    }
}
