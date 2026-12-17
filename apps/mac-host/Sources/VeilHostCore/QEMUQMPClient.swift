import Foundation

/// Result of one local helper-process invocation, including captured stdout.
///
/// Modeled as a struct rather than a tuple so the injected runner closure stays `Sendable` under
/// strict concurrency. `terminationStatus` is `nil` when the process could not be launched at all,
/// which is a different failure from "launched and exited non-zero".
public struct QEMUProcessOutcome: Equatable, Sendable {
    public var terminationStatus: Int32?
    public var standardOutput: String

    public init(terminationStatus: Int32?, standardOutput: String) {
        self.terminationStatus = terminationStatus
        self.standardOutput = standardOutput
    }
}

/// One QEMU Machine Protocol command.
///
/// Veil deliberately models only the commands the Windows App Runtime needs -- runtime state,
/// pause/resume, memory-state save, removable disc change, the HMP bridge used for internal disk
/// snapshots, USB device attach/detach, and memory balloon sizing -- instead of exposing a general
/// QEMU control surface.
/// Adding a case here is a protocol-boundary decision, not a convenience.
public enum QEMUQMPCommand: Equatable, Sendable {
    /// Required handshake before any other command on a freshly opened QMP connection.
    case capabilities
    case queryStatus
    /// Pauses guest vCPUs. The QEMU process keeps running and RAM stays resident.
    case stop
    /// Resumes paused guest vCPUs.
    case cont
    /// Streams RAM plus device state to a local file through QEMU's migration machinery. This is
    /// how Veil persists a suspended VM without requiring a qcow2 disk: only guest memory and
    /// device state move to the file, the raw system disk is untouched.
    case saveMemoryState(filePath: String)
    case queryMigrate
    /// Abandons a memory-state save that failed or ran out of time, so the guest can run again.
    case cancelMemoryStateSave
    /// Escape hatch for monitor-only features that have no stable QMP equivalent, notably the
    /// `savevm`/`loadvm`/`delvm`/`info snapshots` internal-snapshot family.
    case humanMonitor(String)
    /// Internal snapshot jobs limited to the system disk's format node. HMP `savevm` snapshots every
    /// writable drive and refuses the raw UEFI variable store ("pflash1 ... does not support
    /// snapshots"), so Veil names the one qcow2 node instead. Guest memory goes to the same node.
    case snapshotSave(jobID: String, tag: String, node: String)
    case snapshotLoad(jobID: String, tag: String, node: String)
    case snapshotDelete(jobID: String, tag: String, node: String)
    /// Progress of the snapshot jobs above; they report errors only here, not in their own reply.
    case queryJobs
    /// Removes a concluded job so its id can be reused.
    case jobDismiss(jobID: String)
    /// Puts a read-only raw disc image in a removable drive, opening a guest-locked tray first.
    case changeRemovableMedium(deviceID: String, filePath: String)
    /// Takes the disc out of a removable drive even when the guest has locked the tray.
    case ejectRemovableMedium(deviceID: String)
    /// Hands one Mac USB device to the guest through QEMU's libusb-backed `usb-host`. Bus and address
    /// pick the exact device; vendor and product are matched too, so a reused address cannot hand a
    /// different device to Windows.
    case addUSBHostDevice(id: String, bus: String, hostBus: Int, hostAddress: Int, vendorId: Int, productId: Int)
    /// Removes a device Veil added at runtime. Only ever sent for ids Veil created.
    case deleteDevice(id: String)
    /// Whether a `usb-host` device actually claimed its Mac device. `device_add` succeeds even when it
    /// did not, so this is the only reliable answer.
    case queryUSBDeviceAttached(id: String)
    /// Presses the VM's ACPI power button. Windows decides whether to shut down.
    case systemPowerdown
    /// Asks the guest's balloon driver to resize the guest to this many bytes (`QEMUMemoryBalloon`).
    case setBalloonTarget(bytes: Int64)
    /// The guest's current size through the balloon, in bytes.
    case queryBalloon
    /// The memory statistics the balloon driver last reported (`guest-stats`).
    case queryBalloonStatistics(deviceID: String)
    /// Every drive, with the file each one reads and the bytes that file has allocated (`query-block`).
    case queryBlock
    /// Copies a drive into a new image at `targetPath`, created in `format`, while the guest keeps running.
    /// Once the job is ready, `jobComplete` switches the drive to the copy. Throttled to `bytesPerSecond`.
    case driveMirror(jobID: String, device: String, targetPath: String, format: String, bytesPerSecond: Int64)
    /// Finishes a job that waits for it, such as a ready mirror (which then switches the drive over).
    case jobComplete(jobID: String)
    case quit

