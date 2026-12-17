import CryptoKit
import Foundation

/// The agent secrets kept with snapshots that hold Windows' memory.
///
/// Windows reads its secrets when it starts and keeps them in memory. A snapshot of a running Windows
/// therefore holds the secrets of the boot it was taken in, and loading it under a later boot brings back
/// an agent that proves the earlier key: with only the later boot's secrets, Veil would refuse it until
/// Windows restarts, which throws away what the snapshot brought back. So a copy of the secrets is kept with
/// each such snapshot in `Agent Access/Snapshots`, as protected as the rest, and becomes what connections
/// use when the snapshot is loaded. The snapshot's own memory image holds the same secrets, so the copy
/// reveals nothing the disk does not.
extension GuestAgentAccessStore {
    public enum SnapshotChange: Equatable, Sendable {
        /// A running Windows was saved, memory included.
        case savedWithMemory
        /// Windows now runs from the snapshot's memory.
        case loadedWithMemory
        case deleted
    }

    static let snapshotsDirectoryName = "Snapshots"
    static let earlierTokenFileName = "agent-token-before-boot-secrets.smbios"

    /// Follows a snapshot of the disk at `diskPath`. Call after the change itself worked.
    ///
    /// A failure is logged and not thrown, because the snapshot is already saved, loaded, or gone. The agent
    /// of a snapshot whose secrets could not be kept or brought back is out of reach until Windows restarts.
    public static func snapshotChanged(
        _ change: SnapshotChange,
        tag: String,
        diskPath: String,
        directory: URL = defaultDirectoryURL
    ) {
        do {
            switch change {
            case .savedWithMemory:
                try keepSecrets(forSnapshot: tag, ofDiskAt: diskPath, directory: directory)
            case .loadedWithMemory:
                try adoptSecrets(ofSnapshot: tag, ofDiskAt: diskPath, directory: directory)
            case .deleted:
                forgetSecrets(ofSnapshot: tag, ofDiskAt: diskPath, directory: directory)
            }
        } catch {
            VeilLog.runtime.error("Could not follow the Windows snapshot with the agent secrets: \(String(describing: error))")
        }
    }

    /// Copies the secrets of the Windows that is running to the snapshot just taken of it.
    static func keepSecrets(forSnapshot tag: String, ofDiskAt diskPath: String, directory: URL) throws {
        let kept = snapshotDirectory(tag: tag, diskPath: diskPath, directory: directory)
        let token = try? Data(contentsOf: directory.appendingPathComponent(tokenFileName))
        let key = try? Data(contentsOf: directory.appendingPathComponent(keyFileName))
        // A snapshot saved again under a name replaces the one that had it.
        try? FileManager.default.removeItem(at: kept)
        guard token != nil || key != nil else {
            // Windows was started without secrets. Loading the snapshot finds none kept, which says the same.
            return
        }
        try createOwnerOnlyDirectory(directory)
        try createOwnerOnlyDirectory(kept.deletingLastPathComponent())
        try createOwnerOnlyDirectory(kept)
        do {
            if let token {
                try writeOwnerOnly(token, to: kept.appendingPathComponent(tokenFileName))
            }
            if let key {
                try writeOwnerOnly(key, to: kept.appendingPathComponent(keyFileName))
            }
        } catch {
            try? FileManager.default.removeItem(at: kept)
            throw error
        }
    }

    /// Makes the secrets kept with a snapshot the ones connections use.
    ///
    /// A snapshot with none kept was taken by a Veil from before each boot had its own: its Windows holds
    /// the one token that Veil had, or none, and no key.
    ///
    /// What the agent proved is forgotten either way. The memory brought back may hold an agent from before
    /// the challenge, which Veil must reach to update it, even when a later agent proved this very key.
    static func adoptSecrets(ofSnapshot tag: String, ofDiskAt diskPath: String, directory: URL) throws {
        let kept = snapshotDirectory(tag: tag, diskPath: diskPath, directory: directory)
        var token = try? Data(contentsOf: kept.appendingPathComponent(tokenFileName))
        let key = try? Data(contentsOf: kept.appendingPathComponent(keyFileName))
        if token == nil, key == nil {
            token = earlierToken(directory: directory)
        }
        try createOwnerOnlyDirectory(directory)
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(provenFileName))
        try replaceSecret(key, at: directory.appendingPathComponent(keyFileName))
        try replaceSecret(token, at: directory.appendingPathComponent(tokenFileName))
        forgetCached()
    }

    static func forgetSecrets(ofSnapshot tag: String, ofDiskAt diskPath: String, directory: URL) {
        try? FileManager.default.removeItem(at: snapshotDirectory(tag: tag, diskPath: diskPath, directory: directory))
    }

    /// Sets the token of a Veil that had one for good aside before the first secrets of a boot replace it.
    /// Windows in a snapshot from that Veil still holds it.
    static func setAsideEarlierToken(directory: URL) {
        let files = FileManager.default
        let earlier = directory.appendingPathComponent(earlierTokenFileName)
        guard !files.fileExists(atPath: earlier.path),
              !files.fileExists(atPath: directory.appendingPathComponent(keyFileName).path),
              let token = try? Data(contentsOf: directory.appendingPathComponent(tokenFileName)) else {
            return
        }
        try? writeOwnerOnly(token, to: earlier)
    }

    private static func earlierToken(directory: URL) -> Data? {
        if let token = try? Data(contentsOf: directory.appendingPathComponent(earlierTokenFileName)) {
            return token
        }
        // No boot has replaced it yet, so it is the one in use, unless the secrets in use belong to a boot.
        guard !FileManager.default.fileExists(atPath: directory.appendingPathComponent(keyFileName).path) else {
            return nil
        }
        return try? Data(contentsOf: directory.appendingPathComponent(tokenFileName))
    }

    private static func replaceSecret(_ data: Data?, at fileURL: URL) throws {
        guard let data else {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            return
        }
        try writeOwnerOnly(data, to: fileURL)
    }

    /// One folder per snapshot of a disk. Its name is a hash because a snapshot may be named `..`, and a
    /// name must not choose where the secrets go.
    static func snapshotDirectory(tag: String, diskPath: String, directory: URL) -> URL {
        let resolved = URL(fileURLWithPath: diskPath).resolvingSymlinksInPath().standardizedFileURL.path
        let digest = SHA256.hash(data: Data("\(resolved)\n\(tag)".utf8))
        return directory
            .appendingPathComponent(snapshotsDirectoryName, isDirectory: true)
            .appendingPathComponent(GuestAgentChallenge.hex(Data(digest)), isDirectory: true)
    }
}
