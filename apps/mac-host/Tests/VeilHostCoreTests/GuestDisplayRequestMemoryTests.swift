import Testing
@testable import VeilHostCore

@Suite("The apps view asks Windows for the Mac screen's size again when Windows moved off it")
struct GuestDisplayRequestMemoryTests {
    private let mac = GuestDisplaySize(width: 2048, height: 1280)
    private let small = GuestDisplaySize(width: 1024, height: 768)
    private let desktopWindow = GuestDisplaySize(width: 1976, height: 1360)

    @Test("A display that already matches is not asked for")
    func alreadyMatching() {
        var memory = GuestDisplayRequestMemory()
        func ask(_ size: GuestDisplaySize, reported: GuestDisplaySize) -> Bool {
            memory.shouldRequest(size, reported: reported)
        }
        #expect(!ask(mac, reported: mac))
    }

    @Test("A guest that cannot take the size is asked once, not on every layout")
    func refusedOnce() {
        var memory = GuestDisplayRequestMemory()
        func ask(_ size: GuestDisplaySize, reported: GuestDisplaySize) -> Bool {
            memory.shouldRequest(size, reported: reported)
        }
        #expect(ask(mac, reported: small))
        #expect(!ask(mac, reported: small))
        #expect(!ask(mac, reported: small))
    }

    @Test("After the desktop view resized Windows, coming back to the apps view asks again")
    func backFromDesktopView() {
        var memory = GuestDisplayRequestMemory()
        func ask(_ size: GuestDisplaySize, reported: GuestDisplaySize) -> Bool {
            memory.shouldRequest(size, reported: reported)
        }
        #expect(ask(mac, reported: small))
        // Windows took it; the desktop view later sized it to its window.
        #expect(!ask(mac, reported: mac))
        #expect(ask(mac, reported: desktopWindow))
    }

    @Test("A restart that brings Windows back at the size it was asked from asks again")
    func restartAtOldSize() {
        var memory = GuestDisplayRequestMemory()
        func ask(_ size: GuestDisplaySize, reported: GuestDisplaySize) -> Bool {
            memory.shouldRequest(size, reported: reported)
        }
        #expect(ask(mac, reported: small))
        #expect(!ask(mac, reported: mac))
        #expect(ask(mac, reported: small))
    }

    @Test("A new Mac screen size is asked for at once")
    func newMacScreen() {
        var memory = GuestDisplayRequestMemory()
        func ask(_ size: GuestDisplaySize, reported: GuestDisplaySize) -> Bool {
            memory.shouldRequest(size, reported: reported)
        }
        #expect(ask(mac, reported: small))
        #expect(ask(GuestDisplaySize(width: 1512, height: 982), reported: small))
    }
}
