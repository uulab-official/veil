import CoreGraphics
import Darwin
import Foundation
import Testing
@testable import VeilHostCore

/// Stands in for Veil's patched QEMU: a unix socket that announces a surface and sends update lines, and
/// a file the client maps in place of the POSIX shared memory object.
private final class FakeFramebufferServer: @unchecked Sendable {
    let socketPath: String
    let bufferURL: URL
    private let listener: Int32
    private let lock = NSLock()
    private var client: Int32 = -1

    init() throws {
        // sun_path holds 104 bytes, so keep the path short.
        let id = UInt32.random(in: 0...UInt32.max)
        socketPath = "/tmp/veil-shm-\(id).sock"
        bufferURL = URL(fileURLWithPath: "/tmp/veil-shm-\(id).buffer")
        unlink(socketPath)
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketPath.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(listener, 1) == 0 else {
            throw POSIXError(.EADDRINUSE)
        }
        Thread.detachNewThread { [self] in
            let accepted = accept(listener, nil, nil)
            lock.withLock { client = accepted }
        }
    }

    /// Fills the buffer with `width * height` pixels of one BGRX value.
    func fill(width: Int, height: Int, pixel: UInt32) throws {
        var value = pixel.littleEndian
        var data = Data(capacity: width * height * 4)
        for _ in 0..<(width * height) {
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        try data.write(to: bufferURL)
    }

    func send(_ line: String) {
        let fd = waitForClient()
        guard fd >= 0 else { return }
        _ = (line + "\n").withCString { Darwin.send(fd, $0, strlen($0), 0) }
    }

    func announce(width: Int, height: Int, name: String? = nil) {
        let shm = name ?? bufferURL.path
        send(#"{"t":"surface","shm":"\#(shm)","width":\#(width),"height":\#(height),"stride":\#(width * 4),"format":537004168}"#)
    }

    private func waitForClient() -> Int32 {
        for _ in 0..<200 {
            let fd = lock.withLock { client }
            if fd >= 0 { return fd }
            usleep(10_000)
        }
        return -1
    }

    deinit {
        let fd = lock.withLock { client }
        if fd >= 0 { close(fd) }
        close(listener)
        unlink(socketPath)
        try? FileManager.default.removeItem(at: bufferURL)
    }
}

@MainActor
@Suite("Shared framebuffer client")
struct SharedFramebufferClientTests {
    private final class Frames {
        var images: [CGImage] = []
    }

    private func makeClient(_ server: FakeFramebufferServer, frames: Frames) -> SharedFramebufferClient {
        SharedFramebufferClient(
            socketPath: server.socketPath,
            openSharedMemory: { open($0, O_RDONLY) },
            onFrame: { frames.images.append($0) }
        )
    }

    /// The first pixel of the image as 0xRRGGBB.
    private func firstPixel(of image: CGImage) -> UInt32? {
        guard let data = image.dataProvider?.data, CFDataGetLength(data) >= 4 else { return nil }
        let bytes = CFDataGetBytePtr(data)!
        // One typed term per line; a chained expression like this one timed out the CI type checker before.
        let blue: UInt32 = UInt32(bytes[0])
        let green: UInt32 = UInt32(bytes[1])
        let red: UInt32 = UInt32(bytes[2])
        return blue | (green << 8) | (red << 16)
    }

    private func wait(upTo seconds: Double = 5, until done: () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !done(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("a surface arrives on the main thread as an image of the buffer")
    func deliversTheBuffer() async throws {
        let server = try FakeFramebufferServer()
        try server.fill(width: 8, height: 4, pixel: 0x00_11_22_33)
        let frames = Frames()
        let client = makeClient(server, frames: frames)
        client.start()
        defer { client.stop() }

        server.announce(width: 8, height: 4)
        await wait { !frames.images.isEmpty }

        let image = try #require(frames.images.first)
        #expect(image.width == 8 && image.height == 4 && image.bytesPerRow == 32)
        #expect(firstPixel(of: image) == 0x11_22_33)
    }

    @Test("a burst of updates while the main thread is busy becomes the newest frame, not a backlog")
    func burstsDoNotQueueUp() async throws {
        let server = try FakeFramebufferServer()
        try server.fill(width: 8, height: 4, pixel: 0x00_00_00_01)
        let frames = Frames()
        let client = makeClient(server, frames: frames)
        client.start()
        defer { client.stop() }
        server.announce(width: 8, height: 4)
        await wait { !frames.images.isEmpty }
        let before = frames.images.count

        // The main thread does not yield here, so nothing can be delivered while the updates arrive.
        for _ in 0..<300 {
            server.send(#"{"t":"update","x":0,"y":0,"w":8,"h":4}"#)
        }
        try server.fill(width: 8, height: 4, pixel: 0x00_AA_BB_CC)
        server.send(#"{"t":"update","x":0,"y":0,"w":8,"h":4}"#)
        usleep(300_000)

        await wait { self.firstPixel(of: frames.images.last!) == 0xAA_BB_CC }
        try await Task.sleep(for: .milliseconds(200))

        #expect(firstPixel(of: try #require(frames.images.last)) == 0xAA_BB_CC)
        // One snapshot was waiting for the main thread and one more caught up; 301 updates made no queue.
        #expect(frames.images.count - before <= 3)
    }

    @Test("a surface whose buffer is missing or too short shows nothing and keeps reading")
    func refusesABufferThatCannotHoldTheSurface() async throws {
        let server = try FakeFramebufferServer()
        try server.fill(width: 8, height: 4, pixel: 0x00_10_20_30)
        let frames = Frames()
        let client = makeClient(server, frames: frames)
        client.start()
        defer { client.stop() }

        server.announce(width: 8, height: 4)
        await wait { !frames.images.isEmpty }
        let shown = frames.images.count

        // Larger than the buffer: mapping it would let a snapshot read past the end.
        server.announce(width: 2_000, height: 2_000)
        server.announce(width: 8, height: 4, name: "/tmp/veil-shm-does-not-exist")
        server.send(#"{"t":"update","x":0,"y":0,"w":8,"h":4}"#)
        try await Task.sleep(for: .milliseconds(300))
        #expect(frames.images.count == shown)

        // The connection is still good: a valid surface shows again.
        try server.fill(width: 4, height: 4, pixel: 0x00_0A_0B_0C)
        server.announce(width: 4, height: 4)
        await wait { frames.images.count > shown }
        let image = try #require(frames.images.last)
        #expect(image.width == 4)
        #expect(firstPixel(of: image) == 0x0A_0B_0C)
    }

    @Test("an image is refused when the pixels do not cover it")
    func makeImageChecksItsInput() {
        let pixels = Data(count: 8 * 4 * 4)
        #expect(SharedFramebufferClient.makeImage(pixels: pixels, width: 8, height: 4, stride: 32) != nil)
        #expect(SharedFramebufferClient.makeImage(pixels: pixels, width: 8, height: 5, stride: 32) == nil)
        #expect(SharedFramebufferClient.makeImage(pixels: pixels, width: 8, height: 4, stride: 16) == nil)
        #expect(SharedFramebufferClient.makeImage(pixels: pixels, width: 0, height: 4, stride: 32) == nil)
    }
}
