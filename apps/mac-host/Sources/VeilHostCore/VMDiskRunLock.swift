import CryptoKit
import Darwin
import Foundation
import Synchronization

/// One owner at a time for a Windows system disk: a running QEMU, or a Veil disk task (convert, grow,
/// offline snapshot).
///
/// The system disk is opened with `file.locking=off`, and a process listing was all that kept two QEMUs, or
/// a QEMU and `qemu-img`, off one disk. A start from the app and one from `veil-vmctl` a moment apart both
/// passed it; so did a start from the Dock while a conversion was copying the disk, which left a torn
/// qcow2 copy that the profile then switched to.
///
/// QEMU holds the lock itself through `-pidfile`: it takes an exclusive `lockf` lock on that file for as
/// long as it runs and refuses to start when another process holds it. A Veil disk task takes the same lock
/// with `fcntl`, which `lockf` is built on, so neither can begin while the other runs. The lock lives with
/// the QEMU process, so it survives Veil quitting and goes with QEMU's exit or crash.
///
/// `fcntl` locks belong to the process, not the descriptor: a second lock from this process on the same file
/// succeeds, and closing any descriptor of the file drops them all. Tasks inside Veil are kept apart by
/// ``heldPaths`` before the file is touched.
public enum VMDiskRunLock {
    /// The file QEMU's `-pidfile` and Veil's disk tasks lock, one per disk. It lives under Application Support
    /// rather than beside the disk, whose folder the user chose and may not be writable.
    public static func lockFileURL(
        forVirtualDiskPath path: String,
        directory: URL = defaultDirectory
    ) -> URL {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        let digest = SHA256.hash(data: Data(resolved.utf8))
            .prefix(12)
            .map { String(format: "%02x", $0) }
            .joined()
        return directory.appendingPathComponent("disk-\(digest).pid")
    }

    public static var defaultDirectory: URL {
        VeilApplicationSupport.directory.appendingPathComponent("RunLocks", isDirectory: true)
    }

    /// The arguments that make QEMU hold the disk's lock while it runs.
    public static func qemuArguments(forVirtualDiskPath path: String, directory: URL = defaultDirectory) throws -> [String] {
        try ensureDirectory(directory)
        return ["-pidfile", lockFileURL(forVirtualDiskPath: path, directory: directory).path]
    }

    /// Whether nothing owns the disk now: no QEMU, no Veil disk task. A start checks this to say why it cannot
    /// begin; QEMU's own lock still decides if another start wins the moment after.
    public static func isAvailable(forVirtualDiskPath path: String, directory: URL = defaultDirectory) -> Bool {
        let url = lockFileURL(forVirtualDiskPath: path, directory: directory)
        return heldPaths.withLock { held in
            guard !held.contains(url.path) else {
                return false
            }
            guard let descriptor = try? lock(url, directory: directory) else {
                return false
            }
            // Nothing else in this process holds the file (checked above), so closing drops only this lock.
            close(descriptor)
            return true
        }
    }

    /// Runs `body` as the disk's only owner, or throws ``VMDiskError/diskInUse`` when Windows runs from it or
    /// another disk task is working on it.
    public static func withExclusiveAccess<T>(
        toVirtualDiskPath path: String,
        directory: URL = defaultDirectory,
        _ body: () async throws -> T
    ) async throws -> T {
        let url = lockFileURL(forVirtualDiskPath: path, directory: directory)
        let descriptor: Int32 = try heldPaths.withLock { held in
            guard !held.contains(url.path) else {
                throw VMDiskError.diskInUse
            }
            let descriptor = try lock(url, directory: directory)
            held.insert(url.path)
            return descriptor
        }
        defer {
            heldPaths.withLock { held in
                close(descriptor)
                held.remove(url.path)
            }
        }
        return try await body()
    }

    private static let heldPaths = Mutex<Set<String>>([])

    private static func ensureDirectory(_ directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    /// An open descriptor holding an exclusive lock on the file, or ``VMDiskError/diskInUse``.
    private static func lock(_ url: URL, directory: URL) throws -> Int32 {
        try ensureDirectory(directory)
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw VMDiskError.lockUnavailable(String(cString: strerror(errno)))
        }
        var request = flock()
        request.l_type = Int16(F_WRLCK)
        request.l_whence = Int16(SEEK_SET)
        request.l_start = 0
        request.l_len = 0
        guard fcntl(descriptor, F_SETLK, &request) == 0 else {
            let failure = errno
            close(descriptor)
            if failure == EAGAIN || failure == EACCES {
                throw VMDiskError.diskInUse
            }
            throw VMDiskError.lockUnavailable(String(cString: strerror(failure)))
        }
        return descriptor
    }
}
