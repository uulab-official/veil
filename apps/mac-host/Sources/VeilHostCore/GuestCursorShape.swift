import Foundation

/// The standard Windows pointer the agent reports in `cursor.shape`. A name this build does not know, and
/// an app's own cursor, are ``other``, which the Mac shows as an arrow.
public enum GuestCursorShape: String, Sendable, Equatable, CaseIterable {
    case arrow, ibeam, wait, appStarting, crosshair, hand
    case resizeNS, resizeEW, resizeNWSE, resizeNESW, resizeAll
    case notAllowed, help, upArrow, other

    public init(wireName: String) {
        self = GuestCursorShape(rawValue: wireName) ?? .other
    }
}

public struct CursorShapeEvent: Decodable, Equatable, Sendable {
    public var type: String
    public var shape: String

    public var cursorShape: GuestCursorShape { GuestCursorShape(wireName: shape) }
}
