import Foundation
import Testing
@testable import VeilHostCore

/// swtpm leaves by itself only after QEMU connected to it. These cover the starts where QEMU never did.
@Suite("TPM emulator cleanup")
struct TPMEmulatorCleanupTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("TPMEmulatorCleanupTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private struct FakeEmulatorDidNotStart: Error {}

    /// A process whose command line looks like Veil's swtpm for `stateDirectory`, running once this returns.
    ///
    /// Like swtpm it writes its own pid file, and this waits for that file. `/bin/sh` on macOS begins by
    /// replacing itself with the selected shell, and while it does the process's arguments cannot be read.
    /// A pid file written here straight after the spawn let the cleanup look in that moment, find no
    /// swtpm command line, and leave the process running.
    private func startFakeEmulator(in directory: URL, stateDirectory: URL) throws -> Process {
        let script = directory.appendingPathComponent("swtpm")
        let pidFile = stateDirectory.appendingPathComponent("swtpm.pid")
        // Waits on a child it takes down with it, so stopping the script leaves nothing behind. The pid
        // file is moved into place whole, after the trap and the child are set.
        let lines = [
            "#!/bin/sh",
            "trap 'kill $child; exit 0' TERM",
            "sleep 30 &",
            "child=$!",
            "pid_file=${6#file=}",
            "echo $$ > \"$pid_file.new\" && mv \"$pid_file.new\" \"$pid_file\"",
            "wait",
            ""
        ]
        try Data(lines.joined(separator: "\n").utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            script.path, "socket", "--tpm2", "--tpmstate", "dir=\(stateDirectory.path)",
            "--pid", "file=\(pidFile.path)"
        ]
        try process.run()
        let deadline = Date().addingTimeInterval(20)
        while !FileManager.default.fileExists(atPath: pidFile.path) {
            guard process.isRunning, Date() < deadline else {
                process.terminate()
                throw FakeEmulatorDidNotStart()
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        FileManager.default.createFile(atPath: stateDirectory.appendingPathComponent("swtpm.sock").path, contents: nil)
        return process
    }

    @Test("an emulator no QEMU connected to is stopped and its files removed")
    func stopsAnUnclaimedEmulator() throws {
        let directory = try temporaryDirectory()
        let state = directory.appendingPathComponent("tpm", isDirectory: true)
        let emulator = try startFakeEmulator(in: directory, stateDirectory: state)
        defer { if emulator.isRunning { emulator.terminate() } }

        let stopped = QEMUVMRuntimeBooter.stopUnclaimedTPMEmulator(
            stateDirectoryPath: state.path,
            runningCommandLines: { "/usr/bin/some-other-process\n" }
        )

        #expect(stopped)
        emulator.waitUntilExit()
        #expect(!emulator.isRunning)
        #expect(!FileManager.default.fileExists(atPath: state.appendingPathComponent("swtpm.pid").path))
        #expect(!FileManager.default.fileExists(atPath: state.appendingPathComponent("swtpm.sock").path))
    }

    @Test("an emulator a running QEMU uses is left alone")
    func leavesAClaimedEmulator() throws {
        let directory = try temporaryDirectory()
        let state = directory.appendingPathComponent("tpm", isDirectory: true)
        let emulator = try startFakeEmulator(in: directory, stateDirectory: state)
        defer { emulator.terminate() }
        final class Calls: @unchecked Sendable { var terminated: [Int32] = [] }
        let calls = Calls()

        let stopped = QEMUVMRuntimeBooter.stopUnclaimedTPMEmulator(
            stateDirectoryPath: state.path,
            runningCommandLines: {
                "/opt/qemu/bin/qemu-system-aarch64 -chardev socket,id=chrtpm,path=\(state.path)/swtpm.sock -tpmdev emulator\n"
            },
            terminate: { calls.terminated.append($0) }
        )

        #expect(!stopped)
        #expect(calls.terminated.isEmpty)
        #expect(emulator.isRunning)
        #expect(FileManager.default.fileExists(atPath: state.appendingPathComponent("swtpm.pid").path))
    }

    @Test("a pid file that now names another process signals nothing")
    func ignoresAReusedProcessID() throws {
        let directory = try temporaryDirectory()
        let state = directory.appendingPathComponent("tpm", isDirectory: true)
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        try Data("4242\n".utf8).write(to: state.appendingPathComponent("swtpm.pid"))
        final class Calls: @unchecked Sendable { var terminated: [Int32] = [] }
        let calls = Calls()

        let otherStateDirectory = QEMUVMRuntimeBooter.stopUnclaimedTPMEmulator(
            stateDirectoryPath: state.path,
            commandLine: { _ in "/opt/bin/swtpm socket --tpm2 --tpmstate dir=/somewhere/else" },
            runningCommandLines: { "" },
            terminate: { calls.terminated.append($0) }
        )
        let notAnEmulator = QEMUVMRuntimeBooter.stopUnclaimedTPMEmulator(
            stateDirectoryPath: state.path,
            commandLine: { _ in "/usr/bin/vim dir=\(state.path)" },
            runningCommandLines: { "" },
            terminate: { calls.terminated.append($0) }
        )
        let noPlan = QEMUVMRuntimeBooter.stopUnclaimedTPMEmulator(stateDirectoryPath: nil)

        #expect(!otherStateDirectory)
        #expect(!notAnEmulator)
        #expect(!noPlan)
        #expect(calls.terminated.isEmpty)
    }

    // MARK: - The booter

    private struct Machine {
        var profile: VMProfile
        var plan: QEMUWindowsBootPlan
        var directory: URL
    }

    private func makeMachine() throws -> Machine {
        let directory = try temporaryDirectory()
        let shared = directory.appendingPathComponent("Veil Shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let tpmState = directory.appendingPathComponent("tpm", isDirectory: true)
        try FileManager.default.createDirectory(at: tpmState, withIntermediateDirectories: true)
        func file(_ name: String) throws -> URL {
            let url = directory.appendingPathComponent(name)
            try Data(name.utf8).write(to: url)
            return url
        }
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = try file("Windows.iso").path
        profile.virtualDiskPath = try file("Windows.img").path
        profile.sharedFolderPath = shared.path
        try Data("auto".utf8).write(to: shared.appendingPathComponent("VeilAutoInstall.iso"))

        let plan = try QEMUWindowsBootPlanner(
            executablePath: try file("qemu-system-aarch64").path,
            isExecutableAvailable: true,
            firmwarePath: try file("edk2-aarch64-code.fd").path,
            isFirmwareAvailable: true,
            firmwareVarsTemplatePath: try file("edk2-arm-vars.fd").path,
            isFirmwareVarsTemplateAvailable: true,
            firmwareVarsPath: try file("uefi-vars.fd").path,
            isSecureBootFirmwareAvailable: false,
            tpmEmulatorPath: try file("swtpm").path,
            isTPMEmulatorAvailable: true,
            tpmStateDirectoryPath: tpmState.path
        ).makePlan(for: profile)
        return Machine(profile: profile, plan: plan, directory: directory)
    }

    private final class Events: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [String] = []
        func add(_ event: String) { lock.withLock { storage.append(event) } }
        var all: [String] { lock.withLock { storage } }
    }

    private func makeBooter(
        _ machine: Machine,
        events: Events,
        processRunner: @escaping @Sendable (Process) throws -> Void
    ) -> QEMUVMRuntimeBooter {
        QEMUVMRuntimeBooter(
            diagnosticsDirectory: machine.directory,
            planBuilder: { _ in machine.plan },
            tpmEmulatorRunner: { _ in events.add("tpm-start") },
            tpmEmulatorStopper: { _ in events.add("tpm-stop") },
            processRunner: processRunner,
            frontmostRunner: {},
            bootKeySender: { _ in true },
            displayMode: .vncLoopback,
            agentAccessDirectory: machine.directory.appendingPathComponent("Agent Access", isDirectory: true),
            runLockDirectory: machine.directory.appendingPathComponent("RunLocks", isDirectory: true),
            // Not asked of this Mac: a Windows running here would hold the port.
            agentHostPortChooser: { QEMUWindowsBootPlanner.guestAgentHostPort(inArguments: $0.arguments) }
        )
    }

    @Test("a start refused because the disk is in use starts no emulator")
    func busyDiskStartsNoEmulator() async throws {
        let machine = try makeMachine()
        let events = Events()
        let booter = makeBooter(machine, events: events) { _ in events.add("qemu-start") }
        let disk = try #require(machine.profile.virtualDiskPath)
        let locks = machine.directory.appendingPathComponent("RunLocks", isDirectory: true)

        try await VMDiskRunLock.withExclusiveAccess(toVirtualDiskPath: disk, directory: locks) {
            await #expect(throws: VMRuntimeError.virtualDiskBusy) {
                _ = try await booter.start(profile: machine.profile)
            }
        }

        #expect(events.all.isEmpty)
    }

    @Test("a QEMU that cannot be launched takes the emulator it was given back down")
    func failedLaunchStopsTheEmulator() async throws {
        let machine = try makeMachine()
        let events = Events()
        struct LaunchFailure: Error {}
        let booter = makeBooter(machine, events: events) { _ in throw LaunchFailure() }

        await #expect(throws: LaunchFailure.self) {
            _ = try await booter.start(profile: machine.profile)
        }

        #expect(events.all == ["tpm-start", "tpm-stop"])
    }

    @Test("a start that fails leaves the agent secrets of the Windows before it")
    func failedLaunchKeepsTheAgentSecrets() async throws {
        let machine = try makeMachine()
        let access = machine.directory.appendingPathComponent("Agent Access", isDirectory: true)
        _ = try await makeBooter(machine, events: Events()) { _ in }.start(profile: machine.profile)
        let running = try #require(GuestAgentAccessStore.load(directory: access))
        #expect(running.key != nil)

        struct LaunchFailure: Error {}
        let failing = makeBooter(machine, events: Events()) { _ in throw LaunchFailure() }
        await #expect(throws: LaunchFailure.self) {
            _ = try await failing.start(profile: machine.profile)
        }

        #expect(GuestAgentAccessStore.load(directory: access) == running)
        // Only the files the first QEMU was given are left; the failed start's are gone.
        let prepared = try FileManager.default.contentsOfDirectory(at: access, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("boot-") }
        #expect(prepared.count == 1)
    }

    @Test("QEMU runs in its launch folder, and a start that works keeps the emulator")
    func launchFolderIsTheWorkingDirectory() async throws {
        let machine = try makeMachine()
        let events = Events()
        final class Capture: @unchecked Sendable { var workingDirectory: URL? }
        let capture = Capture()
        let booter = makeBooter(machine, events: events) { process in
            capture.workingDirectory = process.currentDirectoryURL
        }

        let state = try await booter.start(profile: machine.profile)

        #expect(state == .running)
        #expect(events.all == ["tpm-start"])
        #expect(capture.workingDirectory?.lastPathComponent == "QEMU Launch")
        #expect(capture.workingDirectory?.path.hasPrefix(machine.directory.path) == true)
    }
}
