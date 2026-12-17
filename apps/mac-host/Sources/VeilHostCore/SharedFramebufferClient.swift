import CoreGraphics
import Darwin
import Foundation

/// Reads the guest display from Veil's patched QEMU (`QEMUSharedFramebuffer`) and hands the newest frame
/// to the main thread.
///
/// A worker thread reads the socket; each update only marks the frame dirty. At most one delivery is in
/// flight: a background queue snapshots the whole shared buffer at that moment and the main thread only
/// receives the finished image, so a burst of updates becomes one frame and the screen never works through
/// a backlog. The connection retries until `stop()`.
public final class SharedFramebufferClient: @unchecked Sendable {
    public typealias FrameHandler = @MainActor (CGImage) -> Void

    private let socketPath: String
    private let onFrame: FrameHandler
    private let lock = NSLock()
    private var stopped = false
    private var socketFD: Int32 = -1
    private var mapping: (pointer: UnsafeMutableRawPointer, size: Int)?
    private var surface: (width: Int, height: Int, stride: Int, format: UInt32)?
    private var deliveryScheduled = false
    private var dirty = false
    private let snapshotQueue = DispatchQueue(label: "app.veil.shared-framebuffer.snapshot", qos: .userInteractive)

    private let openSharedMemory: @Sendable (String) -> Int32

    public convenience init(socketPath: String, onFrame: @escaping FrameHandler) {
        self.init(
            socketPath: socketPath,
            openSharedMemory: { name in name.withCString { Self.openSharedMemoryReadOnly($0) } },
            onFrame: onFrame
        )
    }

    /// `openSharedMemory` returns a readable descriptor for the buffer QEMU named, or -1. Tests map a file.
    init(
        socketPath: String,
        openSharedMemory: @escaping @Sendable (String) -> Int32,
        onFrame: @escaping FrameHandler
    ) {
        self.socketPath = socketPath
        self.openSharedMemory = openSharedMemory
        self.onFrame = onFrame
    }

    public func start() {
        let thread = Thread { [weak self] in
            self?.run()
        }
        thread.name = "app.veil.shared-framebuffer"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    public func stop() {
        lock.lock()
        stopped = true
        let fd = socketFD
        lock.unlock()
        if fd >= 0 {
            shutdown(fd, SHUT_RDWR)
        }
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func run() {
        while !isStopped {
            if let fd = connectSocket() {
                lock.lock()
                socketFD = fd
                lock.unlock()
                readLines(fd)
                lock.lock()
                socketFD = -1
                lock.unlock()
                close(fd)
            }
            if !isStopped {
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        lock.lock()
        unmapLocked()
        lock.unlock()
    }

    private func connectSocket() -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            return nil
        }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            close(fd)
            return nil
        }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: pathBytes)
            buffer[pathBytes.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            close(fd)
            return nil
        }
        return fd
    }

    private func readLines(_ fd: Int32) {
        var pending = Data()
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while !isStopped {
            let count = read(fd, &chunk, chunk.count)
            guard count > 0 else {
                return
            }
            pending.append(contentsOf: chunk[0..<count])
            while let newline = pending.firstIndex(of: 0x0A) {
                let line = pending[pending.startIndex..<newline]
                pending.removeSubrange(pending.startIndex...newline)
                if let message = QEMUSharedFramebuffer.Message(line: Data(line)) {
                    handle(message)
                }
            }
            if pending.count > 65_536 {
                // Lines are a few dozen bytes; anything this long is not the protocol.
                return
            }
        }
    }

    private func handle(_ message: QEMUSharedFramebuffer.Message) {
        switch message {
        case .surface(let name, let width, let height, let stride, let format):
            guard format == QEMUSharedFramebuffer.Message.pixmanX8R8G8B8
                    || format == QEMUSharedFramebuffer.Message.pixmanA8R8G8B8 else {
                return
            }
            map(name: name, width: width, height: height, stride: stride, format: format)
            markDirty()
        case .update:
            markDirty()
        }
    }

    /// Replaces the mapping and the surface it describes together, or clears both.
    ///
    /// They change under one lock: a snapshot that saw the new size with the old, smaller mapping read past
    /// its end. A buffer shorter than the surface it is said to hold is refused for the same reason, since
    /// touching a mapping beyond its object ends the process.
    private func map(name: String, width: Int, height: Int, stride: Int, format: UInt32) {
        let size = stride * height
        let fd = openSharedMemory(name)
        var pointer: UnsafeMutableRawPointer?
        if fd >= 0 {
            var status = stat()
            if fstat(fd, &status) == 0, status.st_size >= off_t(size) {
                let mapped = mmap(nil, size, PROT_READ, MAP_SHARED, fd, 0)
                pointer = mapped == MAP_FAILED ? nil : mapped
            }
            close(fd)
        }
        lock.lock()
        unmapLocked()
        if let pointer {
            mapping = (pointer, size)
            surface = (width, height, stride, format)
        }
        lock.unlock()
    }

    private func unmapLocked() {
        if let mapping {
            munmap(mapping.pointer, mapping.size)
        }
        mapping = nil
        surface = nil
    }

    /// `shm_open` is variadic, which Swift cannot call. Without `O_CREAT` the mode argument is never
    /// read, so the two-argument form through its address is the same call.
    private static let shmOpen: (@convention(c) (UnsafePointer<CChar>, Int32) -> Int32)? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "shm_open") else {
            return nil
        }
        return unsafeBitCast(symbol, to: (@convention(c) (UnsafePointer<CChar>, Int32) -> Int32).self)
    }()

    private static func openSharedMemoryReadOnly(_ name: UnsafePointer<CChar>) -> Int32 {
        shmOpen?(name, O_RDONLY) ?? -1
    }

    private func markDirty() {
        lock.lock()
        dirty = true
        let schedules = !deliveryScheduled
        deliveryScheduled = true
        lock.unlock()
        guard schedules else {
            return
        }
        snapshotQueue.async { [weak self] in
            self?.snapshotAndDeliver()
        }
    }

    /// Copies the shared buffer into an image here, off the main thread, then hands the image over.
    ///
    /// The copy is the whole screen (16 MB at 2560 by 1600), and it used to run on the main thread for
    /// every frame, between the user's input events. The next snapshot starts only after the main thread
    /// has taken this one, so a main thread that falls behind skips frames instead of collecting images.
    private func snapshotAndDeliver() {
        lock.lock()
        guard dirty, let mapping, let surface else {
            deliveryScheduled = false
            lock.unlock()
            return
        }
        dirty = false
        // A copy, taken now: Core Animation reads image memory later, while QEMU keeps writing the shared
        // buffer. Under the lock, so the mapping cannot be replaced while it is read.
        let pixels = Data(bytes: mapping.pointer, count: surface.stride * surface.height)
        lock.unlock()

        let image = Self.makeImage(pixels: pixels, width: surface.width, height: surface.height, stride: surface.stride)
        Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            if let image {
                self.onFrame(image)
            }
            self.deliveryFinished()
        }
    }

    private func deliveryFinished() {
        lock.lock()
        let again = dirty && !stopped
        deliveryScheduled = again
        lock.unlock()
        if again {
            snapshotQueue.async { [weak self] in
                self?.snapshotAndDeliver()
            }
        }
    }

    static func makeImage(pixels: Data, width: Int, height: Int, stride: Int) -> CGImage? {
        guard width > 0, height > 0, stride >= width * 4, pixels.count >= stride * height,
              let provider = CGDataProvider(data: pixels as CFData) else {
            return nil
        }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: stride,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue
                | CGImageAlphaInfo.noneSkipFirst.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}
