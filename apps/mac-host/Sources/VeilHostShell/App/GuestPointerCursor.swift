import AppKit
import VeilHostCore

/// The Mac pointer shape over mirrored Windows windows, following the pointer Windows would draw there
/// (`cursor.shape`). Elsewhere the Mac keeps its own pointer.
///
/// The Windows pointer itself stays hidden while Veil is connected (the agent's `GuestCursorVisibility`),
/// so this is the only pointer over a mirrored window. Shapes macOS has no public cursor for, such as
/// the busy pointer and Windows' four-way move arrows, show as the nearest one there is, or an arrow.
@MainActor
enum GuestPointerCursor {
    private(set) static var shape: GuestCursorShape = .arrow
    private static let views = NSHashTable<NSView>.weakObjects()

    static var current: NSCursor { cursor(for: kind(for: shape)) }

    /// The Mac cursor for each Windows shape, as a value so the choice can be checked without a window
    /// server, which creating an `NSCursor` needs.
    enum Kind: Equatable {
        case arrow, iBeam, crosshair, pointingHand, resizeUpDown, resizeLeftRight
        case resizeNWSE, resizeNESW, openHand, notAllowed
    }

    static func kind(for shape: GuestCursorShape) -> Kind {
        switch shape {
        case .ibeam: .iBeam
        case .crosshair: .crosshair
        case .hand: .pointingHand
        case .resizeNS: .resizeUpDown
        case .resizeEW: .resizeLeftRight
        case .resizeNWSE: .resizeNWSE
        case .resizeNESW: .resizeNESW
        case .resizeAll: .openHand
        case .notAllowed: .notAllowed
        case .arrow, .wait, .appStarting, .help, .upArrow, .other: .arrow
        }
    }

    static func cursor(for kind: Kind) -> NSCursor {
        switch kind {
        case .arrow: .arrow
        case .iBeam: .iBeam
        case .crosshair: .crosshair
        case .pointingHand: .pointingHand
        case .resizeUpDown: .resizeUpDown
        case .resizeLeftRight: .resizeLeftRight
        case .resizeNWSE: .frameResize(position: .topLeft, directions: .all)
        case .resizeNESW: .frameResize(position: .topRight, directions: .all)
        case .openHand: .openHand
        case .notAllowed: .operationNotAllowed
        }
    }

    /// Registers a mirrored window's input view, which shows ``current`` while the pointer is over it.
    static func track(_ view: NSView) {
        views.add(view)
    }

    /// Takes a new shape from Windows and shows it at once if the pointer is over a mirrored window.
    static func apply(_ newShape: GuestCursorShape) {
        guard newShape != shape else { return }
        shape = newShape
        for view in views.allObjects {
            guard let window = view.window else { continue }
            window.invalidateCursorRects(for: view)
            if isPointer(over: view, in: window) {
                current.set()
            }
        }
    }

    /// Whether the pointer is over the view and its window is the one on top there.
    static func isPointer(over view: NSView, in window: NSWindow) -> Bool {
        let location = NSEvent.mouseLocation
        guard window.isVisible,
              window.frame.contains(location),
              NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0) == window.windowNumber else {
            return false
        }
        let inWindow = window.convertPoint(fromScreen: location)
        return view.bounds.contains(view.convert(inWindow, from: nil))
    }
}
