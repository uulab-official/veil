import Foundation

public protocol VMRuntimeService: Sendable {
    func loadSnapshot() async throws -> VMRuntimeSnapshot
    func prepareDefaultVM() async throws -> VMRuntimeSnapshot
    func createDefaultProfile() async throws -> VMRuntimeSnapshot
    func createDefaultVirtualDisk() async throws -> VMRuntimeSnapshot
    func updateProfilePaths(installerMediaPath: String?, driverMediaPath: String?, virtualDiskPath: String?) async throws -> VMRuntimeSnapshot
    func markWindowsInstalled() async throws -> VMRuntimeSnapshot
    func restartWindowsInstallation() async throws -> VMRuntimeSnapshot
    func updateWindowsAccountName(_ name: String?) async throws -> VMRuntimeSnapshot
    func updateHardware(cpuCount: Int, memoryMB: Int) async throws -> VMRuntimeSnapshot
    func updateStartupBehavior(autoStart: Bool, suspendOnQuit: Bool) async throws -> VMRuntimeSnapshot
    func updateCommandKeyMapping(_ mapping: VMCommandKeyMapping) async throws -> VMRuntimeSnapshot
    func updatePortForwards(_ rules: [VMPortForwardRule]) async throws -> VMRuntimeSnapshot
    func updateGraphicsAcceleration(_ value: VMGraphicsAcceleration, restoringBackup: Bool) async throws -> VMRuntimeSnapshot
    func removableMediaStatus() async -> VMRemovableMediaStatus
    func insertRemovableMedia(path: String) async throws -> VMRemovableMediaStatus
    func ejectRemovableMedia() async throws -> VMRemovableMediaStatus
    /// Puts a disc with the tools this Veil ships into the running Windows' removable drive.
    func insertGuestToolsUpdateMedia() async throws -> VMRemovableMediaStatus
    func insertGPUDriverMedia() async throws -> VMRemovableMediaStatus
    /// Passes a desktop size to the virtio-gpu device of a Windows running on the GPU runtime, so its
    /// driver lists the size; false when Windows is not on that runtime or QEMU did not take it.
    func forwardDisplaySizeToGPU(width: Int, height: Int) async -> Bool
    /// Presses the running VM's ACPI power button.
    func pressPowerButton() async throws
    func markGuestAgentConnected(agentVersion: String) async throws -> VMRuntimeSnapshot
    /// Stores the agent's `capabilities.virtioGpuDisplay` report for the next cold start.
    func recordVirtioGPUDriverInstalled(_ installed: Bool) async throws
    func start() async throws -> VMRuntimeSnapshot
    func stop() async throws -> VMRuntimeSnapshot
    func suspend() async throws -> VMRuntimeSnapshot
    func resume() async throws -> VMRuntimeSnapshot
    func suspendedSession() async -> VMSuspensionRecord?
    func sendConsolePointerTap(normalizedX: Double, normalizedY: Double) async throws -> QEMUPointerTapRecord
    func sendConsoleKey(_ key: String) async throws -> QEMUKeySendRecord
    /// Moves QEMU's USB tablet without pressing buttons; see `QEMUTabletPositionSync`.
    func syncGuestTabletPosition(_ position: GuestPointerPosition) async
    func exportDiagnostics(to directory: URL) async throws -> URL
    /// The Mac's USB devices and which of them the running Windows has.
    func usbPassthroughSnapshot() async -> USBPassthroughSnapshot
    func attachUSBDevice(_ device: MacUSBDevice) async throws -> USBPassthroughSnapshot
    func detachUSBDevice(id: String) async throws -> USBPassthroughSnapshot
}

/// Defaults so a runtime service that predates session persistence -- including test doubles -- keeps
/// compiling and reports the honest answer instead of pretending to suspend.
public extension VMRuntimeService {
    func suspend() async throws -> VMRuntimeSnapshot {
        throw VMRuntimeError.suspendNotSupported
    }

    func resume() async throws -> VMRuntimeSnapshot {
        throw VMRuntimeError.suspendNotSupported
    }

    func suspendedSession() async -> VMSuspensionRecord? {
        nil
    }

    func recordVirtioGPUDriverInstalled(_ installed: Bool) async throws {}

    func syncGuestTabletPosition(_ position: GuestPointerPosition) async {}

    func restartWindowsInstallation() async throws -> VMRuntimeSnapshot {
        throw VMRuntimeError.bootNotImplemented
    }

    func updateWindowsAccountName(_ name: String?) async throws -> VMRuntimeSnapshot {
        try await loadSnapshot()
    }

    func updateHardware(cpuCount: Int, memoryMB: Int) async throws -> VMRuntimeSnapshot {
        throw VMRuntimeError.bootNotImplemented
    }

