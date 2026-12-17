import CryptoKit
import Foundation

/// What Veil holds to reach the agent of the Windows it started.
public struct GuestAgentAccess: Equatable, Sendable {
    /// Presented in `X-Veil-Agent-Token` to an agent from before the challenge handshake.
    public let token: String?
    /// The key of the challenge handshake (`GuestAgentChallenge`). Never sent.
    public let key: Data?

    public init(token: String?, key: Data?) {
        self.token = token
        self.key = key
    }
}

public enum GuestAgentAccessError: Error, Equatable, LocalizedError, Sendable {
    /// The answer to the challenge did not prove the key Windows was started with.
    case agentProofInvalid
    /// An agent that has proved the key since this Windows started no longer takes up the challenge.
    case agentStoppedProving
    /// What answers on the agent's port could only be reached as an agent from before the challenge, and
    /// this Mac account does not hold that port (`LocalListenerOwner`).
    case agentPortNotOwn

    public var errorDescription: String? {
        switch self {
        case .agentPortNotOwn:
            "What answers on the Windows agent's port was not started by this Mac account, so Veil did not connect to it."
        case .agentProofInvalid:
            "What answered on the Windows agent's port could not prove it is the Windows that Veil started. Restart Windows from Veil."
        case .agentStoppedProving:
            "What answers on the Windows agent's port is no longer the agent Veil was talking to. Restart Windows from Veil."
        }
    }
}

/// The secrets of the Windows that is running, in `Agent Access` (0700, files 0600).
///
/// Every cold boot gets a new token and a new key, so one learned while Windows was off or from an earlier
/// session opens nothing. They are written first to a folder of their own, which QEMU reads through
/// `-smbios type=11,path=`, and become the ones connections use only once that QEMU is running
/// (`PendingGuestAgentBoot.commit`): a start that fails leaves the secrets of a suspended session, or of a
/// Windows that is still running, in place. Windows reads SMBIOS when it starts, so a resumed session keeps
/// the secrets it booted with and none are prepared for it. A snapshot that holds Windows' memory keeps a
/// copy of its own (`snapshotChanged`).
public enum GuestAgentAccessStore {
    static let tokenFileName = "agent-token.smbios"
    static let keyFileName = "agent-key.smbios"
    static let provenFileName = "agent-proven"
    static let pendingBootPrefix = "boot-"
    /// A prepared boot older than this was never committed or discarded: Veil quit in between.
    static let abandonedBootAge: TimeInterval = 60 * 60

    public static var defaultDirectoryURL: URL {
        VeilApplicationSupport.directory.appendingPathComponent("Agent Access", isDirectory: true)
    }

    /// The stored secrets, or nil when there are none. A folder written by a Veil from before the challenge
    /// handshake holds only the token.
    public static func load(directory: URL = defaultDirectoryURL) -> GuestAgentAccess? {
        let token = GuestAgentAccessToken.load(fileURL: directory.appendingPathComponent(tokenFileName))
        let key = GuestAgentChallenge.loadKey(fileURL: directory.appendingPathComponent(keyFileName))
        guard token != nil || key != nil else {
            return nil
        }
        return GuestAgentAccess(token: token, key: key)
    }

    /// The secrets as they are now, read again at most every two seconds. A connection must not use what
    /// was read when Veil started: they change when Windows starts, which can be after that.
    public static func current(directory: URL = defaultDirectoryURL, now: Date = Date()) -> GuestAgentAccess? {
        CurrentAccessCache.shared.value(directory: directory, now: now)
    }

