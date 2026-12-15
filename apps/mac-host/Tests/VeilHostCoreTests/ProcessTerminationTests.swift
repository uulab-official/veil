import Darwin
import Foundation
import Testing
@testable import VeilHostCore

@Suite struct ProcessTerminationTests {
    /// A shell that waits on its standard input, so it uses no CPU and stays until told otherwise.
    private func startWaitingShell(ignoringTerm: Bool) throws -> (Process, Pipe) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", (ignoringTerm ? "trap '' TERM; " : "") + "read line"]
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        return (process, input)
    }

    @Test func aProcessThatExitsOnSigtermIsNotKilled() async throws {
        let (process, input) = try startWaitingShell(ignoringTerm: false)
        defer { try? input.fileHandleForWriting.close() }

        let outcome = await ProcessTermination.terminate(pid: process.processIdentifier, grace: 5, isRunning: { _ in process.isRunning })

        #expect(outcome == .exited)
        #expect(process.terminationReason == .uncaughtSignal)
        #expect(process.terminationStatus == SIGTERM)
    }

    @Test func aProcessThatIgnoresSigtermIsKilledAfterTheGrace() async throws {
        let (process, input) = try startWaitingShell(ignoringTerm: true)
        defer { try? input.fileHandleForWriting.close() }
        // Let the shell install its trap before the signal arrives.
        try await Task.sleep(nanoseconds: 300_000_000)

        let outcome = await ProcessTermination.terminate(pid: process.processIdentifier, grace: 0.5, isRunning: { _ in process.isRunning })

        #expect(outcome == .killed)
        #expect(process.terminationStatus == SIGKILL)
    }

    @Test func theBlockingFormSendsTermThenKillAndStopsWaitingAtTheLimits() {
        final class Fake: @unchecked Sendable {
            var signals: [Int32] = []
            var slept: TimeInterval = 0
        }
        let fake = Fake()

        let outcome = ProcessTermination.terminateAndWait(
            pid: 42,
            grace: 1,
            isRunning: { _ in true },
            send: { _, signal in fake.signals.append(signal) },
            sleep: { fake.slept += $0 }
        )

        #expect(outcome == .stillRunning)
        #expect(fake.signals == [SIGTERM, SIGKILL])
        #expect(abs(fake.slept - (1 + ProcessTermination.killWait)) < ProcessTermination.pollInterval * 2)
    }

    @Test func aGoneProcessIsNotSignalled() {
        var signals: [Int32] = []
        let outcome = ProcessTermination.terminateAndWait(
            pid: 42,
            isRunning: { _ in false },
            send: { _, signal in signals.append(signal) },
            sleep: { _ in }
        )
        #expect(outcome == .exited)
        #expect(signals.isEmpty)
    }

    @Test func aRecordedPidNowRunningAnotherDiskIsLeftAlone() {
        final class Capture: @unchecked Sendable { var terminated: [Int32] = [] }
        let capture = Capture()
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 0))
        profile.virtualDiskPath = "/Users/a/Windows.qcow2"
        let record = QEMULaunchRecord(
            kind: "qemu", provider: "qemu", isServerBacked: false, pid: 77,
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            arguments: ["-drive", "file=/Users/a/Windows.qcow2,if=none"],
            displayMode: nil, processLogPath: "/tmp/q.log", monitorSocketPath: "/tmp/m.sock",
            qmpSocketPath: nil, startedAt: Date()
        )

        for (commandLine, expected) in [
            ("qemu-system-aarch64 -drive file=/Users/b/Other.qcow2,if=none", [Int32]()),
            ("qemu-system-aarch64 -drive file=/Users/a/Windows.qcow2,if=none", [77])
        ] {
            capture.terminated = []
            LocalVMRuntimeService.stopQEMULaunchIfRunning(
                record,
                profile: profile,
                processIsRunning: { _ in true },
                processCommandLine: { _ in commandLine },
                processTerminator: { capture.terminated.append($0); return true }
            )
            #expect(capture.terminated == expected)
        }
    }
}
