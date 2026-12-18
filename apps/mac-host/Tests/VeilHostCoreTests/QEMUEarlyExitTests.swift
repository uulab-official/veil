import Foundation
import Testing
@testable import VeilHostCore

@Suite("QEMU exiting at launch")
struct QEMUEarlyExitTests {
    @Test("A process that exits at once is reported, with the end of its output")
    func reportsAnImmediateExit() async throws {
        let logURL = FileManager.default.temporaryDirectory.appendingPathComponent("qemu-early-exit-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: logURL) }
        let handle = try FileHandle(forWritingTo: logURL)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "echo 'starting'; echo \"qemu-system-aarch64: -drive id=system: Could not open 'disk.img': Permission denied\" >&2; exit 1"]
        process.standardOutput = handle
        process.standardError = handle
        try process.run()

        #expect(await QEMUVMRuntimeBooter.exitedAtLaunch(process, window: .seconds(5)))
        try handle.close()
        #expect(process.terminationStatus == 1)
        let detail = QEMUVMRuntimeBooter.launchFailureDetail(logURL: logURL)
        #expect(detail.hasSuffix("Could not open 'disk.img': Permission denied"))

        let error = VMRuntimeError.qemuExitedAtLaunch(status: 1, detail: detail)
        #expect(error.errorDescription?.contains("Permission denied") == true)
    }

    @Test("A forward QEMU could not listen on is read from its output")
    func readsARefusedHostForward() {
        // What QEMU 11.1.3 wrote when 127.0.0.1:28445 was taken, after an earlier line.
        let output = "starting qemu-system-aarch64: -netdev user,id=n0,hostfwd=tcp:127.0.0.1:28445-:18444,"
            + "hostfwd=tcp:127.0.0.1:28446-:445: Could not set up host forwarding rule 'tcp:127.0.0.1:28445-:18444'"

        #expect(QEMUVMRuntimeBooter.refusedHostForward(inLaunchOutput: output)
            == .init(isTCP: true, address: "127.0.0.1", port: 28_445))
        #expect(QEMUVMRuntimeBooter.refusedHostForward(
            inLaunchOutput: "Could not set up host forwarding rule 'udp::5353-:5353'"
        ) == .init(isTCP: false, address: "", port: 5_353))
        #expect(QEMUVMRuntimeBooter.refusedHostForward(
            inLaunchOutput: "Could not set up host forwarding rule 'tcp:[::1]:8080-:80'"
        ) == .init(isTCP: true, address: "::1", port: 8_080))
        #expect(QEMUVMRuntimeBooter.refusedHostForward(
            inLaunchOutput: "Could not open 'disk.img': Permission denied"
        ) == nil)
        #expect(QEMUVMRuntimeBooter.refusedHostForward(
            inLaunchOutput: "Could not set up host forwarding rule 'tcp:127.0.0.1:port-:1'"
        ) == nil)
    }

    @Test("A port in use is reported with who holds it, when that can be seen")
    func namesTheHolderOfABusyPort() throws {
        let named = VMRuntimeError.hostPortBusy(port: 18_444, holder: "qemu-system-aarch64 (process 412)")
        #expect(named.errorDescription?.contains("port 18444") == true)
        #expect(named.errorDescription?.contains("qemu-system-aarch64 (process 412)") == true)
        let unseen = VMRuntimeError.hostPortBusy(port: 18_444, holder: nil)
        #expect(unseen.errorDescription?.contains("another account") == true)

        // UDP forwards are not looked up, and nothing listens on the discard port.
        #expect(QEMUVMRuntimeBooter.holder(of: .init(isTCP: false, address: "", port: 5_353)) == nil)
        #expect(QEMUVMRuntimeBooter.holder(of: .init(isTCP: true, address: "127.0.0.1", port: 9)) == nil)
    }

    @Test("A process still running after the window is not reported")
    func keepsARunningProcess() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        // Far longer than any test run, so only the terminate below ends it: a loaded CI runner once took
        // seven seconds to get through this test, and a five-second sleep had exited by then.
        process.arguments = ["600"]
        try process.run()
        defer { process.terminate() }

        #expect(!(await QEMUVMRuntimeBooter.exitedAtLaunch(process, window: .milliseconds(200))))
    }

    @Test("A process a test runner never started is not watched")
    func ignoresAProcessThatNeverStarted() async {
        #expect(!(await QEMUVMRuntimeBooter.exitedAtLaunch(Process(), window: .milliseconds(200))))
    }

    @Test("Long output keeps its end")
    func trimsLongOutput() throws {
        let logURL = FileManager.default.temporaryDirectory.appendingPathComponent("qemu-long-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: logURL) }
        try Data((String(repeating: "x", count: 2_000) + "\nlast line\n").utf8).write(to: logURL)
        let detail = QEMUVMRuntimeBooter.launchFailureDetail(logURL: logURL, maximumCharacters: 100)
        #expect(detail.count == 100)
        #expect(detail.hasSuffix("last line"))
        #expect(QEMUVMRuntimeBooter.launchFailureDetail(logURL: URL(fileURLWithPath: "/no/such/log")) == "")
    }
}
