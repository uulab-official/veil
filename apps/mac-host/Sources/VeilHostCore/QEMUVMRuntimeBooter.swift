import Foundation

public struct QEMULaunchRecord: Codable, Equatable, Sendable {
    public var kind: String
    public var provider: String
    public var isServerBacked: Bool
    public var pid: Int32?
    public var executablePath: String
    public var arguments: [String]
    public var displayMode: QEMUWindowsBootDisplayMode?
    public var processLogPath: String
    public var monitorSocketPath: String
    public var qmpSocketPath: String?
    public var vncHost: String?
    public var vncPort: Int?
    /// QEMU's display server on a Unix socket only this user can open, instead of a loopback TCP port
    /// every account on the Mac can reach. Set for launches since 2026-11-14; older records carry
    /// `vncHost`/`vncPort`.
    public var vncSocketPath: String?
    public var consoleScreenshotPath: String?
    public var consoleScreenshotRefreshedAt: Date?
    /// The most recent live VNC observation, when `qemu-display-smoke` has validated the running
    /// console. A screenshot timestamp alone is not enough: a successfully captured all-black frame
    /// is still a broken console for the purposes of app launch recovery.
    public var consoleVisualState: QEMUConsoleVisualState?
    public var consoleVisualStateAt: Date?
    public var startedAt: Date

    public init(
        kind: String = "qemuWindowsArmLaunch",
        provider: String = "QEMU/HVF",
        isServerBacked: Bool = false,
        pid: Int32?,
        executablePath: String,
        arguments: [String],
        displayMode: QEMUWindowsBootDisplayMode? = .nativeCocoa,
        processLogPath: String,
        monitorSocketPath: String,
        qmpSocketPath: String? = nil,
        vncHost: String? = nil,
        vncPort: Int? = nil,
        vncSocketPath: String? = nil,
        consoleScreenshotPath: String? = nil,
        consoleScreenshotRefreshedAt: Date? = nil,
        consoleVisualState: QEMUConsoleVisualState? = nil,
        consoleVisualStateAt: Date? = nil,
        startedAt: Date
    ) {
        self.kind = kind
        self.provider = provider
        self.isServerBacked = isServerBacked
        self.pid = pid
        self.executablePath = executablePath
        self.arguments = arguments
        self.displayMode = displayMode
        self.processLogPath = processLogPath
        self.monitorSocketPath = monitorSocketPath
        self.qmpSocketPath = qmpSocketPath
        self.vncHost = vncHost
        self.vncPort = vncPort
        self.vncSocketPath = vncSocketPath
        self.consoleScreenshotPath = consoleScreenshotPath
        self.consoleScreenshotRefreshedAt = consoleScreenshotRefreshedAt
        self.consoleVisualState = consoleVisualState
        self.consoleVisualStateAt = consoleVisualStateAt
        self.startedAt = startedAt
    }
}

public protocol QEMULaunchRecordStore: Sendable {
    func loadLatest() async throws -> QEMULaunchRecord?
}

public struct QEMURunningProcess: Codable, Equatable, Sendable {
    public var pid: Int32
    public var commandLine: String
    public var monitorSocketPath: String?
    public var qmpSocketPath: String?

    public init(
        pid: Int32,
        commandLine: String,
        monitorSocketPath: String? = nil,
        qmpSocketPath: String? = nil
    ) {
        self.pid = pid
        self.commandLine = commandLine
        self.monitorSocketPath = monitorSocketPath
        self.qmpSocketPath = qmpSocketPath
    }
}

public struct JSONQEMULaunchRecordStore: QEMULaunchRecordStore {
    private let fixedDirectory: URL?
    private let fileName: String

    /// A nil directory follows the selected library machine's diagnostics folder.
    public init(
        directory: URL? = nil,
        fileName: String = JSONQEMULaunchRecordStore.latestFileName
    ) {
        self.fixedDirectory = directory
        self.fileName = fileName
    }

    public static let latestFileName = "qemu-launch-latest.json"

    /// The latest launch record of the selected library machine.
    public static var defaultLatestRecordURL: URL {
        QEMUVMRuntimeBooter.defaultDiagnosticsDirectory()
            .appendingPathComponent("QEMU Launch", isDirectory: true)
            .appendingPathComponent(latestFileName)
    }

    private var directory: URL {
        fixedDirectory ?? QEMUVMRuntimeBooter.defaultDiagnosticsDirectory()
            .appendingPathComponent("QEMU Launch", isDirectory: true)
    }

    public func loadLatest() async throws -> QEMULaunchRecord? {
        let url = directory.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }

        let data = try Data(contentsOf: url)
        return try JSONDecoder.veilDiagnostics.decode(QEMULaunchRecord.self, from: data)
    }
}

public final class QEMUVMRuntimeBooter: VMRuntimeBooting, @unchecked Sendable {
    public static let shared = QEMUVMRuntimeBooter()

    private let fixedDiagnosticsDirectory: URL?
    private let planBuilder: @Sendable (VMProfile) throws -> QEMUWindowsBootPlan
    private let tpmEmulatorRunner: @Sendable (QEMUWindowsBootPlan) throws -> Void
    private let tpmEmulatorStopper: @Sendable (QEMUWindowsBootPlan) -> Void
    private let processRunner: @Sendable (Process) throws -> Void
    private let frontmostRunner: @Sendable () -> Void
    private let bootKeySender: @Sendable (URL) -> Bool
    private let consoleScreenshotCapturer: @Sendable (URL, URL) -> Void
    private let displayMode: QEMUWindowsBootDisplayMode
    private let suspensionController: QEMUVMSuspensionController
    private let suspensionRecordStore: any VMSuspensionRecordStore
    private let qmpControl: any QEMUQMPControlling
    private let agentAccessDirectory: URL
    private let runLockDirectory: URL
    private let agentHostPortChooser: @Sendable (QEMUWindowsBootPlan) throws -> Int?
    private var process: Process?
    private var monitorSocketURL: URL?
    private var qmpSocketURL: URL?

