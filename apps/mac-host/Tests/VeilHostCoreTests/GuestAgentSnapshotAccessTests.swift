import Foundation
import Testing

@testable import VeilHostCore

@Suite("Windows agent secrets kept with snapshots")
struct GuestAgentSnapshotAccessTests {
    private let disk = "/vm/Windows 11 Arm.qcow2"

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-snapshots-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Agent Access", isDirectory: true)
    }

    private func mode(_ url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    /// Starts Windows again: new secrets, in use.
    private func boot(_ directory: URL) throws -> GuestAgentAccess {
        try GuestAgentAccessStore.prepareBoot(directory: directory).commit()
        return try #require(GuestAgentAccessStore.load(directory: directory))
    }

    private func keptSnapshots(in directory: URL) -> [URL] {
        let snapshots = directory.appendingPathComponent("Snapshots", isDirectory: true)
        return (try? FileManager.default.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: nil)) ?? []
    }

    @Test("Loading a snapshot brings back the secrets of the boot it was saved in")
    func loadsTheSecretsItWasSavedWith() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let now = Date(timeIntervalSince1970: 1_000)

        let first = try boot(directory)
        GuestAgentAccessStore.snapshotChanged(.savedWithMemory, tag: "first", diskPath: disk, directory: directory)
        let second = try boot(directory)
        GuestAgentAccessStore.snapshotChanged(.savedWithMemory, tag: "second", diskPath: disk, directory: directory)
        #expect(GuestAgentAccessStore.current(directory: directory, now: now) == second)

        GuestAgentAccessStore.snapshotChanged(.loadedWithMemory, tag: "first", diskPath: disk, directory: directory)
        #expect(GuestAgentAccessStore.load(directory: directory) == first)
        // Not held back by the two seconds an answer is otherwise reused for.
        #expect(GuestAgentAccessStore.current(directory: directory, now: now.addingTimeInterval(0.5)) == first)

        GuestAgentAccessStore.snapshotChanged(.loadedWithMemory, tag: "second", diskPath: disk, directory: directory)
        #expect(GuestAgentAccessStore.load(directory: directory) == second)

        let kept = try #require(keptSnapshots(in: directory).first)
        #expect(keptSnapshots(in: directory).count == 2)
        #expect(try mode(kept) == 0o700)
        #expect(try mode(kept.appendingPathComponent("agent-key.smbios")) == 0o600)
        #expect(try mode(kept.appendingPathComponent("agent-token.smbios")) == 0o600)
    }

    @Test("The memory brought back may hold an older agent, so what the agent proved is forgotten")
    func forgetsWhatTheAgentProved() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let access = try boot(directory)
        let key = try #require(access.key)
        // Saved while Windows still ran the agent from before the challenge.
        GuestAgentAccessStore.snapshotChanged(.savedWithMemory, tag: "before-update", diskPath: disk, directory: directory)
        GuestAgentAccessStore.recordAgentProved(key, directory: directory)

        GuestAgentAccessStore.snapshotChanged(.loadedWithMemory, tag: "before-update", diskPath: disk, directory: directory)

        #expect(GuestAgentAccessStore.load(directory: directory) == access)
        #expect(!GuestAgentAccessStore.agentHasProven(key, directory: directory))
    }

    @Test("A snapshot from before each boot had its own secrets brings back the one token Veil had")
    func loadsAnEarlierSnapshot() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let token = String(repeating: "cd", count: 32)
        try Data((GuestAgentAccessToken.oemStringPrefix + token).utf8)
            .write(to: directory.appendingPathComponent("agent-token.smbios"))
        let earlier = GuestAgentAccess(token: token, key: nil)

        // No boot has replaced the token yet.
        GuestAgentAccessStore.snapshotChanged(.loadedWithMemory, tag: "old", diskPath: disk, directory: directory)
        #expect(GuestAgentAccessStore.load(directory: directory) == earlier)

        // The first boot with secrets of its own sets it aside, and later boots leave it there.
        _ = try boot(directory)
        _ = try boot(directory)
        GuestAgentAccessStore.snapshotChanged(.loadedWithMemory, tag: "old", diskPath: disk, directory: directory)
        #expect(GuestAgentAccessStore.load(directory: directory) == earlier)
        #expect(try mode(directory.appendingPathComponent("agent-token-before-boot-secrets.smbios")) == 0o600)

        // And it survives the boot after that load, which again starts from a token alone.
        _ = try boot(directory)
        GuestAgentAccessStore.snapshotChanged(.loadedWithMemory, tag: "old", diskPath: disk, directory: directory)
        #expect(GuestAgentAccessStore.load(directory: directory) == earlier)
    }

    @Test("A snapshot with nothing kept, on a Mac that never had a token, leaves no secrets in use")
    func loadsASnapshotFromBeforeTokens() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        _ = try boot(directory)

        GuestAgentAccessStore.snapshotChanged(.loadedWithMemory, tag: "old", diskPath: disk, directory: directory)

        #expect(GuestAgentAccessStore.load(directory: directory) == nil)
    }

    @Test("Saving under a name again replaces what was kept, and deleting drops it")
    func replacesAndDeletes() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        _ = try boot(directory)
        GuestAgentAccessStore.snapshotChanged(.savedWithMemory, tag: "daily", diskPath: disk, directory: directory)
        let second = try boot(directory)
        GuestAgentAccessStore.snapshotChanged(.savedWithMemory, tag: "daily", diskPath: disk, directory: directory)
        _ = try boot(directory)

        GuestAgentAccessStore.snapshotChanged(.loadedWithMemory, tag: "daily", diskPath: disk, directory: directory)
        #expect(GuestAgentAccessStore.load(directory: directory) == second)
        #expect(keptSnapshots(in: directory).count == 1)

        GuestAgentAccessStore.snapshotChanged(.deleted, tag: "daily", diskPath: disk, directory: directory)
        #expect(keptSnapshots(in: directory).isEmpty)
    }

    @Test("A snapshot's name does not choose where its secrets go, and each disk has its own")
    func namesStayInsideTheFolder() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let first = try boot(directory)
        // Both pass `QEMUSnapshotTagPolicy`.
        GuestAgentAccessStore.snapshotChanged(.savedWithMemory, tag: "..", diskPath: disk, directory: directory)
        GuestAgentAccessStore.snapshotChanged(.savedWithMemory, tag: ".", diskPath: disk, directory: directory)
        let second = try boot(directory)
        GuestAgentAccessStore.snapshotChanged(.savedWithMemory, tag: "..", diskPath: "/vm/Other.qcow2", directory: directory)

        #expect(keptSnapshots(in: directory).count == 3)
        let outside = try FileManager.default.contentsOfDirectory(atPath: directory.deletingLastPathComponent().path)
        #expect(outside == ["Agent Access"])
        // The secrets in use were not written over by a snapshot named after the folder above.
        #expect(GuestAgentAccessStore.load(directory: directory) == second)

        GuestAgentAccessStore.snapshotChanged(.loadedWithMemory, tag: "..", diskPath: disk, directory: directory)
        #expect(GuestAgentAccessStore.load(directory: directory) == first)
        GuestAgentAccessStore.snapshotChanged(.loadedWithMemory, tag: "..", diskPath: "/vm/Other.qcow2", directory: directory)
        #expect(GuestAgentAccessStore.load(directory: directory) == second)
    }

    /// A disk file that exists, in a folder of its own beside `directory`.
    private func diskFile(named name: String, beside directory: URL) throws -> URL {
        let folder = directory.deletingLastPathComponent().appendingPathComponent("vm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        try Data("disk".utf8).write(to: file)
        return file
    }

    @Test("A snapshot's secrets are found again after its disk file is renamed or moved")
    func followsADiskFileThatMoved() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let disk = try diskFile(named: "Windows.qcow2", beside: directory)
        let first = try boot(directory)
        GuestAgentAccessStore.snapshotChanged(.savedWithMemory, tag: "daily", diskPath: disk.path, directory: directory)
        _ = try boot(directory)

        let moved = try diskFile(named: "placeholder", beside: directory)
            .deletingLastPathComponent().appendingPathComponent("Windows 11.qcow2")
        try FileManager.default.moveItem(at: disk, to: moved)
        GuestAgentAccessStore.snapshotChanged(.loadedWithMemory, tag: "daily", diskPath: moved.path, directory: directory)

        #expect(GuestAgentAccessStore.load(directory: directory) == first)

        // Deleting it from where it is now leaves nothing of it behind under the name of its new place or
        // of the file; what is named after the place it left stays until a snapshot there replaces it.
        GuestAgentAccessStore.snapshotChanged(.deleted, tag: "daily", diskPath: moved.path, directory: directory)
        #expect(keptSnapshots(in: directory).count == 1)
        _ = try boot(directory)
        GuestAgentAccessStore.snapshotChanged(.loadedWithMemory, tag: "daily", diskPath: moved.path, directory: directory)
        #expect(GuestAgentAccessStore.load(directory: directory) == nil)
    }

    @Test("A snapshot's secrets are found at the disk's place after the file is put back from a copy")
    func followsADiskPutBackFromACopy() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let disk = try diskFile(named: "Windows.qcow2", beside: directory)
        let first = try boot(directory)
        GuestAgentAccessStore.snapshotChanged(.savedWithMemory, tag: "daily", diskPath: disk.path, directory: directory)
        #expect(keptSnapshots(in: directory).count == 2)
        _ = try boot(directory)

        let copy = disk.deletingLastPathComponent().appendingPathComponent("copy")
        try FileManager.default.copyItem(at: disk, to: copy)
        let before = try #require(GuestAgentAccessStore.diskFileIdentity(atPath: disk.path))
        try FileManager.default.removeItem(at: disk)
        try FileManager.default.moveItem(at: copy, to: disk)
        #expect(GuestAgentAccessStore.diskFileIdentity(atPath: disk.path) != before)

        GuestAgentAccessStore.snapshotChanged(.loadedWithMemory, tag: "daily", diskPath: disk.path, directory: directory)
        #expect(GuestAgentAccessStore.load(directory: directory) == first)
    }

    @Test("The disk file says more than its place: another disk where this one was keeps its own")
    func prefersTheFileOverItsPlace() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let place = try diskFile(named: "Windows.qcow2", beside: directory)
        let first = try boot(directory)
        GuestAgentAccessStore.snapshotChanged(.savedWithMemory, tag: "daily", diskPath: place.path, directory: directory)

        // The first disk moves away, and another takes its place and its snapshot name.
        let away = place.deletingLastPathComponent().appendingPathComponent("First.qcow2")
        try FileManager.default.moveItem(at: place, to: away)
        try Data("another disk".utf8).write(to: place)
        let second = try boot(directory)
        GuestAgentAccessStore.snapshotChanged(.savedWithMemory, tag: "daily", diskPath: place.path, directory: directory)
        _ = try boot(directory)

        GuestAgentAccessStore.snapshotChanged(.loadedWithMemory, tag: "daily", diskPath: away.path, directory: directory)
        #expect(GuestAgentAccessStore.load(directory: directory) == first)
        GuestAgentAccessStore.snapshotChanged(.loadedWithMemory, tag: "daily", diskPath: place.path, directory: directory)
        #expect(GuestAgentAccessStore.load(directory: directory) == second)
    }
}