    public var executeName: String {
        switch self {
        case .capabilities:
            "qmp_capabilities"
        case .queryStatus:
            "query-status"
        case .stop:
            "stop"
        case .cont:
            "cont"
        case .saveMemoryState:
            "migrate"
        case .queryMigrate:
            "query-migrate"
        case .cancelMemoryStateSave:
            "migrate_cancel"
        case .humanMonitor:
            "human-monitor-command"
        case .snapshotSave:
            "snapshot-save"
        case .snapshotLoad:
            "snapshot-load"
        case .snapshotDelete:
            "snapshot-delete"
        case .queryJobs:
            "query-jobs"
        case .jobDismiss:
            "job-dismiss"
        case .changeRemovableMedium:
            "blockdev-change-medium"
        case .ejectRemovableMedium:
            "eject"
        case .addUSBHostDevice:
            "device_add"
        case .deleteDevice:
            "device_del"
        case .queryUSBDeviceAttached:
            "qom-get"
        case .systemPowerdown:
            "system_powerdown"
        case .setBalloonTarget:
            "balloon"
        case .queryBalloon:
            "query-balloon"
        case .queryBalloonStatistics:
            "qom-get"
        case .queryBlock:
            "query-block"
        case .driveMirror:
            "drive-mirror"
        case .jobComplete:
            "job-complete"
        case .quit:
            "quit"
        }
    }

    /// Human-readable label used in error messages so a failure names the intent, not the wire verb.
    public var label: String {
        switch self {
        case .capabilities:
            "QMP capabilities handshake"
        case .queryStatus:
            "VM run state query"
        case .stop:
            "VM pause"
        case .cont:
            "VM resume"
        case .saveMemoryState(let filePath):
            "VM memory state save to \(filePath)"
        case .queryMigrate:
            "VM memory state save progress query"
        case .cancelMemoryStateSave:
            "VM memory state save cancel"
        case .humanMonitor(let command):
            "QEMU monitor command '\(command)'"
        case .snapshotSave(_, let tag, _):
            "snapshot '\(tag)' save"
        case .snapshotLoad(_, let tag, _):
            "snapshot '\(tag)' restore"
        case .snapshotDelete(_, let tag, _):
            "snapshot '\(tag)' delete"
        case .queryJobs:
            "QEMU job progress query"
        case .jobDismiss(let jobID):
            "QEMU job '\(jobID)' dismissal"
        case .changeRemovableMedium(_, let filePath):
            "Disc insert of \(filePath)"
        case .ejectRemovableMedium:
            "Disc eject"
        case .addUSBHostDevice(let id, _, _, _, _, _):
            "USB device attach \(id)"
        case .deleteDevice(let id):
            "device removal \(id)"
        case .queryUSBDeviceAttached(let id):
            "USB device attach state query \(id)"
        case .systemPowerdown:
            "VM power button press"
        case .setBalloonTarget(let bytes):
            "memory balloon resize to \(bytes) bytes"
        case .queryBalloon:
            "memory balloon size query"
        case .queryBalloonStatistics:
            "memory balloon statistics query"
        case .queryBlock:
            "drive query"
        case .driveMirror(_, let device, _, _, _):
            "copy of drive \(device)"
        case .jobComplete(let jobID):
            "completion of job \(jobID)"
        case .quit:
            "QEMU process quit"
        }
    }