    public init(
        diagnosticsDirectory: URL? = nil,
        planBuilder: @escaping @Sendable (VMProfile) throws -> QEMUWindowsBootPlan = QEMUVMRuntimeBooter.makePlan(for:),
        tpmEmulatorRunner: @escaping @Sendable (QEMUWindowsBootPlan) throws -> Void = QEMUVMRuntimeBooter.startTPMEmulatorIfNeeded,
        tpmEmulatorStopper: @escaping @Sendable (QEMUWindowsBootPlan) -> Void = { QEMUVMRuntimeBooter.stopUnclaimedTPMEmulator(plan: $0) },
        processRunner: @escaping @Sendable (Process) throws -> Void = { try $0.run() },
        frontmostRunner: @escaping @Sendable () -> Void = QEMUVMRuntimeBooter.bringQEMUToFrontIfAllowed,
        bootKeySender: @escaping @Sendable (URL) -> Bool = QEMUVMRuntimeBooter.sendWindowsInstallerBootKey,
        consoleScreenshotCapturer: @escaping @Sendable (URL, URL) -> Void = QEMUVMRuntimeBooter.captureConsoleScreenshot,
        displayMode: QEMUWindowsBootDisplayMode = .nativeCocoa,
        suspensionController: QEMUVMSuspensionController = QEMUVMSuspensionController(),
        suspensionRecordStore: (any VMSuspensionRecordStore)? = nil,
        qmpControl: any QEMUQMPControlling = QEMUQMPClient(),
        agentAccessDirectory: URL = GuestAgentAccessStore.defaultDirectoryURL,
        runLockDirectory: URL = VMDiskRunLock.defaultDirectory,
        agentHostPortChooser: @escaping @Sendable (QEMUWindowsBootPlan) throws -> Int? = {
            try QEMUVMRuntimeBooter.chooseGuestAgentHostPort(for: $0)
        }
    ) {
        self.fixedDiagnosticsDirectory = diagnosticsDirectory
        self.agentAccessDirectory = agentAccessDirectory
        self.runLockDirectory = runLockDirectory
        self.agentHostPortChooser = agentHostPortChooser
        self.planBuilder = planBuilder
        self.tpmEmulatorRunner = tpmEmulatorRunner
        self.tpmEmulatorStopper = tpmEmulatorStopper
        self.processRunner = processRunner
        self.frontmostRunner = frontmostRunner
        self.bootKeySender = bootKeySender
        self.consoleScreenshotCapturer = consoleScreenshotCapturer
        self.displayMode = displayMode
        self.suspensionController = suspensionController
        self.qmpControl = qmpControl
        self.suspensionRecordStore = suspensionRecordStore
            ?? JSONVMSuspensionRecordStore(
                directory: diagnosticsDirectory?.appendingPathComponent("QEMU Suspend", isDirectory: true)
            )
    }

    /// Without an explicit directory, records go to the selected library machine's folder. Veil
    /// runs one machine at a time and refuses to switch while one runs, so this cannot change
    /// under a live process.
    private var diagnosticsDirectory: URL {
        fixedDiagnosticsDirectory ?? Self.defaultDiagnosticsDirectory()
    }

    public var supportsNativeDisplayWindow: Bool {
        displayMode == .nativeCocoa
    }

    public func runtimeState() async -> VMRuntimeState? {
        guard let process else {
            return nil
        }

        return process.isRunning ? .running : .stopped
    }

    public func recoverStalledRuntime() async -> QEMURuntimeRecoveryResult {
        await QEMURuntimeRecoveryController(
            qmp: qmpControl,
            launchRecordStore: launchRecordStore()
        ).recoverStalledRuntime()
    }

    public func start(profile: VMProfile) async throws -> VMRuntimeState {
        if process?.isRunning == true {
            if displayMode == .nativeCocoa {
                frontmostRunner()
            }
            return .running
        }

        if let runningProcess = Self.runningProcess(attachedToVirtualDiskPath: profile.virtualDiskPath) {
            throw VMRuntimeError.qemuAlreadyRunning(pid: runningProcess.pid)
        }

        return try await launch(profile: profile, incomingMemoryStatePath: nil)
    }

