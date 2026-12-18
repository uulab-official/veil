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
///
/// The copy is kept under two names: where the disk is, and which file it is. The second finds it after the
/// disk file is renamed or moved within its volume; the first after the file is put back at its place from
/// a copy. A disk copied to another volume and opened from there is neither, and its snapshots' agents are
/// out of reach until Windows restarts.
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
        let kept = snapshotDirectories(tag: tag, diskPath: diskPath, directory: directory)
        let token = try? Data(contentsOf: directory.appendingPathComponent(tokenFileName))
        let key = try? Data(contentsOf: directory.appendingPathComponent(keyFileName))
        // A snapshot saved again under a name replaces the one that had it.
        for folder in kept {
            try? FileManager.default.removeItem(at: folder)
        }
        guard token != nil || key != nil else {
            // Windows was started without secrets. Loading the snapshot finds none kept, which says the same.
            return
        }
        try createOwnerOnlyDirectory(directory)
        try createOwnerOnlyDirectory(directory.appendingPathComponent(snapshotsDirectoryName, isDirectory: true))
        do {
            for folder in kept {
                try createOwnerOnlyDirectory(folder)
                if let token {
                    try writeOwnerOnly(token, to: folder.appendingPathComponent(tokenFileName))
                }
                if let key {
                    try writeOwnerOnly(key, to: folder.appendingPathComponent(keyFileName))
                }
            }
        } catch {
            for folder in kept {
                try? FileManager.default.removeItem(at: folder)
            }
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
        var token: Data?
        var key: Data?
        // The file itself says more than its place: another disk may be where this one was.
        for kept in snapshotDirectories(tag: tag, diskPath: diskPath, directory: directory) {
            token = try? Data(contentsOf: kept.appendingPathComponent(tokenFileName))
            key = try? Data(contentsOf: kept.appendingPathComponent(keyFileName))
            if token != nil || key != nil {
                break
            }
        }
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
        for kept in snapshotDirectories(tag: tag, diskPath: diskPath, directory: directory) {
            try? FileManager.default.removeItem(at: kept)
        }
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

    /// The folders a snapshot's secrets are kept in, the one named after the disk file first. Only the one
    /// named after its place when the file cannot be read.
    static func snapshotDirectories(tag: String, diskPath: String, directory: URL) -> [URL] {
        let resolved = URL(fileURLWithPath: diskPath).resolvingSymlinksInPath().standardizedFileURL.path
        var names = ["\(resolved)\n\(tag)"]
        if let file = diskFileIdentity(atPath: resolved) {
            // A resolved path starts with a slash, so this is never one.
            names.insert("veil-disk-file\n\(file)\n\(tag)", at: 0)
        }
        // A name is a hash because a snapshot may be named `..`, and a name must not choose where the
        // secrets go.
        return names.map { name in
            directory
                .appendingPathComponent(snapshotsDirectoryName, isDirectory: true)
                .appendingPathComponent(GuestAgentChallenge.hex(Data(SHA256.hash(data: Data(name.utf8)))), isDirectory: true)
        }
    }

    /// What stays the same about a disk file wherever it is in its volume: the volume, and the file's
    /// number in it. Nil when the file cannot be read.
    static func diskFileIdentity(atPath path: String) -> String? {
        var status = stat()
        guard stat(path, &status) == 0,
              let volume = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        else {
            return nil
        }
        return "\(volume)\n\(status.st_ino)"
    }
}
