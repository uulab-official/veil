import Testing
import VeilHostCore
@testable import VeilHostShell

@MainActor
@Suite struct GuestPointerCursorTests {
    @Test func mapsWindowsShapesToMacCursors() {
        #expect(GuestPointerCursor.kind(for: .ibeam) == .iBeam)
        #expect(GuestPointerCursor.kind(for: .hand) == .pointingHand)
        #expect(GuestPointerCursor.kind(for: .resizeEW) == .resizeLeftRight)
        #expect(GuestPointerCursor.kind(for: .resizeNS) == .resizeUpDown)
        #expect(GuestPointerCursor.kind(for: .resizeNWSE) == .resizeNWSE)
        #expect(GuestPointerCursor.kind(for: .notAllowed) == .notAllowed)
    }

    @Test func shapesMacOSHasNoCursorForShowAnArrow() {
        for shape in [GuestCursorShape.arrow, .wait, .appStarting, .help, .upArrow, .other] {
            #expect(GuestPointerCursor.kind(for: shape) == .arrow)
        }
    }
}