    /// Shared launch path for a cold boot and for resuming a suspended memory-state stream.
    ///
    /// `incomingMemoryStatePath` is the only behavioral difference: when present QEMU starts paused
    /// and loads the stream rather than booting, and the installer boot-key helper is suppressed so
    /// a resumed Windows session never receives spurious keystrokes.
    private func launch(
        profile: VMProfile,
        incomingMemoryStatePath: String?
    ) async throws -> VMRuntimeState {
        let isResuming = incomingMemoryStatePath != nil
        // A cold boot only: Windows reads SMBIOS as it starts, and a resumed Windows keeps the tables it
        // booted with. Settled before anything is started, so a failure leaves nothing running. The new
        // secrets become the ones connections use only once this QEMU runs; until then a suspended session,
        // or a Windows this start turns out to collide with, keeps the ones it has.
        let agentBoot = isResuming ? nil : try prepareAgentBoot()
        var agentBootCommitted = false
        defer {
            if !agentBootCommitted {
                agentBoot?.discard()
            }
        }
        let tokenArguments = agentBoot?.smbiosArguments ?? []
        let builtPlan = try planBuilder(profile)
        let readiness = QEMUWindowsReadinessDoctor().makeReport(profile: profile, plan: builtPlan)
        guard readiness.overallState == .ready else {
            throw VMRuntimeError.qemuNotReady(readiness.nextActions.joined(separator: " "))
        }
        let shouldSendInstallerBootKey = !isResuming && QEMUWindowsInstallerBootPolicy.shouldSendBootKey(
            profile: profile,
            virtualDiskAllocatedBytes: QEMUWindowsInstallerBootPolicy.allocatedFileSize(path: profile.virtualDiskPath)
        )

        let launchDirectory = try qemuLaunchDirectory()
        let stamp = Self.timestamp()
        let logURL = launchDirectory.appendingPathComponent("qemu-launch-\(stamp).log")
        let serialLogURL = launchDirectory.appendingPathComponent("qemu-launch-\(stamp).serial.log")
        let consoleScreenshotURL = launchDirectory.appendingPathComponent("qemu-console-\(stamp).png")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let logHandle = try FileHandle(forWritingTo: logURL)
        let monitorSocketURL = Self.monitorSocketURL()
        let qmpSocketURL = Self.qmpSocketURL()
        // A Unix socket rather than a loopback port: any account on the Mac can open 127.0.0.1, and the
        // display connection carries the keyboard and mouse.
        let vncSocketURL = displayMode == .vncLoopback ? Self.vncSocketURL() : nil
        // QEMU holds the disk's run lock for as long as it runs, so a second QEMU or a disk task cannot open
        // the disk under it, even after Veil quits. Checked first only to say why a start cannot begin, and
        // before the TPM emulator starts so a refused start leaves nothing running.
        var runLockArguments: [String] = []
        if let diskPath = profile.virtualDiskPath, !diskPath.isEmpty {
            guard VMDiskRunLock.isAvailable(forVirtualDiskPath: diskPath, directory: runLockDirectory) else {
                throw VMRuntimeError.virtualDiskBusy
            }
            runLockArguments = try VMDiskRunLock.qemuArguments(forVirtualDiskPath: diskPath, directory: runLockDirectory)
        }
        // Settled before the TPM emulator starts, so a start refused over the port leaves nothing running.
        let plan = try forwardingAgentFromAFreePort(builtPlan)
        try tpmEmulatorRunner(plan)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: plan.executablePath)
        // QEMU and the libraries it loads write stray files (the GPU runtime's `_dxmt.log`, core dumps) to
        // the working directory, which was whatever Veil or `veil-vmctl` happened to be started from.
        process.currentDirectoryURL = launchDirectory
        process.arguments = QEMUWindowsBootLaunchPlanner().makeArguments(
            from: plan,
            serialLogPath: serialLogURL.path,
            monitorSocketPath: monitorSocketURL.path,
            qmpSocketPath: qmpSocketURL.path,
            bootDiskFirst: !shouldSendInstallerBootKey,
            displayMode: displayMode,
            vncSocketPath: vncSocketURL?.path,
            incomingMemoryStatePath: incomingMemoryStatePath
        )
        process.arguments = (process.arguments ?? []) + tokenArguments + runLockArguments
        if let extraEnvironment = plan.processEnvironment {
            process.environment = ProcessInfo.processInfo.environment.merging(extraEnvironment) { _, added in added }
        }
        process.standardOutput = logHandle
        process.standardError = logHandle
        do {
            try processRunner(process)
        } catch {
            // swtpm exits by itself only after QEMU has connected to it and gone away again.
            tpmEmulatorStopper(plan)
            throw error
        }
        if await Self.exitedAtLaunch(process) {
            tpmEmulatorStopper(plan)
            try? logHandle.close()
            let detail = Self.launchFailureDetail(logURL: logURL)
            VeilLog.runtime.error("QEMU exited right after launch with status \(process.terminationStatus, privacy: .public).")
            if let refused = Self.refusedHostForward(inLaunchOutput: detail) {
                throw VMRuntimeError.hostPortBusy(port: Int(refused.port), holder: Self.holder(of: refused))
            }
            throw VMRuntimeError.qemuExitedAtLaunch(status: process.terminationStatus, detail: detail)
        }
        Self.restrictToOwner([monitorSocketURL, qmpSocketURL, vncSocketURL].compactMap { $0 })
        if let agentBoot {
            do {
                try agentBoot.commit()
            } catch {
                // Windows runs with secrets Veil could not keep: its agent stays out of reach until
                // Windows is started again.
                VeilLog.runtime.error("Could not store the Windows agent secrets: \(String(describing: error))")
            }
            agentBootCommitted = true
        }
        self.process = process
        self.monitorSocketURL = monitorSocketURL
        self.qmpSocketURL = qmpSocketURL
        try writeLaunchRecord(
            process: process,
            plan: plan,
            arguments: process.arguments ?? [],
            processLogURL: logURL,
            monitorSocketURL: monitorSocketURL,
            qmpSocketURL: qmpSocketURL,
            vncSocketURL: vncSocketURL,
            consoleScreenshotURL: consoleScreenshotURL,
            directory: launchDirectory,
            stamp: stamp
        )
        if !isResuming {
            // A cold boot invalidates any saved memory-state stream: once Windows runs again the raw
            // disk moves past the state that stream describes, so loading it later would corrupt the
            // guest. Discard it here rather than leaving a resume action that silently destroys data.
            await discardSuspendedSession(reason: "a cold boot replaced it")
        }
        if displayMode == .nativeCocoa {
            frontmostRunner()
        }
        if shouldSendInstallerBootKey {
            scheduleWindowsInstallerBootKeySend(monitorSocketURL: monitorSocketURL, qmpSocketURL: qmpSocketURL)
        }
        scheduleConsoleScreenshotCapture(monitorSocketURL: monitorSocketURL, imageURL: consoleScreenshotURL)
        return .running
    }

    private func forwardingAgentFromAFreePort(_ plan: QEMUWindowsBootPlan) throws -> QEMUWindowsBootPlan {
        guard let port = try agentHostPortChooser(plan) else {
            return plan
        }
        let moved = plan.forwardingGuestAgent(fromHostPort: port)
        if moved != plan {
            VeilLog.runtime.notice("The agent's usual host port is held by another account; forwarding it from port \(port, privacy: .public) for this start.")
        }
        return moved
    }

    /// The host port this start forwards to the agent, or nil for a plan that forwards none.
    ///
    /// Refused while this account already runs a Windows, on whatever port that one is reached: an account
    /// has one set of agent secrets, which a second Windows beside the first would replace.
    ///
    /// Otherwise the planned port (18444) unless it is taken. Taken by a QEMU of this account that is not
    /// such a Windows, the start is refused with that QEMU named. Taken by anything else (another account's
    /// Windows, which this account can neither see nor stop, or some other program), the start gets a free
    /// port, and the launch record says which so that connections follow; see ``GuestAgentEndpoint``.
    public static func chooseGuestAgentHostPort(for plan: QEMUWindowsBootPlan) throws -> Int? {
        try chooseGuestAgentHostPort(
            for: plan,
            windowsOfThisAccount: { windowsOfThisAccount() },
            isHostPortFree: LocalQEMUWindowsBootPlanFactory.isLoopbackPortFree,
            emulatorOfThisAccount: LocalListenerOwner.emulatorDescription(loopbackPort:),
            freeHostPort: freeLoopbackPort
        )
    }

    static func chooseGuestAgentHostPort(
        for plan: QEMUWindowsBootPlan,
        windowsOfThisAccount: () -> String?,
        isHostPortFree: (Int) -> Bool,
        emulatorOfThisAccount: (Int) -> String?,
        freeHostPort: () -> Int?
    ) throws -> Int? {
        guard let planned = QEMUWindowsBootPlanner.guestAgentHostPort(inArguments: plan.arguments) else {
            return nil
        }
        // Asked before the port and whatever the port: a Windows that started beside another account's is
        // not on the planned port, and that port can have been freed since.
        if let running = windowsOfThisAccount() {
            throw VMRuntimeError.windowsAlreadyRunning(holder: running)
        }
        if isHostPortFree(planned) {
            return planned
        }
        if let emulator = emulatorOfThisAccount(planned) {
            throw VMRuntimeError.hostPortBusy(port: planned, holder: emulator)
        }
        // Not one the plan forwards for something else: QEMU binds those only after this choice.
        let forwarded = QEMUWindowsBootPlanner.forwardedHostPorts(inArguments: plan.arguments)
        for _ in 0 ..< 8 {
            if let port = freeHostPort(), !forwarded.contains(port), isHostPortFree(port) {
                return port
            }
        }
        throw VMRuntimeError.hostPortBusy(port: planned, holder: nil)
    }

    /// The QEMU of a Windows this account already runs, named for a message, or nil when it runs none.
    static func windowsOfThisAccount() -> String? {
        windowsProcessOfThisAccount(
            commands: ownCommandLines,
            listens: LocalListenerOwner.listens(_:onLoopbackPort:)
        ).map(LocalListenerOwner.description(ofProcess:))
    }

    /// The first of this account's processes that is a QEMU started with a forward to the agent's port in
    /// Windows and that listens on the forwarded port.
    ///
    /// Told by what the process was started with and not by one port, which differs from start to start,
    /// and by the command line and not the process name: a QEMU run through UTM's launcher has the
    /// launcher's name. The listening socket tells the QEMU from a shell whose command only spells the
    /// same words out, such as the one `veil-vmctl` starts QEMU under. A QEMU that forwards nothing to the
    /// agent is not a Windows of Veil's.
    static func windowsProcessOfThisAccount(
        commands: () -> [(pid: Int32, command: String)],
        listens: (Int32, Int) -> Bool
    ) -> Int32? {
        for entry in commands() where LocalVMRuntimeService.isQEMUSystemEmulatorCommand(entry.command) {
            let words = entry.command.split(whereSeparator: \.isWhitespace).map(String.init)
            if let port = QEMUWindowsBootPlanner.guestAgentHostPort(inArguments: words), listens(entry.pid, port) {
                return entry.pid
            }
        }
        return nil
    }

    /// The processes this account runs, each with its command line as `ps` prints it. By the real user:
    /// `ps` can read every account's command lines, and another account's Windows is not this one's.
    static func ownCommandLines() -> [(pid: Int32, command: String)] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-x", "-U", String(getuid()), "-ww", "-o", "pid=,command="]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else {
            return []
        }
        // Drained before waiting so a long process list cannot fill the pipe and deadlock.
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return commandLines(inProcessList: output)
    }

    static func commandLines(inProcessList output: String) -> [(pid: Int32, command: String)] {
        output.split(separator: "\n").compactMap { line in
            let trimmed = line.drop(while: \.isWhitespace)
            guard let separator = trimmed.firstIndex(where: \.isWhitespace),
                  let pid = Int32(trimmed[..<separator]) else {
                return nil
            }
            return (pid, String(trimmed[separator...].drop(while: \.isWhitespace)))
        }
    }

    /// A port of 127.0.0.1 nothing listens on, as the system hands one out. Free when asked: another
    /// program can take it before QEMU does, and that start then fails with `hostPortBusy`.
    public static func freeLoopbackPort() -> Int? {
        let descriptor = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard descriptor >= 0 else {
            return nil
        }
        defer { close(descriptor) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr(QEMUWindowsSharedFolderTransport.hostForwardAddress)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            return nil
        }
        var assigned = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &assigned) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(descriptor, $0, &length)
            }
        }
        guard named == 0 else {
            return nil
        }
        let port = Int(UInt16(bigEndian: assigned.sin_port))
        return port > 0 ? port : nil
    }

    /// The secrets this boot hands Windows. A Windows started without them has an agent that any account on
    /// the Mac can drive, so the start stops when they cannot be stored.
    private func prepareAgentBoot() throws -> PendingGuestAgentBoot {
        do {
            return try GuestAgentAccessStore.prepareBoot(directory: agentAccessDirectory)
        } catch {
            VeilLog.runtime.error("Could not store the Windows agent secrets: \(String(describing: error))")
            throw VMRuntimeError.agentTokenUnavailable(String(describing: error))
        }
    }

    /// How long a fresh QEMU is watched for exiting at once. QEMU checks its arguments and opens the disk,
    /// firmware, and sockets before the guest runs, and quits within a few hundred milliseconds when one
    /// fails; reporting the machine as running then left the app waiting on a Windows that never started,
    /// with the reason only in a log file.
    static let earlyExitWindow: Duration = .milliseconds(800)

    /// Whether a process started by `processRunner` exited within `earlyExitWindow`. A process that never
    /// started (a test's runner) has no process id and is not watched.
    static func exitedAtLaunch(_ process: Process, window: Duration = earlyExitWindow) async -> Bool {
        guard process.processIdentifier > 0 else {
            return false
        }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: window)
        while clock.now < deadline {
            if !process.isRunning {
                return true
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return !process.isRunning
    }

    /// The last lines QEMU wrote, which name what it refused.
    static func launchFailureDetail(logURL: URL, maximumCharacters: Int = 600) -> String {
        guard let data = try? Data(contentsOf: logURL),
              let text = String(data: data, encoding: .utf8) else {
            return ""
        }
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let joined = lines.suffix(3).joined(separator: " ")
        return joined.count > maximumCharacters ? String(joined.suffix(maximumCharacters)) : joined
    }

    /// A port forward QEMU could not listen on.
    struct RefusedHostForward: Equatable {
        var isTCP: Bool
        /// As written in the rule; empty when the rule names none.
        var address: String
        var port: UInt16
    }

    /// The forward QEMU gave up on, from its output. QEMU 11 writes
    /// `Could not set up host forwarding rule 'tcp:127.0.0.1:18444-:18444'` and exits when the host side
    /// of a `hostfwd` rule cannot be bound, which is what a port in use looks like.
    static func refusedHostForward(inLaunchOutput text: String) -> RefusedHostForward? {
        let marker = "Could not set up host forwarding rule '"
        guard let start = text.range(of: marker, options: .backwards)?.upperBound,
              let end = text[start...].firstIndex(of: "'") else {
            return nil
        }
        // protocol:host address:host port-guest address:guest port
        let hostSide = text[start ..< end].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)[0]
        let parts = hostSide.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 3, let port = UInt16(parts[parts.count - 1]) else {
            return nil
        }
        let address = parts[1 ..< parts.count - 1].joined(separator: ":")
        return RefusedHostForward(
            isTCP: parts[0] == "tcp",
            address: address.trimmingCharacters(in: CharacterSet(charactersIn: "[]")),
            port: port
        )
    }

    /// Who holds the port of a refused forward, when a process of this account does.
    static func holder(of forward: RefusedHostForward) -> String? {
        guard forward.isTCP else {
            return nil
        }
        // A rule without an address binds every address; what is in the way of that listens on loopback
        // too, or on every address.
        let address = LocalListenerOwner.addressBytes(of: forward.address) ?? [127, 0, 0, 1]
        let reached = address.allSatisfy { $0 == 0 } ? [127, 0, 0, 1] : address
        return LocalListenerOwner.holderDescription(port: forward.port, reaching: reached)
    }

    /// Removes a saved memory-state stream and its record.
    ///
    /// Failures are logged rather than thrown: the caller has already started or is about to start a
    /// machine, and refusing to boot because a stale sidecar file could not be deleted would be worse
    /// than continuing. Logging keeps a leftover file diagnosable.
    private func discardSuspendedSession(reason: String) async {
        guard let record = try? await suspensionRecordStore.loadLatest() else {
            return
        }

        VeilLog.runtime.notice("Discarding the saved Windows session memory state because \(reason, privacy: .public).")
        do {
            if FileManager.default.fileExists(atPath: record.stateFilePath) {
                try FileManager.default.removeItem(atPath: record.stateFilePath)
            }
            try await suspensionRecordStore.clear()
        } catch {
            // Not `.public`: the description carries a path under the user's home directory.
            VeilLog.runtime.error("Failed to discard the saved Windows session memory state: \(String(describing: error))")
        }
    }

    public func stop() async throws -> VMRuntimeState {
        guard let process else {
            return .stopped
        }

        if process.isRunning {
            // Not waitUntilExit(): a QEMU that ignores SIGTERM would hold this actor forever.
            let outcome = await ProcessTermination.terminate(
                pid: process.processIdentifier,
                isRunning: { _ in process.isRunning }
            )
            if outcome != .exited {
                VeilLog.runtime.error("QEMU did not exit on SIGTERM; outcome: \(String(describing: outcome), privacy: .public)")
            }
        }

        self.process = nil
        if let monitorSocketURL {
            try? FileManager.default.removeItem(at: monitorSocketURL)
        }
        if let qmpSocketURL {
            try? FileManager.default.removeItem(at: qmpSocketURL)
        }
        self.monitorSocketURL = nil
        self.qmpSocketURL = nil
        return .stopped
    }

    /// Pauses Windows, streams its memory state to a local file, then exits QEMU.
    ///
    /// The launch record is the source of truth for the QMP socket rather than in-process state,
    /// because the VM is frequently started by the app and suspended from the CLI (or the reverse).
    public func suspend(profile: VMProfile) async throws -> VMRuntimeState {
        guard let virtualDiskPath = profile.virtualDiskPath,
              !virtualDiskPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw VMRuntimeError.bootPrerequisitesMissing
        }

        guard let launchRecord = try await launchRecordStore().loadLatest() else {
            throw VMSuspensionError.runtimeNotRunning
        }

        let isRunning = process?.isRunning == true
            || Self.runningProcess(attachedToVirtualDiskPath: virtualDiskPath) != nil
        guard isRunning else {
            throw VMSuspensionError.runtimeNotRunning
        }

        let plan = try planBuilder(profile)
        let record = try await suspensionController.suspend(
            launchRecord: launchRecord,
            planArguments: plan.arguments,
            virtualDiskPath: virtualDiskPath,
            stateFilePath: QEMUVMSuspensionController.defaultStateFilePath(virtualDiskPath: virtualDiskPath)
        )
        try await suspensionRecordStore.save(record)

        // QEMU exited as part of the suspend, so drop the in-process handles the same way stop()
        // does. Leaving them set would make runtimeState() report a live machine.
        if let process, process.isRunning {
            process.waitUntilExit()
        }
        self.process = nil
        if let monitorSocketURL {
            try? FileManager.default.removeItem(at: monitorSocketURL)
        }
        if let qmpSocketURL {
            try? FileManager.default.removeItem(at: qmpSocketURL)
        }
        self.monitorSocketURL = nil
        self.qmpSocketURL = nil
        return .suspended
    }

    /// Relaunches QEMU against the saved memory-state stream and unpauses the guest.
    ///
    /// The stream is single-use: once the guest runs again the raw disk moves past the state that
    /// stream describes, so loading it a second time would corrupt Windows. It is deleted only after
    /// the guest is confirmed running, and preserved on failure so the user can retry.
    public func resume(profile: VMProfile) async throws -> VMRuntimeState {
        guard let record = try await suspensionRecordStore.loadLatest() else {
            throw VMSuspensionError.noSuspendedState
        }

        guard FileManager.default.fileExists(atPath: record.stateFilePath) else {
            try? await suspensionRecordStore.clear()
            throw VMSuspensionError.suspendedStateFileMissing(record.stateFilePath)
        }

        if let runningProcess = Self.runningProcess(attachedToVirtualDiskPath: profile.virtualDiskPath) {
            throw VMRuntimeError.qemuAlreadyRunning(pid: runningProcess.pid)
        }

        let plan = try planBuilder(profile)
        let fingerprint = QEMUBootArgumentsFingerprint.value(for: plan.arguments)
        // Checked before equality: a superseded scheme is not a changed machine, and reporting it as
        // one would send the user looking for a configuration change that never happened.
        guard !QEMUBootArgumentsFingerprint.isFromSupersededScheme(record.machineFingerprint) else {
            throw VMSuspensionError.machineFingerprintSchemeSuperseded(stored: record.machineFingerprint)
        }

        guard fingerprint == record.machineFingerprint else {
            throw VMSuspensionError.machineConfigurationChanged(
                expected: record.machineFingerprint,
                actual: fingerprint
            )
        }

        let state = try await launch(profile: profile, incomingMemoryStatePath: record.stateFilePath)
        guard let qmpSocketPath = qmpSocketURL?.path else {
            throw VMSuspensionError.qmpUnavailable
        }

        do {
            try await suspensionController.resumeLoadedMachine(qmpSocketPath: qmpSocketPath)
        } catch {
            // The stream was not consumed successfully, so keep it and tear down the half-started
            // machine instead of leaving an unusable QEMU alongside a suspended record.
            _ = try? await stop()
            throw error
        }

        try? FileManager.default.removeItem(atPath: record.stateFilePath)
        try await suspensionRecordStore.clear()
        return state
    }

    /// The suspended session Veil can currently resume, or `nil` when there is none.
    ///
    /// A record whose state file has disappeared is reported as absent so status surfaces never
    /// offer a resume that cannot work.
    public func suspendedSession() async -> VMSuspensionRecord? {
        guard let record = try? await suspensionRecordStore.loadLatest(),
              FileManager.default.fileExists(atPath: record.stateFilePath) else {
            return nil
        }

        return record
    }

    private func launchRecordStore() -> JSONQEMULaunchRecordStore {
        JSONQEMULaunchRecordStore(
            directory: diagnosticsDirectory.appendingPathComponent("QEMU Launch", isDirectory: true)
        )
    }

    public func showConsoleIfRunning() -> Bool {
        guard displayMode == .nativeCocoa, process?.isRunning == true else {
            return false
        }

        frontmostRunner()
        return true
    }

    public func installGuestAgentFromAttachedMedia() async throws -> QEMUKeySendRecord {
        try await sendAttachedMediaCommand(
            startButtonTapNormalizedX: QEMUGuestAgentInstallKeySequence.startButtonTapNormalizedX,
            startButtonTapNormalizedY: QEMUGuestAgentInstallKeySequence.startButtonTapNormalizedY,
            steps: QEMUGuestAgentInstallKeySequence.steps,
            stepsAfterRunOpened: QEMUGuestAgentInstallKeySequence.stepsAfterRunOpened
        )
    }

    public func updateGuestToolsFromRemovableMedia() async throws -> QEMUKeySendRecord {
        try await sendAttachedMediaCommand(
            startButtonTapNormalizedX: QEMUGuestToolsUpdateKeySequence.startButtonTapNormalizedX,
            startButtonTapNormalizedY: QEMUGuestToolsUpdateKeySequence.startButtonTapNormalizedY,
            steps: QEMUGuestToolsUpdateKeySequence.steps,
            stepsAfterRunOpened: QEMUGuestToolsUpdateKeySequence.stepsAfterRunOpened
        )
    }

    public func prepareSparsePackageFromAttachedMedia() async throws -> QEMUKeySendRecord {
        try await sendAttachedMediaCommand(
            startButtonTapNormalizedX: QEMUSparsePackagePreparationKeySequence.startButtonTapNormalizedX,
            startButtonTapNormalizedY: QEMUSparsePackagePreparationKeySequence.startButtonTapNormalizedY,
            steps: QEMUSparsePackagePreparationKeySequence.steps,
            stepsAfterRunOpened: QEMUSparsePackagePreparationKeySequence.stepsAfterRunOpened
        )
    }

    private func sendAttachedMediaCommand(
        startButtonTapNormalizedX: Double,
        startButtonTapNormalizedY: Double,
        steps: @autoclosure () throws -> [QEMUKeySequenceStep],
        stepsAfterRunOpened: @autoclosure () throws -> [QEMUKeySequenceStep]
    ) async throws -> QEMUKeySendRecord {
        let launchRecordStore = JSONQEMULaunchRecordStore(
            directory: diagnosticsDirectory.appendingPathComponent("QEMU Launch", isDirectory: true)
        )
        let commandSteps: [QEMUKeySequenceStep]
        do {
            let pointerSender = QEMUPointerEventSender(launchRecordStore: launchRecordStore)
            _ = try await pointerSender.sendTap(
                normalizedX: startButtonTapNormalizedX,
                normalizedY: startButtonTapNormalizedY
            )
            try? await Task.sleep(nanoseconds: 800_000_000)
            commandSteps = try Self.runDialogCommandSteps(typing: stepsAfterRunOpened())
        } catch {
            commandSteps = try steps()
        }

        let sender = QEMUKeySequenceSender(
            launchRecordStore: launchRecordStore
        )
        return try await sender.send(steps: commandSteps)
    }

    /// `stepsAfterRunOpened` stops at the typed command so `veil-vmctl` can check the screen before it
    /// clicks OK. Nothing checks it here, so Return runs it; without it the command sat in the Run box.
    static func runDialogCommandSteps(typing steps: [QEMUKeySequenceStep]) -> [QEMUKeySequenceStep] {
        steps + [QEMUKeySequenceStep(key: "ret", delayAfterSend: 1.0)]
    }

    public static func makePlan(for profile: VMProfile) throws -> QEMUWindowsBootPlan {
        try LocalQEMUWindowsBootPlanFactory.makePlan(
            for: profile,
            architecture: hostArchitecture(),
            minimumOSSupported: true
        )
    }

    private func qemuLaunchDirectory() throws -> URL {
        let directory = diagnosticsDirectory.appendingPathComponent("QEMU Launch", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func writeLaunchRecord(
        process: Process,
        plan: QEMUWindowsBootPlan,
        arguments: [String],
        processLogURL: URL,
        monitorSocketURL: URL,
        qmpSocketURL: URL,
        vncSocketURL: URL?,
        consoleScreenshotURL: URL,
        directory: URL,
        stamp: String
    ) throws {
        let pid = process.processIdentifier > 0 ? process.processIdentifier : nil
        let record = QEMULaunchRecord(
            pid: pid,
            executablePath: plan.executablePath,
            arguments: arguments,
            displayMode: displayMode,
            processLogPath: processLogURL.path,
            monitorSocketPath: monitorSocketURL.path,
            qmpSocketPath: qmpSocketURL.path,
            vncSocketPath: vncSocketURL?.path,
            consoleScreenshotPath: consoleScreenshotURL.path,
            startedAt: Date()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(record)
        try data.write(to: directory.appendingPathComponent("qemu-launch-\(stamp).json"), options: .atomic)
        try data.write(to: directory.appendingPathComponent(JSONQEMULaunchRecordStore.latestFileName), options: .atomic)
        GuestAgentEndpoint.launchRecordChanged()
    }

    private static func timestamp() -> String {
        ISO8601DateFormatter()
            .string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
    }

    /// The selected library machine's diagnostics folder: `Diagnostics/` for the original machine.
    public static func defaultDiagnosticsDirectory() -> URL {
        let library = VMLibrary()
        return library.diagnosticsDirectory(for: library.activeMachineID())
    }

    public static func bringQEMUToFrontIfAllowed() {
        guard ProcessInfo.processInfo.environment["VEIL_ALLOW_SYSTEM_EVENTS_FRONTMOST"] == "1" else {
            return
        }

        Thread.sleep(forTimeInterval: 0.5)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-e",
            "tell application \"System Events\" to set frontmost of process \"qemu-system-aarch64\" to true"
        ]
        process.standardOutput = nil
        process.standardError = nil
        try? process.run()
    }

    public static func runningProcess(attachedToVirtualDiskPath virtualDiskPath: String?) -> QEMURunningProcess? {
        guard let virtualDiskPath = normalizedNonEmptyPath(virtualDiskPath) else {
            return nil
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            "/bin/ps axww -o pid=,command= | /usr/bin/grep -E 'qemu-system-aarch64|qemu-aarch64-softmmu' || true"
        ]
        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        // Drain before waiting: the ps|grep pipeline can exceed the 16 KB pipe
        // buffer, and a blocked writer would deadlock waitUntilExit forever.
        let output = String(
            decoding: outputPipe.fileHandleForReading.readDataToEndOfFile(),
            as: UTF8.self
        )
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            return nil
        }

        return runningProcess(
            attachedToVirtualDiskPath: virtualDiskPath,
            processListOutput: output
        )
    }

    static func runningProcess(
        attachedToVirtualDiskPath virtualDiskPath: String?,
        processListOutput: String
    ) -> QEMURunningProcess? {
        guard let virtualDiskPath = normalizedNonEmptyPath(virtualDiskPath) else {
            return nil
        }

        var fallbackProcess: QEMURunningProcess?
        for line in processListOutput.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let separator = trimmedLine.firstIndex(where: { $0 == " " || $0 == "\t" }) else {
                continue
            }
            let pidText = trimmedLine[..<separator].trimmingCharacters(in: .whitespacesAndNewlines)
            let commandLine = String(trimmedLine[separator...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let pid = Int32(pidText),
                  commandLine.contains("qemu-system-aarch64") || commandLine.contains("qemu-aarch64-softmmu"),
                  commandLine.contains(virtualDiskPath) else {
                continue
            }

            let process = QEMURunningProcess(
                pid: pid,
                commandLine: commandLine,
                monitorSocketPath: socketPath(after: "-monitor", in: commandLine),
                qmpSocketPath: socketPath(after: "-qmp", in: commandLine)
            )

            // Managed UTM builds expose the real QEMU as qemu-aarch64-softmmu while the shell
            // supervisor's command line also contains Veil's qemu-system-aarch64 script path. Prefer
            // the real backend PID so stop/status operations never target the supervisor by accident.
            if commandLine.contains("qemu-aarch64-softmmu") {
                return process
            }
            fallbackProcess = process
        }

        return fallbackProcess
    }

    private static func normalizedNonEmptyPath(_ path: String?) -> String? {
        guard let path = path?.trimmingCharacters(in: .whitespacesAndNewlines),
              !path.isEmpty else {
            return nil
        }

        return path
    }

    private static func socketPath(after flag: String, in commandLine: String) -> String? {
        let parts = commandLine.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let flagIndex = parts.firstIndex(of: flag),
              parts.indices.contains(flagIndex + 1) else {
            return nil
        }

        let endpoint = parts[flagIndex + 1]
        guard endpoint.hasPrefix("unix:") else {
            return nil
        }

        let withoutScheme = endpoint.dropFirst("unix:".count)
        return String(withoutScheme.split(separator: ",", maxSplits: 1).first ?? "")
    }

    /// Stops the TPM emulator started for `plan` when QEMU did not take it over.
    ///
    /// swtpm runs with `terminate`, so it exits when QEMU closes the control connection, but only once QEMU
    /// has connected. A start that failed before that (QEMU missing, a bad argument, a port it could not
    /// bind) left a swtpm running until logout, one more for every failed start. The pid file names the
    /// one this start made; it is stopped only while its command line still names this state directory, so
    /// a reused process ID is never signalled, and never while a running QEMU has its socket on its
    /// command line, so a Windows that is up keeps its TPM.
    @discardableResult
    public static func stopUnclaimedTPMEmulator(plan: QEMUWindowsBootPlan) -> Bool {
        stopUnclaimedTPMEmulator(stateDirectoryPath: plan.tpmStateDirectoryPath)
    }

    @discardableResult
    public static func stopUnclaimedTPMEmulator(
        stateDirectoryPath: String?,
        commandLine: (Int32) -> String? = LocalVMRuntimeService.processCommandLine,
        runningCommandLines: () -> String = QEMUVMRuntimeBooter.runningCommandLines,
        terminate: (Int32) -> Void = { _ = ProcessTermination.terminateAndWait(pid: $0, grace: 2) }
    ) -> Bool {
        guard let tpmStateDirectoryPath = stateDirectoryPath, !tpmStateDirectoryPath.isEmpty else {
            return false
        }
        let directory = URL(fileURLWithPath: tpmStateDirectoryPath)
        let pidURL = directory.appendingPathComponent("swtpm.pid")
        let socketPath = directory.appendingPathComponent("swtpm.sock").path
        let claimed = runningCommandLines().split(separator: "\n").contains {
            $0.contains("qemu-system-") && $0.contains(socketPath)
        }
        guard !claimed else {
            return false
        }
        guard let text = try? String(contentsOf: pidURL, encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1,
              let command = commandLine(pid),
              command.contains("swtpm"), command.contains("dir=\(tpmStateDirectoryPath)") else {
            return false
        }
        terminate(pid)
        try? FileManager.default.removeItem(at: pidURL)
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("swtpm.sock"))
        return true
    }

    /// Every running process's command line, one per line.
    public static func runningCommandLines() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["axww", "-o", "command="]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else {
            return ""
        }
        // Drained before waiting so a long process list cannot fill the pipe and deadlock.
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return output
    }

    public static func startTPMEmulatorIfNeeded(plan: QEMUWindowsBootPlan) throws {
        guard let tpmEmulatorPath = plan.tpmEmulatorPath,
              let tpmStateDirectoryPath = plan.tpmStateDirectoryPath else {
            return
        }

        let fileManager = FileManager.default
        try fileManager.createDirectory(atPath: tpmStateDirectoryPath, withIntermediateDirectories: true)
        let socketURL = URL(fileURLWithPath: tpmStateDirectoryPath)
            .appendingPathComponent("swtpm.sock")
        let pidURL = URL(fileURLWithPath: tpmStateDirectoryPath)
            .appendingPathComponent("swtpm.pid")
        try? fileManager.removeItem(at: socketURL)
        try? fileManager.removeItem(at: pidURL)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: tpmEmulatorPath)
        process.arguments = [
            "socket",
            "--tpm2",
            "--tpmstate", "dir=\(tpmStateDirectoryPath)",
            "--ctrl", "type=unixio,path=\(socketURL.path),terminate",
            "--pid", "file=\(pidURL.path)",
            "--daemon"
        ]
        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            throw VMRuntimeError.qemuNotReady("swtpm exited with code \(process.terminationStatus).")
        }
    }

    @discardableResult
    public static func sendWindowsInstallerBootKey(monitorSocketURL: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: monitorSocketURL.path) else {
            return false
        }

        return QMPSocketExchange.sendHMP(socketPath: monitorSocketURL.path, lines: ["sendkey spc"]) == 0
    }

    public static func captureConsoleScreenshot(monitorSocketURL: URL, imageURL: URL) {
        guard FileManager.default.fileExists(atPath: monitorSocketURL.path) else {
            return
        }

        let rawImageURL = rawConsoleScreenshotURL(for: imageURL)
        // The monitor prints its next prompt only after screendump has written the file.
        _ = QMPSocketExchange.sendHMP(
            socketPath: monitorSocketURL.path,
            lines: [#"screendump "\#(rawImageURL.path)""#],
            idleTimeout: 5
        )

        guard imageURL.pathExtension.lowercased() == "png",
              FileManager.default.fileExists(atPath: rawImageURL.path) else {
            return
        }

        convertConsoleScreenshotToPNG(rawImageURL: rawImageURL, pngURL: imageURL)
    }

    private static func rawConsoleScreenshotURL(for imageURL: URL) -> URL {
        guard imageURL.pathExtension.lowercased() == "png" else {
            return imageURL
        }

        return imageURL
            .deletingPathExtension()
            .appendingPathExtension("ppm")
    }

    private static func convertConsoleScreenshotToPNG(rawImageURL: URL, pngURL: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
        process.arguments = [
            "-s", "format", "png",
            rawImageURL.path,
            "--out", pngURL.path
        ]
        process.standardOutput = nil
        process.standardError = nil
        try? process.run()
        process.waitUntilExit()

        if process.terminationStatus == 0,
           FileManager.default.fileExists(atPath: pngURL.path) {
            try? FileManager.default.removeItem(at: rawImageURL)
        }
    }

    private func scheduleWindowsInstallerBootKeySend(monitorSocketURL: URL, qmpSocketURL: URL) {
        let bootKeySender = self.bootKeySender
        let qmpControl = self.qmpControl
        Task.detached {
            for _ in 0..<QEMUWindowsBootPromptAutomation.defaultSendCount {
                try? await Task.sleep(for: .seconds(1))
                if let reply = try? await qmpControl.run(.humanMonitor("info blockstats"), socketPath: qmpSocketURL.path, idleTimeoutSeconds: 1),
                   let blockstats = reply.textReturn,
                   QEMUWindowsBootPromptAutomation.installerBootHasStarted(blockstats: blockstats) {
                    return
                }
                _ = bootKeySender(monitorSocketURL)
            }
        }
    }

    private func scheduleConsoleScreenshotCapture(monitorSocketURL: URL, imageURL: URL) {
        let consoleScreenshotCapturer = self.consoleScreenshotCapturer
        Task.detached {
            for _ in 0..<6 {
                try? await Task.sleep(for: .seconds(5))
                consoleScreenshotCapturer(monitorSocketURL, imageURL)
                if FileManager.default.fileExists(atPath: imageURL.path) {
                    break
                }
            }
        }
    }

    private static func monitorSocketURL() -> URL {
        URL(fileURLWithPath: "/tmp")
            .appendingPathComponent("vq-\(UUID().uuidString.prefix(8)).sock")
    }

    private static func qmpSocketURL() -> URL {
        URL(fileURLWithPath: "/tmp")
            .appendingPathComponent("vq-\(UUID().uuidString.prefix(8)).qmp.sock")
    }

    static func vncSocketURL() -> URL {
        URL(fileURLWithPath: "/tmp")
            .appendingPathComponent("vq-\(UUID().uuidString.prefix(8)).vnc.sock")
    }

    /// QEMU creates its sockets with the process umask, which can leave them open to other accounts.
    /// Connecting to a Unix socket needs write permission on it, so owner-only read and write keeps every
    /// other account out. QEMU has created them by the time the early-exit watch ends.
    static func restrictToOwner(_ sockets: [URL]) {
        for socket in sockets where FileManager.default.fileExists(atPath: socket.path) {
            if chmod(socket.path, 0o600) != 0 {
                VeilLog.runtime.error("Could not restrict a QEMU socket to this user: \(String(cString: strerror(errno)), privacy: .public)")
            }
        }
    }

    public static func allocateLoopbackVNCPort() -> Int? {
        for port in 5_900...5_999 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            process.arguments = ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN"]
            process.standardOutput = nil
            process.standardError = nil

            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    return port
                }
            } catch {
                return port
            }
        }

        return nil
    }

    private static func hostArchitecture() -> String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }
}
