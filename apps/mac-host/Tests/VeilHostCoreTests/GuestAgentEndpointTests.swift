import Darwin
import Foundation
import Testing
@testable import VeilHostCore

/// The agent's host port is chosen when Windows starts and read back from that start's launch record.
@Suite("Guest agent endpoint")
struct GuestAgentEndpointTests {
    private static func plan(arguments: [String]) -> QEMUWindowsBootPlan {
        QEMUWindowsBootPlan(
            executablePath: "/opt/qemu/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            summary: "test",
            arguments: arguments,
            warnings: []
        )
    }

    private static let netdev = "user,id=net0,hostfwd=tcp:127.0.0.1:18444-:18444,hostfwd=tcp:127.0.0.1:18445-:445,hostfwd=tcp:127.0.0.1:8080-:80"

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("GuestAgentEndpointTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - Reading and moving the forward

    @Test("the agent's host port is read from the forward that ends at its port in Windows")
    func readsTheForwardedPort() {
        #expect(QEMUWindowsBootPlanner.guestAgentHostPort(inArguments: ["-netdev", Self.netdev]) == 18_444)
        #expect(QEMUWindowsBootPlanner.guestAgentHostPort(
            inArguments: ["-m", "8192M", "-netdev", "user,id=net0,hostfwd=tcp:127.0.0.1:51234-:18444"]
        ) == 51_234)
        // Another forward that only shares the digits is not the agent's.
        #expect(QEMUWindowsBootPlanner.guestAgentHostPort(
            inArguments: ["-netdev", "user,id=net0,hostfwd=tcp:127.0.0.1:18444-:184440"]
        ) == nil)
        #expect(QEMUWindowsBootPlanner.guestAgentHostPort(inArguments: ["-netdev", "user,id=net0"]) == nil)
        #expect(QEMUWindowsBootPlanner.guestAgentHostPort(inArguments: []) == nil)
    }

    @Test("a plan built by the planner forwards the standard port")
    func plannerForwardsTheStandardPort() {
        #expect(QEMUWindowsBootPlanner.guestAgentForwardClause(hostPort: 18_444) == "hostfwd=tcp:127.0.0.1:18444-:18444")
        #expect(GuestAgentEndpoint.standard == "ws://127.0.0.1:18444")
        #expect(GuestAgentEndpoint.standardURL.absoluteString == "ws://127.0.0.1:18444")
    }

    @Test("moving the forward changes that clause and nothing else")
    func movesOnlyTheAgentForward() {
        let plan = Self.plan(arguments: ["-m", "8192M", "-netdev", Self.netdev, "-device", "usb-net,netdev=net0"])

        let moved = plan.forwardingGuestAgent(fromHostPort: 51_234)

        #expect(moved.arguments == [
            "-m", "8192M",
            "-netdev", "user,id=net0,hostfwd=tcp:127.0.0.1:51234-:18444,hostfwd=tcp:127.0.0.1:18445-:445,hostfwd=tcp:127.0.0.1:8080-:80",
            "-device", "usb-net,netdev=net0"
        ])
        #expect(QEMUWindowsBootPlanner.guestAgentHostPort(inArguments: moved.arguments) == 51_234)
        #expect(plan.forwardingGuestAgent(fromHostPort: 18_444) == plan)
        let none = Self.plan(arguments: ["-netdev", "user,id=net0"])
        #expect(none.forwardingGuestAgent(fromHostPort: 51_234) == none)
    }

    // MARK: - Choosing the port

    @Test("a free standard port is kept")
    func keepsAFreePort() throws {
        let plan = Self.plan(arguments: ["-netdev", Self.netdev])

        let port = try QEMUVMRuntimeBooter.chooseGuestAgentHostPort(
            for: plan,
            windowsOfThisAccount: { nil },
            isHostPortFree: { _ in true },
            emulatorOfThisAccount: { _ in Issue.record("not asked while the port is free"); return nil },
            freeHostPort: { Issue.record("not asked while the port is free"); return nil }
        )

        #expect(port == 18_444)
    }

    @Test("a port another account holds gives the start a free one")
    func takesAFreePortBesideAnotherAccount() throws {
        let plan = Self.plan(arguments: ["-netdev", Self.netdev])
        // The first two the system offers are forwarded for something else by this plan, the third is
        // taken by the time it is checked.
        var offered = [18_445, 8_080, 50_001, 50_002]

        let port = try QEMUVMRuntimeBooter.chooseGuestAgentHostPort(
            for: plan,
            windowsOfThisAccount: { nil },
            isHostPortFree: { $0 == 50_002 },
            emulatorOfThisAccount: { _ in nil },
            freeHostPort: { offered.isEmpty ? nil : offered.removeFirst() }
        )

        #expect(port == 50_002)
    }

    @Test("a Windows this account runs on a chosen port refuses the start although the usual port is free")
    func refusesBesideThisAccountsWindowsOnAnotherPort() {
        let plan = Self.plan(arguments: ["-netdev", Self.netdev])

        #expect(throws: VMRuntimeError.windowsAlreadyRunning(holder: "qemu-system-aarch64 (process 412)")) {
            _ = try QEMUVMRuntimeBooter.chooseGuestAgentHostPort(
                for: plan,
                windowsOfThisAccount: { "qemu-system-aarch64 (process 412)" },
                isHostPortFree: { _ in true },
                emulatorOfThisAccount: { _ in nil },
                freeHostPort: { Issue.record("no port beside this account's own Windows"); return 50_001 }
            )
        }
    }

    @Test("a Windows this account runs refuses the start while another account still holds the usual port")
    func refusesBesideThisAccountsWindowsAndAnotherAccounts() {
        let plan = Self.plan(arguments: ["-netdev", Self.netdev])

        #expect(throws: VMRuntimeError.windowsAlreadyRunning(holder: "qemu-system-aarch64 (process 412)")) {
            _ = try QEMUVMRuntimeBooter.chooseGuestAgentHostPort(
                for: plan,
                windowsOfThisAccount: { "qemu-system-aarch64 (process 412)" },
                isHostPortFree: { $0 != 18_444 },
                emulatorOfThisAccount: { _ in nil },
                freeHostPort: { Issue.record("no port beside this account's own Windows"); return 50_001 }
            )
        }
    }

    @Test("a Windows of this account is the QEMU started with the agent forward that listens on it")
    func findsWindowsByItsForward() {
        let veil = "/Applications/Veil.app/Contents/Resources/qemu/bin/qemu-system-aarch64 -machine virt "
            + "-netdev user,id=net0,hostfwd=tcp:127.0.0.1:51234-:18444,hostfwd=tcp:127.0.0.1:18445-:445 -display none"
        let commands: [(pid: Int32, command: String)] = [
            // Forwards a port, but not to the agent: not a Windows of Veil's.
            (410, "/opt/qemu/bin/qemu-system-aarch64 -netdev user,id=n,hostfwd=tcp:127.0.0.1:18444-:22"),
            // The shell veil-vmctl starts QEMU under spells the same words out and listens on nothing.
            (411, "/bin/sh -c exec \(veil)"),
            (412, veil),
        ]
        var asked: [Int32] = []

        let found = QEMUVMRuntimeBooter.windowsProcessOfThisAccount(
            commands: { commands },
            listens: { pid, port in
                asked.append(pid)
                return pid == 412 && port == 51_234
            }
        )

        #expect(found == 412)
        #expect(asked == [411, 412])
    }

    @Test("a QEMU run through UTM's launcher is found although its process is not named for QEMU")
    func findsWindowsRunThroughALauncher() {
        let launcher = "/Applications/UTM.app/Contents/XPCServices/QEMUHelper.xpc/Contents/MacOS/QEMULauncher.app/Contents/MacOS/QEMULauncher "
            + "/Applications/UTM.app/Contents/Frameworks/qemu-aarch64-softmmu.framework/Versions/A/qemu-aarch64-softmmu "
            + "-netdev user,id=net0,hostfwd=tcp:127.0.0.1:18444-:18444"

        let commands: [(pid: Int32, command: String)] = [(77, "/usr/bin/python3 -m http.server 18444"), (78, launcher)]

        let found = QEMUVMRuntimeBooter.windowsProcessOfThisAccount(
            commands: { commands },
            listens: { pid, port in pid == 78 && port == 18_444 }
        )

        #expect(found == 78)
        #expect(LocalListenerOwner.isEmulator(name: "QEMULauncher", commandLine: { launcher }))
        #expect(LocalListenerOwner.isEmulator(name: "qemu-system-aarch64", commandLine: {
            Issue.record("the name already tells")
            return nil
        }))
        #expect(!LocalListenerOwner.isEmulator(name: "python3", commandLine: { "/usr/bin/python3 -m http.server 18444" }))
        #expect(!LocalListenerOwner.isEmulator(name: "gone", commandLine: { nil }))
    }

    @Test("no QEMU, one that forwards nothing to the agent, and one that does not listen are no Windows")
    func findsNoWindowsWithoutAListeningForward() {
        #expect(QEMUVMRuntimeBooter.windowsProcessOfThisAccount(commands: { [] }, listens: { _, _ in
            Issue.record("nothing to ask about")
            return true
        }) == nil)
        let other: [(pid: Int32, command: String)] = [
            (410, "qemu-system-aarch64 -netdev user,id=n,hostfwd=tcp:127.0.0.1:18444-:22"),
        ]
        #expect(QEMUVMRuntimeBooter.windowsProcessOfThisAccount(commands: { other }, listens: { _, _ in true }) == nil)
        let silent: [(pid: Int32, command: String)] = [
            (410, "qemu-system-aarch64 -netdev user,id=n,hostfwd=tcp:127.0.0.1:18444-:18444"),
        ]
        #expect(QEMUVMRuntimeBooter.windowsProcessOfThisAccount(commands: { silent }, listens: { _, _ in false }) == nil)
    }

    @Test("a process list is read into ids and command lines")
    func readsAProcessList() {
        let lines = QEMUVMRuntimeBooter.commandLines(inProcessList: """
          412 /opt/qemu/bin/qemu-system-aarch64 -machine virt -display none
        90578 /bin/zsh -c echo  two  spaces
        not a line
        7

        """)

        #expect(lines.map(\.pid) == [412, 90_578])
        #expect(lines.map(\.command) == [
            "/opt/qemu/bin/qemu-system-aarch64 -machine virt -display none",
            "/bin/zsh -c echo  two  spaces",
        ])
    }

    @Test("this account's own processes are listed with their command lines")
    func listsOwnProcesses() {
        let own = QEMUVMRuntimeBooter.ownCommandLines()

        #expect(own.contains { $0.pid == getpid() })
    }

    @Test("a port held by a QEMU of this account that is no Windows refuses the start")
    func refusesBesideThisAccountsOtherEmulator() {
        let plan = Self.plan(arguments: ["-netdev", Self.netdev])

        #expect(throws: VMRuntimeError.hostPortBusy(port: 18_444, holder: "qemu-system-aarch64 (process 412)")) {
            _ = try QEMUVMRuntimeBooter.chooseGuestAgentHostPort(
                for: plan,
                windowsOfThisAccount: { nil },
                isHostPortFree: { _ in false },
                emulatorOfThisAccount: { $0 == 18_444 ? "qemu-system-aarch64 (process 412)" : nil },
                freeHostPort: { Issue.record("no other port beside this account's own QEMU"); return 50_001 }
            )
        }
    }

    @Test("no free port at all reports the standard one as busy")
    func reportsWhenNothingIsFree() {
        let plan = Self.plan(arguments: ["-netdev", Self.netdev])

        #expect(throws: VMRuntimeError.hostPortBusy(port: 18_444, holder: nil)) {
            _ = try QEMUVMRuntimeBooter.chooseGuestAgentHostPort(
                for: plan,
                windowsOfThisAccount: { nil },
                isHostPortFree: { _ in false },
                emulatorOfThisAccount: { _ in nil },
                freeHostPort: { nil }
            )
        }
    }

    @Test("a plan that forwards no agent port chooses none")
    func choosesNothingWithoutAForward() throws {
        let port = try QEMUVMRuntimeBooter.chooseGuestAgentHostPort(
            for: Self.plan(arguments: ["-netdev", "user,id=net0"]),
            windowsOfThisAccount: { nil },
            isHostPortFree: { _ in false },
            emulatorOfThisAccount: { _ in nil },
            freeHostPort: { 50_001 }
        )

        #expect(port == nil)
    }

    /// A socket listening on a port of 127.0.0.1 the system picked.
    private func listen() throws -> (descriptor: Int32, port: Int) {
        let descriptor = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        try #require(descriptor >= 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        try #require(bound == 0)
        try #require(Darwin.listen(descriptor, 4) == 0)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(descriptor, $0, &length)
            }
        }
        try #require(named == 0)
        return (descriptor, Int(UInt16(bigEndian: address.sin_port)))
    }

    @Test("with the planned port really taken by a program that is not QEMU, a port QEMU can bind is chosen")
    func choosesABindablePortBesideARealListener() throws {
        let held = try listen()
        defer { close(held.descriptor) }
        let plan = Self.plan(arguments: ["-netdev", "user,id=net0,hostfwd=tcp:127.0.0.1:\(held.port)-:18444"])
        #expect(!LocalQEMUWindowsBootPlanFactory.isLoopbackPortFree(held.port))
        // This test process holds it, and it is not an emulator.
        #expect(LocalListenerOwner.emulatorDescription(loopbackPort: held.port) == nil)

        let chosen = try #require(try QEMUVMRuntimeBooter.chooseGuestAgentHostPort(
            for: plan,
            // Not asked of this Mac: a Windows running here would refuse the start.
            windowsOfThisAccount: { nil },
            isHostPortFree: LocalQEMUWindowsBootPlanFactory.isLoopbackPortFree,
            emulatorOfThisAccount: LocalListenerOwner.emulatorDescription(loopbackPort:),
            freeHostPort: QEMUVMRuntimeBooter.freeLoopbackPort
        ))

        #expect(chosen != held.port)
        #expect(LocalQEMUWindowsBootPlanFactory.isLoopbackPortFree(chosen))
        let moved = plan.forwardingGuestAgent(fromHostPort: chosen)
        #expect(moved.arguments == ["-netdev", "user,id=net0,hostfwd=tcp:127.0.0.1:\(chosen)-:18444"])
    }

    @Test("one process is asked whether it listens on a port, and another account's is never said to")
    func asksOneProcessAboutAPort() throws {
        let held = try listen()
        defer { close(held.descriptor) }
        let free = try #require(QEMUVMRuntimeBooter.freeLoopbackPort())

        #expect(LocalListenerOwner.listens(getpid(), onLoopbackPort: held.port))
        #expect(!LocalListenerOwner.listens(getpid(), onLoopbackPort: free))
        // launchd is root's: its sockets cannot be read.
        #expect(!LocalListenerOwner.listens(1, onLoopbackPort: held.port))
        #expect(!LocalListenerOwner.listens(getpid(), onLoopbackPort: 70_000))
    }

    @Test("the system hands out a port nothing listens on")
    func freeLoopbackPortIsFree() throws {
        let port = try #require(QEMUVMRuntimeBooter.freeLoopbackPort())

        #expect((1 ... 65_535).contains(port))
        #expect(LocalQEMUWindowsBootPlanFactory.isLoopbackPortFree(port))
    }

    // MARK: - Reading it back

    private func writeRecord(arguments: [String], to url: URL) throws {
        let record = QEMULaunchRecord(
            pid: 412,
            executablePath: "/opt/qemu/bin/qemu-system-aarch64",
            arguments: arguments,
            processLogPath: "/tmp/qemu.log",
            monitorSocketPath: "/tmp/monitor.sock",
            startedAt: Date(timeIntervalSince1970: 1_797_552_000)
        )
        try JSONEncoder.veilDiagnostics.encode(record).write(to: url)
    }

    @Test("the shared folder's port is read back from a launch record")
    func readsTheSharedFolderPortOfALaunchRecord() throws {
        let directory = try temporaryDirectory()
        let both = directory.appendingPathComponent("both.json")
        let agentOnly = directory.appendingPathComponent("agent-only.json")
        try writeRecord(
            arguments: ["-netdev", "user,id=net0,hostfwd=tcp:127.0.0.1:18444-:18444,hostfwd=tcp:127.0.0.1:18445-:445"],
            to: both
        )
        try writeRecord(arguments: ["-netdev", "user,id=net0,hostfwd=tcp:127.0.0.1:51234-:18444"], to: agentOnly)

        let recorded = LaunchRecordForwards(launchRecordAt: both)
        #expect(recorded.isRecorded)
        #expect(recorded.agentHostPort == 18_444)
        #expect(recorded.sharedFolderHostPort == 18_445)
        #expect(GuestSharedFolderEndpoint.hostPort(in: recorded) == 18_445)

        // Started while the port was taken: the plan left the forward out, and this Windows has none.
        let withoutForward = LaunchRecordForwards(launchRecordAt: agentOnly)
        #expect(withoutForward.isRecorded)
        #expect(GuestSharedFolderEndpoint.hostPort(in: withoutForward) == nil)

        // No start recorded: the port a start would forward.
        let missing = LaunchRecordForwards(launchRecordAt: directory.appendingPathComponent("missing.json"))
        #expect(missing.isRecorded == false)
        #expect(GuestSharedFolderEndpoint.hostPort(in: missing) == 18_445)
    }

    @Test("the shared folder's forward is told from the agent's and from a user's own")
    func readsTheSharedFolderForward() {
        #expect(QEMUWindowsBootPlanner.sharedFolderHostPort(inArguments: [
            "-netdev", "user,id=net0,hostfwd=tcp:127.0.0.1:18444-:18444,hostfwd=tcp:127.0.0.1:51235-:445",
        ]) == 51_235)
        // Not Veil's: bound to every address, or ending at another port in Windows.
        #expect(QEMUWindowsBootPlanner.sharedFolderHostPort(inArguments: [
            "-netdev", "user,id=net0,hostfwd=tcp::18445-:445,hostfwd=tcp:127.0.0.1:18445-:4450",
        ]) == nil)
    }

    @Test("the port is read back from a launch record")
    func readsThePortOfALaunchRecord() throws {
        let directory = try temporaryDirectory()
        let moved = directory.appendingPathComponent("moved.json")
        let standard = directory.appendingPathComponent("standard.json")
        let bare = directory.appendingPathComponent("bare.json")
        try writeRecord(arguments: ["-netdev", "user,id=net0,hostfwd=tcp:127.0.0.1:51234-:18444"], to: moved)
        try writeRecord(arguments: ["-netdev", Self.netdev], to: standard)
        try writeRecord(arguments: ["-display", "none"], to: bare)
        try Data("not a record".utf8).write(to: directory.appendingPathComponent("broken.json"))

        #expect(GuestAgentEndpoint.hostPort(inLaunchRecordAt: moved) == 51_234)
        #expect(GuestAgentEndpoint.hostPort(inLaunchRecordAt: standard) == 18_444)
        #expect(GuestAgentEndpoint.hostPort(inLaunchRecordAt: bare) == nil)
        #expect(GuestAgentEndpoint.hostPort(inLaunchRecordAt: directory.appendingPathComponent("broken.json")) == nil)
        #expect(GuestAgentEndpoint.hostPort(inLaunchRecordAt: directory.appendingPathComponent("missing.json")) == nil)
    }

    @Test("VEIL_AGENT_URL is used as written, and an empty one is no setting")
    func environmentWins() {
        #expect(GuestAgentEndpoint.current(environment: ["VEIL_AGENT_URL": "ws://10.0.0.5:9000"]) == "ws://10.0.0.5:9000")
        #expect(GuestAgentEndpoint.currentURL(environment: ["VEIL_AGENT_URL": "ws://10.0.0.5:9000"]).port == 9_000)
        let unset = GuestAgentEndpoint.current(environment: [:])
        #expect(GuestAgentEndpoint.current(environment: ["VEIL_AGENT_URL": ""]) == unset)
        #expect(unset.hasPrefix("ws://127.0.0.1:"))
        #expect(GuestAgentEndpoint.url(for: "ws://127.0.0.1:51234").port == 51_234)
        #expect(GuestAgentEndpoint.url(for: "") == GuestAgentEndpoint.standardURL)
    }

    @Test("the steps for an unreachable agent name the forward of the endpoint that was tried")
    func unavailableNamesTheForward() {
        let moved = AgentConnectionDiagnostic.unavailable(endpoint: "ws://127.0.0.1:51234", errorMessage: "refused")
        let standard = AgentConnectionDiagnostic.unavailable(endpoint: "ws://127.0.0.1:18444", errorMessage: "refused")

        #expect(moved.nextActions.contains { $0.contains("hostfwd=tcp:127.0.0.1:51234-:18444") })
        #expect(standard.nextActions.contains { $0.contains("hostfwd=tcp:127.0.0.1:18444-:18444") })
    }

    // MARK: - The start

    private final class Capture: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [String] = []
        private var started: [String] = []
        func setArguments(_ arguments: [String]) { lock.withLock { storage = arguments } }
        func add(_ event: String) { lock.withLock { started.append(event) } }
        var arguments: [String] { lock.withLock { storage } }
        var events: [String] { lock.withLock { started } }
    }

    private func makeBooter(
        directory: URL,
        capture: Capture,
        chooser: @escaping @Sendable (QEMUWindowsBootPlan) throws -> Int?
    ) throws -> (booter: QEMUVMRuntimeBooter, profile: VMProfile) {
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
        let booter = QEMUVMRuntimeBooter(
            diagnosticsDirectory: directory,
            planBuilder: { _ in plan },
            tpmEmulatorRunner: { _ in capture.add("tpm-start") },
            tpmEmulatorStopper: { _ in capture.add("tpm-stop") },
            processRunner: { process in
                capture.add("qemu-start")
                capture.setArguments(process.arguments ?? [])
            },
            frontmostRunner: {},
            bootKeySender: { _ in true },
            displayMode: .vncLoopback,
            agentAccessDirectory: directory.appendingPathComponent("Agent Access", isDirectory: true),
            runLockDirectory: directory.appendingPathComponent("RunLocks", isDirectory: true),
            agentHostPortChooser: chooser
        )
        return (booter, profile)
    }

    @Test("a start beside another account's Windows forwards the chosen port and records it")
    func startForwardsAndRecordsTheChosenPort() async throws {
        let directory = try temporaryDirectory()
        let capture = Capture()
        let machine = try makeBooter(directory: directory, capture: capture) { _ in 51_234 }

        let state = try await machine.booter.start(profile: machine.profile)

        #expect(state == .running)
        #expect(QEMUWindowsBootPlanner.guestAgentHostPort(inArguments: capture.arguments) == 51_234)
        #expect(!capture.arguments.contains { $0.contains("hostfwd=tcp:127.0.0.1:18444-:18444") })
        // The shared folder's forward is where the plan put it.
        #expect(capture.arguments.contains { $0.contains("hostfwd=tcp:127.0.0.1:18445-:445") })
        let record = directory
            .appendingPathComponent("QEMU Launch", isDirectory: true)
            .appendingPathComponent("qemu-launch-latest.json")
        #expect(GuestAgentEndpoint.hostPort(inLaunchRecordAt: record) == 51_234)
    }

    @Test("a start that keeps the standard port leaves the plan's arguments as they were")
    func startKeepsTheStandardPort() async throws {
        let directory = try temporaryDirectory()
        let capture = Capture()
        let machine = try makeBooter(directory: directory, capture: capture) {
            QEMUWindowsBootPlanner.guestAgentHostPort(inArguments: $0.arguments)
        }

        _ = try await machine.booter.start(profile: machine.profile)

        #expect(QEMUWindowsBootPlanner.guestAgentHostPort(inArguments: capture.arguments) == 18_444)
    }

    @Test("a start refused over the port starts neither the TPM emulator nor QEMU")
    func refusedStartStartsNothing() async throws {
        let directory = try temporaryDirectory()
        let capture = Capture()
        let busy = VMRuntimeError.hostPortBusy(port: 18_444, holder: "qemu-system-aarch64 (process 412)")
        let machine = try makeBooter(directory: directory, capture: capture) { _ in throw busy }

        await #expect(throws: busy) {
            _ = try await machine.booter.start(profile: machine.profile)
        }

        #expect(capture.events.isEmpty)
        #expect(GuestAgentAccessStore.load(directory: directory.appendingPathComponent("Agent Access", isDirectory: true)) == nil)
    }

    // MARK: - Connections

    private final class Target: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: URL
        init(_ url: URL) { storage = url }
        var url: URL {
            get { lock.withLock { storage } }
            set { lock.withLock { storage = newValue } }
        }
    }

    @Test("a new connection goes where the address points by then")
    func transportFollowsTheAddress() async throws {
        let first = try LoopbackAgentServer()
        let second = try LoopbackAgentServer()
        let firstURL = try await first.start()
        let secondURL = try await second.start()
        defer {
            first.stop()
            second.stop()
        }
        let target = Target(firstURL)
        let transport = URLSessionWebSocketTransport(
            address: GuestAgentAddress { target.url },
            access: .fixed(nil)
        )
        func ask(_ id: String) async throws {
            let message = Data(#"{"type":"agent.health.request","requestId":"\#(id)"}"#.utf8)
            let replies = try await transport.send(message, expectedReplies: 1, replyTimeout: 5)
            #expect(URLSessionWebSocketTransport.requestId(of: try #require(replies.first)) == id)
        }

        try await ask("a")
        #expect(first.connectionCount == 1)
        #expect(second.connectionCount == 0)

        // Windows went away and started again on another host port.
        first.stop()
        transport.pool.closeAll()
        target.url = secondURL
        try await ask("b")

        #expect(first.connectionCount == 1)
        #expect(second.connectionCount == 1)
        transport.pool.closeAll()
    }

    @Test("a fixed address stays what it was given")
    func fixedAddress() throws {
        let url = try #require(URL(string: "ws://127.0.0.1:51234"))

        #expect(GuestAgentAddress.fixed(url).url == url)
    }
}