    private var argumentsJSONObject: [String: Any]? {
        switch self {
        case .saveMemoryState(let filePath):
            // QEMU hands everything after `exec:` to /bin/sh, so the path has to be shell quoted
            // here. Spaces are the normal case: the default disk lives in "Virtual Machines/Veil".
            return ["uri": "exec:cat > \(Self.shellSingleQuoted(filePath))"]
        case .humanMonitor(let command):
            return ["command-line": command]
        case .snapshotSave(let jobID, let tag, let node), .snapshotLoad(let jobID, let tag, let node):
            return ["job-id": jobID, "tag": tag, "vmstate": node, "devices": [node]]
        case .snapshotDelete(let jobID, let tag, let node):
            return ["job-id": jobID, "tag": tag, "devices": [node]]
        case .jobDismiss(let jobID):
            return ["id": jobID]
        case .changeRemovableMedium(let deviceID, let filePath):
            // JSON carries the path as is; only a `-drive` command line would need commas doubled.
            return ["id": deviceID, "filename": filePath, "format": "raw", "read-only-mode": "read-only"]
        case .ejectRemovableMedium(let deviceID):
            return ["id": deviceID, "force": true]
        case .addUSBHostDevice(let id, let bus, let hostBus, let hostAddress, let vendorId, let productId):
            return [
                "driver": "usb-host",
                "id": id,
                "bus": bus,
                "hostbus": hostBus,
                "hostaddr": hostAddress,
                "vendorid": vendorId,
                "productid": productId
            ]
        case .deleteDevice(let id):
            return ["id": id]
        case .queryUSBDeviceAttached(let id):
            return ["path": "/machine/peripheral/\(id)", "property": "attached"]
        case .setBalloonTarget(let bytes):
            return ["value": bytes]
        case .queryBalloonStatistics(let deviceID):
            return ["path": "/machine/peripheral/\(deviceID)", "property": "guest-stats"]
        case .driveMirror(let jobID, let device, let targetPath, let format, let bytesPerSecond):
            // `absolute-paths` has QEMU create the target itself, in the drive's own format; a full sync
            // gives it no backing file.
            return [
                "job-id": jobID,
                "device": device,
                "target": targetPath,
                "format": format,
                "sync": "full",
                "mode": "absolute-paths",
                "speed": bytesPerSecond
            ]
        case .jobComplete(let jobID):
            return ["id": jobID]
        default:
            return nil
        }
    }