    /// New secrets for a cold boot, not yet the ones connections use.
    public static func prepareBoot(
        directory: URL = defaultDirectoryURL,
        now: Date = Date()
    ) throws -> PendingGuestAgentBoot {
        try createOwnerOnlyDirectory(directory)
        removeAbandonedBoots(in: directory, now: now)
        let pending = directory.appendingPathComponent(pendingBootPrefix + UUID().uuidString, isDirectory: true)
        try createOwnerOnlyDirectory(pending)
        do {
            // Written without a newline: QEMU puts a file's bytes into the OEM string as they are.
            let token = GuestAgentChallenge.hex(GuestAgentChallenge.randomBytes(32))
            let key = GuestAgentChallenge.hex(GuestAgentChallenge.randomBytes(GuestAgentChallenge.keyByteCount))
            try writeOwnerOnly(
                Data((GuestAgentAccessToken.oemStringPrefix + token).utf8),
                to: pending.appendingPathComponent(tokenFileName)
            )
            try writeOwnerOnly(
                Data((GuestAgentChallenge.oemStringPrefix + key).utf8),
                to: pending.appendingPathComponent(keyFileName)
            )
        } catch {
            try? FileManager.default.removeItem(at: pending)
            throw error
        }
        return PendingGuestAgentBoot(storeDirectory: directory, pendingDirectory: pending)
    }

    /// Whether the agent has completed the challenge with `key` since the Windows holding it started.
    ///
    /// From then on a peer that does not take up the challenge is not that agent. Before then it may be an
    /// agent from before the challenge, which Veil must still reach to update it. The record names the key,
    /// so it ends with the boot.
    public static func agentHasProven(_ key: Data, directory: URL = defaultDirectoryURL) -> Bool {
        guard let recorded = try? String(
            contentsOf: directory.appendingPathComponent(provenFileName),
            encoding: .utf8
        ) else {
            return false
        }
        return recorded == fingerprint(of: key)
    }

    public static func recordAgentProved(_ key: Data, directory: URL = defaultDirectoryURL) {
        guard !agentHasProven(key, directory: directory) else {
            return
        }
        try? writeOwnerOnly(Data(fingerprint(of: key).utf8), to: directory.appendingPathComponent(provenFileName))
    }

    static func forgetCached() {
        CurrentAccessCache.shared.forget()
    }

    /// Not the key: a hash that only names it.
    private static func fingerprint(of key: Data) -> String {
        GuestAgentChallenge.hex(Data(SHA256.hash(data: Data("veil-agent-proven\n".utf8) + key)))
    }

