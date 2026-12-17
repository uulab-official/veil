import Foundation
import Testing
@testable import VeilHostCore

@Suite("Windows disk run lock")
struct VMDiskRunLockTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("VMDiskRunLockTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("one disk has one lock file, whatever path reaches it")
    func lockFileFollowsTheDisk() throws {
        let directory = try temporaryDirectory()
        let disk = directory.appendingPathComponent("Windows.img")
        FileManager.default.createFile(atPath: disk.path, contents: nil)
        let link = directory.appendingPathComponent("link.img")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: disk)

        let locks = directory.appendingPathComponent("RunLocks")
        let direct = VMDiskRunLock.lockFileURL(forVirtualDiskPath: disk.path, directory: locks)
        #expect(VMDiskRunLock.lockFileURL(forVirtualDiskPath: link.path, directory: locks) == direct)
        #expect(VMDiskRunLock.lockFileURL(forVirtualDiskPath: directory.appendingPathComponent("Other.img").path, directory: locks) != direct)
    }

    @Test("a disk task keeps a start and a second task off the disk until it ends")
    func exclusiveAccessRefusesOthers() async throws {
        let directory = try temporaryDirectory()
        let disk = directory.appendingPathComponent("Windows.img").path
        let locks = directory.appendingPathComponent("RunLocks")

        #expect(VMDiskRunLock.isAvailable(forVirtualDiskPath: disk, directory: locks))
        try await VMDiskRunLock.withExclusiveAccess(toVirtualDiskPath: disk, directory: locks) {
            #expect(!VMDiskRunLock.isAvailable(forVirtualDiskPath: disk, directory: locks))
            await #expect(throws: VMDiskError.diskInUse) {
                try await VMDiskRunLock.withExclusiveAccess(toVirtualDiskPath: disk, directory: locks) {}
            }
            // The refused task must not have dropped the first one's lock.
            #expect(!VMDiskRunLock.isAvailable(forVirtualDiskPath: disk, directory: locks))
        }
        #expect(VMDiskRunLock.isAvailable(forVirtualDiskPath: disk, directory: locks))
    }

    @Test("a failed disk task still lets go of the disk")
    func releasesAfterAFailure() async throws {
        let directory = try temporaryDirectory()
        let disk = directory.appendingPathComponent("Windows.img").path
        let locks = directory.appendingPathComponent("RunLocks")

        await #expect(throws: VMDiskError.noDisk) {
            try await VMDiskRunLock.withExclusiveAccess(toVirtualDiskPath: disk, directory: locks) {
                throw VMDiskError.noDisk
            }
        }
        #expect(VMDiskRunLock.isAvailable(forVirtualDiskPath: disk, directory: locks))
    }

    @Test("QEMU is told to hold the disk's lock file")
    func qemuHoldsTheLock() throws {
        let directory = try temporaryDirectory()
        let disk = directory.appendingPathComponent("Windows.img").path
        let locks = directory.appendingPathComponent("RunLocks")

        let arguments = try VMDiskRunLock.qemuArguments(forVirtualDiskPath: disk, directory: locks)
        #expect(arguments == ["-pidfile", VMDiskRunLock.lockFileURL(forVirtualDiskPath: disk, directory: locks).path])
        #expect(FileManager.default.fileExists(atPath: locks.path))
    }
}