    func updateStartupBehavior(autoStart: Bool, suspendOnQuit: Bool) async throws -> VMRuntimeSnapshot {
        throw VMRuntimeError.bootNotImplemented
    }

    func updateCommandKeyMapping(_ mapping: VMCommandKeyMapping) async throws -> VMRuntimeSnapshot {
        throw VMRuntimeError.bootNotImplemented
    }

    func updatePortForwards(_ rules: [VMPortForwardRule]) async throws -> VMRuntimeSnapshot {
        throw VMRuntimeError.bootNotImplemented
    }

    func updateGraphicsAcceleration(_ value: VMGraphicsAcceleration, restoringBackup: Bool) async throws -> VMRuntimeSnapshot {
        throw VMRuntimeError.bootNotImplemented
    }

    func removableMediaStatus() async -> VMRemovableMediaStatus {
        .unavailable(.notRunning)
    }

    func insertRemovableMedia(path: String) async throws -> VMRemovableMediaStatus {
        throw VMRemovableMediaError.notRunning
    }

    func ejectRemovableMedia() async throws -> VMRemovableMediaStatus {
        throw VMRemovableMediaError.notRunning
    }

    func insertGuestToolsUpdateMedia() async throws -> VMRemovableMediaStatus {
        throw VMRemovableMediaError.notRunning
    }

    func insertGPUDriverMedia() async throws -> VMRemovableMediaStatus {
        throw VMRemovableMediaError.notRunning
    }

    func forwardDisplaySizeToGPU(width: Int, height: Int) async -> Bool {
        false
    }

    func pressPowerButton() async throws {
        throw VMRemovableMediaError.notRunning
    }

    func usbPassthroughSnapshot() async -> USBPassthroughSnapshot {
        USBPassthroughSnapshot(isVMRunning: false, macDevices: [])
    }

    func attachUSBDevice(_ device: MacUSBDevice) async throws -> USBPassthroughSnapshot {
        throw USBPassthroughError.vmNotRunning
    }

    func detachUSBDevice(id: String) async throws -> USBPassthroughSnapshot {
        throw USBPassthroughError.vmNotRunning
    }
}

public protocol VMRuntimeBooting: Sendable {
    func runtimeState() async -> VMRuntimeState?
    func start(profile: VMProfile) async throws -> VMRuntimeState
    func stop() async throws -> VMRuntimeState
    /// Attempts a reversible control-path recovery without restarting a live guest.
    func recoverStalledRuntime() async -> QEMURuntimeRecoveryResult
    /// Pauses the guest and persists its memory state so a later `resume` continues the same Windows
    /// session instead of rebooting it.
    func suspend(profile: VMProfile) async throws -> VMRuntimeState
    func resume(profile: VMProfile) async throws -> VMRuntimeState
}

/// Providers that cannot persist a guest session keep the honest default: a clear "not supported"
/// error instead of silently falling back to stop/start, which would lose the user's open apps.
public extension VMRuntimeBooting {
    func recoverStalledRuntime() async -> QEMURuntimeRecoveryResult {
        .unsupported
    }

    func suspend(profile: VMProfile) async throws -> VMRuntimeState {
        throw VMRuntimeError.suspendNotSupported
    }

    func resume(profile: VMProfile) async throws -> VMRuntimeState {
        throw VMRuntimeError.suspendNotSupported
    }
}

public struct UnavailableVMRuntimeBooter: VMRuntimeBooting {
    public init() {}

    public func runtimeState() async -> VMRuntimeState? {
        nil
    }

    public func start(profile: VMProfile) async throws -> VMRuntimeState {
        throw VMRuntimeError.bootNotImplemented
    }

    public func stop() async throws -> VMRuntimeState {
        .stopped
    }
}

public enum VMRuntimeState: String, Codable, Equatable, Sendable {
    case unsupported
    case notConfigured
    case stopped
    case starting
    case running
    case suspended
    case failed
}

public enum VMRuntimeProviderKind: String, Codable, Equatable, Sendable {
    case appleVirtualization
    case qemuHypervisor
}

public enum VMRuntimeProviderStatus: String, Codable, Equatable, Sendable {
    case active
    case planned
    case unavailable
}

public struct VMRuntimeProviderSummary: Codable, Equatable, Sendable {
    public var kind: VMRuntimeProviderKind
    public var displayName: String
    public var mode: String
    public var acceleration: String
    public var isServerBacked: Bool
    public var status: VMRuntimeProviderStatus
    public var detail: String
    public var executablePath: String?
    public var executableVersion: String?