    public func jsonLine(id: String) throws -> String {
        var object: [String: Any] = [
            "execute": executeName,
            "id": id
        ]
        if let argumentsJSONObject {
            object["arguments"] = argumentsJSONObject
        }

        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    static func shellSingleQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// One parsed QMP reply.
///
/// QMP returns either `return` or `error` for each command, correlated by the `id` the client sent.
/// Only the return shapes Veil actually reads are decoded: a bare string (`human-monitor-command`)
/// and the `status`/`running` fields (`query-status`, `query-migrate`).
public struct QEMUQMPReply: Equatable, Sendable {
    public var id: String?
    public var isSuccess: Bool
    public var errorClass: String?
    public var errorMessage: String?
    public var textReturn: String?
    public var statusReturn: String?
    public var isRunning: Bool?
    /// `query-jobs` entries.
    public var jobsReturn: [QEMUQMPJob]?
    /// A bare boolean return, as `qom-get` gives for a boolean property.
    public var boolReturn: Bool?
    /// `actual` from `query-balloon`.
    public var balloonActualBytes: Int64?
    /// `guest-stats` from the balloon device: each `stat-*` value plus `last-update`, in bytes and
    /// seconds since the epoch. QEMU reports a statistic the driver never sent as -1.
    public var balloonStatistics: [String: Int64]?
    /// `query-block` entries with a medium inserted.
    public var blockDevicesReturn: [QEMUQMPBlockDevice]?

    public init(
        id: String?,
        isSuccess: Bool,
        errorClass: String? = nil,
        errorMessage: String? = nil,
        textReturn: String? = nil,
        statusReturn: String? = nil,
        isRunning: Bool? = nil,
        jobsReturn: [QEMUQMPJob]? = nil,
        boolReturn: Bool? = nil,
        balloonActualBytes: Int64? = nil,
        balloonStatistics: [String: Int64]? = nil,
        blockDevicesReturn: [QEMUQMPBlockDevice]? = nil
    ) {
        self.id = id
        self.isSuccess = isSuccess
        self.errorClass = errorClass
        self.errorMessage = errorMessage
        self.textReturn = textReturn
        self.statusReturn = statusReturn
        self.isRunning = isRunning
        self.jobsReturn = jobsReturn
        self.boolReturn = boolReturn
        self.balloonActualBytes = balloonActualBytes
        self.balloonStatistics = balloonStatistics
        self.blockDevicesReturn = blockDevicesReturn
    }
}

/// One drive from `query-block` that has a medium inserted.
public struct QEMUQMPBlockDevice: Equatable, Sendable {
    public var device: String
    /// The image file the drive reads, as QEMU opened it. The path may no longer exist.
    public var filename: String
    /// The image format QEMU reads the file as, such as `raw` or `qcow2`.
    public var format: String
    /// Bytes the file has allocated on the Mac volume.
    public var actualSize: Int64?
    public var virtualSize: Int64?

    public init(device: String, filename: String, format: String, actualSize: Int64? = nil, virtualSize: Int64? = nil) {
        self.device = device
        self.filename = filename
        self.format = format
        self.actualSize = actualSize
        self.virtualSize = virtualSize
    }
}

/// One background job from `query-jobs`.
public struct QEMUQMPJob: Equatable, Sendable {
    public var id: String
    public var status: String
    /// Set when a concluded job failed.
    public var error: String?

    public init(id: String, status: String, error: String? = nil) {
        self.id = id
        self.status = status
        self.error = error
    }

    public var isConcluded: Bool {
        status == "concluded" || status == "null"
    }
}

public enum QEMUQMPClientError: Error, LocalizedError, Equatable, Sendable {
    case socketUnavailable(String)
    case transportUnavailable(String)
    case noReply(command: String)
    case commandFailed(command: String, message: String)

    public var errorDescription: String? {
        switch self {
        case .socketUnavailable(let path):
            "QEMU QMP socket is not available: \(path)"
        case .transportUnavailable(let path):
            "QEMU did not answer on its QMP socket: \(path)"
        case .noReply(let command):
            "QEMU accepted no reply for \(command)."
        case .commandFailed(let command, let message):
            "\(command) failed: \(message)"
        }
    }
}

public protocol QEMUQMPControlling: Sendable {
    func execute(
        _ commands: [QEMUQMPCommand],
        socketPath: String,
        idleTimeoutSeconds: Int
    ) async throws -> [QEMUQMPReply]
}

public extension QEMUQMPControlling {
    /// Runs one command and fails loudly when QEMU rejects it, so callers cannot silently continue
    /// past a refused pause, resume, or snapshot.
    @discardableResult
    func run(
        _ command: QEMUQMPCommand,
        socketPath: String,
        idleTimeoutSeconds: Int = 2
    ) async throws -> QEMUQMPReply {
        let replies = try await execute([command], socketPath: socketPath, idleTimeoutSeconds: idleTimeoutSeconds)
        guard let reply = replies.first else {
            throw QEMUQMPClientError.noReply(command: command.label)
        }
        guard reply.isSuccess else {
            throw QEMUQMPClientError.commandFailed(
                command: command.label,
                message: reply.errorMessage ?? reply.errorClass ?? "QEMU returned an unspecified QMP error."
            )
        }

        return reply
    }
}

/// Request/response QMP client over QEMU's unix socket.
///
/// The pre-existing key and pointer senders write to QMP and discard whatever QEMU answers, which
/// is fine for fire-and-forget input but cannot support pause, resume, or snapshot work where the
/// reply *is* the result. This client correlates each reply by the `id` it sent, over a connection
/// that closes as soon as the last reply arrives (``QMPSocketExchange``).
///
/// Each call opens a fresh connection, so it re-sends `qmp_capabilities` every time. That is
/// required: QMP capability negotiation is per-connection, while VM run state is not.
public struct QEMUQMPClient: QEMUQMPControlling {
    public static let handshakeId = "veil-qmp-capabilities"

    /// Sends the lines to the socket and returns what QEMU answered, or nil when it could not connect.
    /// Arguments: socket path, lines, the ids to wait for, idle timeout in seconds.
    public typealias Exchange = @Sendable (String, [String], Set<String>, TimeInterval) -> String?

    private let fileExists: @Sendable (String) -> Bool
    private let exchange: Exchange

    public init(
        fileExists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        exchange: @escaping Exchange = { path, lines, ids, timeout in
            QMPSocketExchange.exchange(socketPath: path, lines: lines, expectedIds: ids, idleTimeout: timeout)
        }
    ) {
        self.fileExists = fileExists
        self.exchange = exchange
    }

    public func execute(
        _ commands: [QEMUQMPCommand],
        socketPath: String,
        idleTimeoutSeconds: Int = 2
    ) async throws -> [QEMUQMPReply] {
        guard !commands.isEmpty else {
            return []
        }

        let trimmedSocketPath = socketPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSocketPath.isEmpty, fileExists(trimmedSocketPath) else {
            throw QEMUQMPClientError.socketUnavailable(socketPath)
        }

        var lines = [try QEMUQMPCommand.capabilities.jsonLine(id: Self.handshakeId)]
        var commandIds: [String] = []
        for (index, command) in commands.enumerated() {
            let id = "veil-qmp-\(index)"
            commandIds.append(id)
            lines.append(try command.jsonLine(id: id))
        }

        // The exchange is blocking socket I/O; keep it off the caller's executor.
        let exchange = self.exchange
        let expectedIds = Set(commandIds + [Self.handshakeId])
        let output = await Task.detached {
            exchange(trimmedSocketPath, lines, expectedIds, TimeInterval(max(1, idleTimeoutSeconds)))
        }.value ?? ""
        let replies = Self.parseReplies(from: output)
        guard !replies.isEmpty else {
            throw QEMUQMPClientError.transportUnavailable(trimmedSocketPath)
        }

        return try zip(commands, commandIds).map { command, id in
            guard let reply = replies.first(where: { $0.id == id }) else {
                throw QEMUQMPClientError.noReply(command: command.label)
            }
            return reply
        }
    }

    /// Parses newline-delimited QMP JSON, skipping the greeting and asynchronous events.
    public static func parseReplies(from output: String) -> [QEMUQMPReply] {
        // QEMU's unix-socket transport returns CRLF. On Swift's String model a CRLF pair can be
        // represented as one extended grapheme cluster, so splitting directly on `\n` can leave the
        // whole response as one line and make a healthy QMP socket look silent. Normalize line
        // endings before parsing so both QEMU output and fixture output follow the same path.
        output
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .compactMap { line -> QEMUQMPReply? in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty,
                      let data = trimmed.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    return nil
                }

                // `{"QMP": {...}}` is the greeting and `{"event": ...}` is asynchronous state
                // notification. Neither answers a command.
                if object["QMP"] != nil || object["event"] != nil {
                    return nil
                }

                let id = object["id"] as? String
                if let error = object["error"] as? [String: Any] {
                    return QEMUQMPReply(
                        id: id,
                        isSuccess: false,
                        errorClass: error["class"] as? String,
                        errorMessage: error["desc"] as? String
                    )
                }

                guard let returnValue = object["return"] else {
                    return nil
                }

                let returnObject = returnValue as? [String: Any]
                // JSONSerialization decodes `true` as an NSNumber, which also bridges numbers to Bool,
                // so the CF type check keeps a numeric return from reading as a boolean.
                let boolReturn = (returnValue as? NSNumber).flatMap {
                    CFGetTypeID($0) == CFBooleanGetTypeID() ? $0.boolValue : nil
                }
                return QEMUQMPReply(
                    id: id,
                    isSuccess: true,
                    textReturn: returnValue as? String,
                    statusReturn: returnObject?["status"] as? String,
                    isRunning: returnObject?["running"] as? Bool,
                    jobsReturn: (returnValue as? [[String: Any]])?.compactMap { job in
                        guard let id = job["id"] as? String, let status = job["status"] as? String else {
                            return nil
                        }
                        return QEMUQMPJob(id: id, status: status, error: job["error"] as? String)
                    },
                    boolReturn: boolReturn,
                    balloonActualBytes: (returnObject?["actual"] as? NSNumber)?.int64Value,
                    balloonStatistics: balloonStatistics(from: returnObject),
                    blockDevicesReturn: blockDevices(from: returnValue)
                )
            }
    }

    private static func blockDevices(from value: Any) -> [QEMUQMPBlockDevice]? {
        guard let entries = value as? [[String: Any]], entries.contains(where: { $0["device"] != nil }) else {
            return nil
        }
        return entries.compactMap { entry in
            guard let device = entry["device"] as? String,
                  let inserted = entry["inserted"] as? [String: Any],
                  let filename = inserted["file"] as? String else {
                return nil
            }
            let image = inserted["image"] as? [String: Any]
            return QEMUQMPBlockDevice(
                device: device,
                filename: filename,
                format: (image?["format"] as? String) ?? (inserted["drv"] as? String) ?? "raw",
                actualSize: (image?["actual-size"] as? NSNumber)?.int64Value,
                virtualSize: (image?["virtual-size"] as? NSNumber)?.int64Value
            )
        }
    }

    private static func balloonStatistics(from object: [String: Any]?) -> [String: Int64]? {
        guard let object, let stats = object["stats"] as? [String: Any] else {
            return nil
        }
        var result = stats.compactMapValues { ($0 as? NSNumber)?.int64Value }
        result["last-update"] = (object["last-update"] as? NSNumber)?.int64Value
        return result
    }

    /// Asynchronous event names seen in one session, useful as suspend/resume evidence.
    public static func parseEventNames(from output: String) -> [String] {
        output
            .split(separator: "\n", omittingEmptySubsequences: true)
            .compactMap { line -> String? in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty,
                      let data = trimmed.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    return nil
                }

                return object["event"] as? String
            }
    }

    public static func runProcess(executablePath: String, arguments: [String]) -> QEMUProcessOutcome {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return QEMUProcessOutcome(terminationStatus: nil, standardOutput: "")
        }

        // Drained before waiting so a reply larger than the pipe buffer cannot deadlock the wait.
        let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return QEMUProcessOutcome(
            terminationStatus: process.terminationStatus,
            standardOutput: String(decoding: data, as: UTF8.self)
        )
    }
}