    static func createOwnerOnlyDirectory(_ directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    /// Replaces the file in one step, so a reader sees the old contents or the new, and never a part.
    static func writeOwnerOnly(_ data: Data, to fileURL: URL) throws {
        let temporary = fileURL.deletingLastPathComponent()
            .appendingPathComponent(".\(fileURL.lastPathComponent).\(UUID().uuidString)")
        guard FileManager.default.createFile(
            atPath: temporary.path,
            contents: data,
            attributes: [.posixPermissions: 0o600]
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard rename(temporary.path, fileURL.path) == 0 else {
            let code = errno
            try? FileManager.default.removeItem(at: temporary)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    private static func removeAbandonedBoots(in directory: URL, now: Date) {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        for entry in entries where entry.lastPathComponent.hasPrefix(pendingBootPrefix) {
            let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate
            if let modified, now.timeIntervalSince(modified) > abandonedBootAge {
                try? FileManager.default.removeItem(at: entry)
            }
        }
    }
}

/// The secrets of one cold boot, from the moment QEMU is given them until it is known to run.
public struct PendingGuestAgentBoot: Sendable {
    let storeDirectory: URL
    let pendingDirectory: URL

    /// QEMU's arguments: one OEM string per file, by path, so no secret is in the arguments, which other
    /// accounts can list. QEMU reads the files while it starts.
    public var smbiosArguments: [String] {
        GuestAgentAccessToken.smbiosArguments(
            fileURL: pendingDirectory.appendingPathComponent(GuestAgentAccessStore.tokenFileName)
        ) + GuestAgentAccessToken.smbiosArguments(
            fileURL: pendingDirectory.appendingPathComponent(GuestAgentAccessStore.keyFileName)
        )
    }

    /// Makes these the secrets connections use. Call once the QEMU that was given them is running.
    ///
    /// The prepared files stay where they are: a QEMU that is slow to start may not have read them yet.
    /// `prepareBoot` clears them away later.
    public func commit() throws {
        let files = FileManager.default
        GuestAgentAccessStore.setAsideEarlierToken(directory: storeDirectory)
        try? files.removeItem(at: storeDirectory.appendingPathComponent(GuestAgentAccessStore.provenFileName))
        for name in [GuestAgentAccessStore.keyFileName, GuestAgentAccessStore.tokenFileName] {
            let data = try Data(contentsOf: pendingDirectory.appendingPathComponent(name))
            try GuestAgentAccessStore.writeOwnerOnly(data, to: storeDirectory.appendingPathComponent(name))
        }
        GuestAgentAccessStore.forgetCached()
    }

    /// Drops secrets no Windows was started with.
    public func discard() {
        try? FileManager.default.removeItem(at: pendingDirectory)
    }
}

/// Where a connection gets the secrets and what it remembers about the agent. Injected so tests need no
/// files.
public struct GuestAgentAccessSource: Sendable {
    public var current: @Sendable () -> GuestAgentAccess?
    /// See `GuestAgentAccessStore.agentHasProven`.
    public var agentHasProven: @Sendable (Data) -> Bool
    public var recordAgentProved: @Sendable (Data) -> Void
    /// Whether this Mac account holds the port a URL names; see `LocalListenerOwner`. Asked before a peer
    /// that proved nothing is given the token or used.
    public var accountHoldsPort: @Sendable (URL) -> Bool

    public init(
        current: @escaping @Sendable () -> GuestAgentAccess?,
        agentHasProven: @escaping @Sendable (Data) -> Bool,
        recordAgentProved: @escaping @Sendable (Data) -> Void,
        accountHoldsPort: @escaping @Sendable (URL) -> Bool = LocalListenerOwner.thisAccountHolds
    ) {
        self.current = current
        self.agentHasProven = agentHasProven
        self.recordAgentProved = recordAgentProved
        self.accountHoldsPort = accountHoldsPort
    }

    /// The secrets Veil keeps on disk for the Windows it started.
    public static var store: GuestAgentAccessSource {
        store(directory: GuestAgentAccessStore.defaultDirectoryURL)
    }

    public static func store(directory: URL) -> GuestAgentAccessSource {
        GuestAgentAccessSource(
            current: { GuestAgentAccessStore.current(directory: directory) },
            agentHasProven: { GuestAgentAccessStore.agentHasProven($0, directory: directory) },
            recordAgentProved: { GuestAgentAccessStore.recordAgentProved($0, directory: directory) }
        )
    }

    /// Fixed secrets, with what the agent proved kept in memory.
    public static func fixed(
        _ access: GuestAgentAccess?,
        accountHoldsPort: @escaping @Sendable (URL) -> Bool = LocalListenerOwner.thisAccountHolds
    ) -> GuestAgentAccessSource {
        let proven = ProvenKeys()
        return GuestAgentAccessSource(
            current: { access },
            agentHasProven: { proven.contains($0) },
            recordAgentProved: { proven.insert($0) },
            accountHoldsPort: accountHoldsPort
        )
    }
}

private final class ProvenKeys: @unchecked Sendable {
    private let lock = NSLock()
    private var keys: Set<Data> = []

    func contains(_ key: Data) -> Bool {
        lock.withLock { keys.contains(key) }
    }

    func insert(_ key: Data) {
        lock.withLock { _ = keys.insert(key) }
    }
}

private final class CurrentAccessCache: @unchecked Sendable {
    static let shared = CurrentAccessCache()
    private static let lifetime: TimeInterval = 2

    private let lock = NSLock()
    private var directory: URL?
    private var access: GuestAgentAccess?
    private var readAt: Date?

    func value(directory: URL, now: Date) -> GuestAgentAccess? {
        lock.withLock {
            if let readAt, self.directory == directory, now.timeIntervalSince(readAt) >= 0,
               now.timeIntervalSince(readAt) < Self.lifetime {
                return access
            }
            access = GuestAgentAccessStore.load(directory: directory)
            self.directory = directory
            readAt = now
            return access
        }
    }

    func forget() {
        lock.withLock { readAt = nil }
    }
}