    public init(
        kind: VMRuntimeProviderKind,
        displayName: String,
        mode: String,
        acceleration: String,
        isServerBacked: Bool,
        status: VMRuntimeProviderStatus,
        detail: String,
        executablePath: String? = nil,
        executableVersion: String? = nil
    ) {
        self.kind = kind
        self.displayName = displayName
        self.mode = mode
        self.acceleration = acceleration
        self.isServerBacked = isServerBacked
        self.status = status
        self.detail = detail
        self.executablePath = executablePath
        self.executableVersion = executableVersion
    }
}

public enum VMRuntimeError: Error, LocalizedError, Equatable, Sendable {
    case capabilityProbeFailed
    case bootNotImplemented
    case bootPrerequisitesMissing
    case automaticInstallMediaCreationFailed(String)
    case qemuNotReady(String)
    case qemuDisplayPortUnavailable
    case qemuAlreadyRunning(pid: Int32)
    /// Another QEMU or a Veil disk task (convert, grow, offline snapshot) owns the disk; see `VMDiskRunLock`.
    case virtualDiskBusy
    /// The agent secrets of the boot could not be stored; see `GuestAgentAccessStore`.
    case agentTokenUnavailable(String)
    /// QEMU exited within moments of starting: it refused an argument, could not open a file, or found
    /// the disk in use. `detail` is the end of its output.
    case qemuExitedAtLaunch(status: Int32, detail: String)
    /// QEMU could not listen on a port it forwards into Windows: something else on the Mac holds it.
    /// `holder` names the process when it is this account's; another account's cannot be seen.
    case hostPortBusy(port: Int, holder: String?)
    /// This Mac account already runs a Windows, whose QEMU `holder` names. An account keeps one set of
    /// agent secrets, and a second Windows beside the first would replace the ones the first was given.
    case windowsAlreadyRunning(holder: String)
    case resourceMutationRequiresStoppedRuntime
    case suspendNotSupported
    case restartInstallationRequiresUninstalledWindows
    /// The running Windows' disk file was deleted on the Mac. Ending QEMU now would lose Windows; see
    /// `HostDiskFileGuard`.
    case systemDiskFileDeleted
    /// GPU acceleration was asked for, but this copy of Veil has no GPU runtime.
    case gpuRuntimeMissing

    public var errorDescription: String? {
        switch self {
        case .capabilityProbeFailed:
            "Unable to inspect VM runtime capabilities."
        case .bootNotImplemented:
            "VM boot is not implemented yet."
        case .bootPrerequisitesMissing:
            "Windows setup media is required before installation; after Windows is installed, the system disk, shared folder, and preflight checks must be ready before starting."
        case let .automaticInstallMediaCreationFailed(message):
            "Unable to create automatic Windows install media: \(message)"
        case let .qemuNotReady(message):
            "QEMU/HVF is not ready: \(message)"
        case .qemuDisplayPortUnavailable:
            "No loopback VNC display port is available. Close stale QEMU/VNC listeners and try again."
        case let .qemuAlreadyRunning(pid):
            "QEMU is already running as PID \(pid) with the configured Windows disk attached. Shut down that VM before starting another one."
        case .virtualDiskBusy:
            "The Windows disk is in use by another Windows session or a disk task such as a conversion or snapshot. Wait until it finishes, then start Windows again."
        case let .agentTokenUnavailable(detail):
            "Veil could not store the key that keeps other Mac accounts off the Windows agent, so Windows was not started. Check that Veil can write to its Application Support folder. (\(detail))"
        case let .qemuExitedAtLaunch(status, detail):
            detail.isEmpty
                ? "QEMU stopped right after starting (exit status \(status))."
                : "QEMU stopped right after starting (exit status \(status)): \(detail)"
        case let .hostPortBusy(port, holder):
            if let holder {
                "Windows could not start because port \(port) on this Mac is in use by \(holder). Quit it, then start Windows again."
            } else {
                "Windows could not start because port \(port) on this Mac is in use by another account or by macOS. It has to be freed there before Windows can start."
            }
        case let .windowsAlreadyRunning(holder):
            "This Mac account is already running a Windows (\(holder)). Shut that Windows down, then start this one."
        case .resourceMutationRequiresStoppedRuntime:
            "Stop Windows before changing VM resources. Running, starting, or suspended sessions keep their disk and installer attachments locked."
        case .suspendNotSupported:
            "The active local VM runtime provider cannot suspend a Windows session yet. Stop the VM instead."
        case .restartInstallationRequiresUninstalledWindows:
            "Windows is already installed on this disk, so Veil won't erase it to restart the installation."
        case .gpuRuntimeMissing:
            "This copy of Veil does not include the GPU runtime, so Windows cannot draw on the Mac's GPU."
        case .systemDiskFileDeleted:
            "The Windows disk file was deleted from your Mac while Windows runs. Windows keeps running until Veil has put the disk back, because turning it off now would erase it."
        }
    }
}
