import Foundation
import Darwin

public protocol HostTransport: Sendable {
    func send(_ message: Data, expectedReplies: Int) async throws -> [Data]

    /// Bounded variant. A transport that cannot bound its receive waits may ignore
    /// `replyTimeout`; the default implementation does exactly that.
    func send(
        _ message: Data,
        expectedReplies: Int,
        replyTimeout: TimeInterval?
    ) async throws -> [Data]
}

public extension HostTransport {
    func send(
        _ message: Data,
        expectedReplies: Int,
        replyTimeout: TimeInterval?
    ) async throws -> [Data] {
        try await send(message, expectedReplies: expectedReplies)
    }
}

public protocol HostEventSource: Sendable {
    func eventMessages() -> AsyncThrowingStream<Data, any Error>
}

public enum VeilHostError: Error, Equatable, LocalizedError, Sendable {
    case appMissing(String)
    case appWindowMismatch(String)
    case invalidWindowSize(width: Int, height: Int)
    case agentError(code: String, message: String)
    case missingReply(String)
    /// The agent speaks a protocol older than this Veil still understands.
    case unsupportedAgentProtocol(agentVersion: Int)

    public var errorDescription: String? {
        switch self {
        case .appMissing(let appId):
            "The Windows app \(appId) is not available from the Windows agent."
        case .appWindowMismatch(let appId):
            "The Windows agent launched \(appId), but the tracked HWND did not match the launch response."
        case .invalidWindowSize(let width, let height):
            "The requested Windows app size is not supported: \(width) x \(height)."
        case .agentError(let code, let message):
            "The Windows agent returned \(code): \(message)"
        case .missingReply(let context):
            "The Windows agent did not return the expected reply: \(context)."
        case .unsupportedAgentProtocol(let agentVersion):
            "Veil Tools in Windows speaks protocol \(agentVersion), older than this Veil supports (\(VeilProtocol.minimumVersion) or later). Update Veil Tools in Windows."
        }
    }
}

public struct WindowsAppLaunchResult: Codable, Equatable, Sendable {
    public var health: AgentHealthResponse
    public var apps: [WindowsApp]
    public var launch: AppLaunchResponse
    public var window: WindowCreatedEvent
    public var connectionMode: HostConnectionMode
    public var connectionDetail: String?

    public init(
        health: AgentHealthResponse,
        apps: [WindowsApp],
        launch: AppLaunchResponse,
        window: WindowCreatedEvent,
        connectionMode: HostConnectionMode = .agent,
        connectionDetail: String? = nil
    ) {
        self.health = health
        self.apps = apps
        self.launch = launch
        self.window = window
        self.connectionMode = connectionMode
        self.connectionDetail = connectionDetail
    }
}

public typealias NotepadLaunchResult = WindowsAppLaunchResult

public struct WindowFrameProofEvidence: Codable, Equatable, Sendable {
    public var windowId: String
    public var frameId: String
    public var sequence: Int
    public var format: String
    public var width: Int
    public var height: Int
    public var scale: Double
    public var encodedByteCount: Int

    public init(frame: WindowFrameEvent) {
        self.windowId = frame.windowId
        self.frameId = frame.frameId
        self.sequence = frame.sequence
        self.format = frame.format
        self.width = frame.width
        self.height = frame.height
        self.scale = frame.scale
        self.encodedByteCount = frame.encodedPayloadData?.count ?? 0
    }
}

public struct WindowFrameLatencyEvidence: Codable, Equatable, Sendable {
    public var measurement: String
    public var elapsedMilliseconds: Int
    public var freshFrameBudgetMilliseconds: Int
    public var staleFrameTimeoutMilliseconds: Int
    public var isWithinFreshBudget: Bool
    public var isWithinStaleTimeout: Bool
    public var recommendedAction: String

    public init(
        measurement: String,
        requestedAt: Date,
        receivedAt: Date = Date(),
        freshFrameBudgetMilliseconds: Int = WindowFrameStreamAssessment.freshFrameAgeThresholdMilliseconds,
        staleFrameTimeoutMilliseconds: Int = WindowFrameStreamAssessment.delayedFrameAgeThresholdMilliseconds
    ) {
        let elapsedMilliseconds = max(0, Int((receivedAt.timeIntervalSince(requestedAt) * 1000).rounded()))
        let recommendedAction: String
        if elapsedMilliseconds <= freshFrameBudgetMilliseconds {
            recommendedAction = "none"
        } else if elapsedMilliseconds <= staleFrameTimeoutMilliseconds {
            recommendedAction = "measure-again"
        } else {
            recommendedAction = "tune-frame-latency"
        }

        self.measurement = measurement
        self.elapsedMilliseconds = elapsedMilliseconds
        self.freshFrameBudgetMilliseconds = freshFrameBudgetMilliseconds
        self.staleFrameTimeoutMilliseconds = staleFrameTimeoutMilliseconds
        self.isWithinFreshBudget = elapsedMilliseconds <= freshFrameBudgetMilliseconds
        self.isWithinStaleTimeout = elapsedMilliseconds <= staleFrameTimeoutMilliseconds
        self.recommendedAction = recommendedAction
    }
}

public struct WindowsAppWindowProofReport: Codable, Equatable, Sendable {
    public var kind: String
    public var endpoint: String
    public var appId: String
    public var provedAt: Date
    public var launch: AppLaunchResponse
    public var window: WindowCreatedEvent
    public var frame: WindowFrameProofEvidence
    public var firstFrameLatency: WindowFrameLatencyEvidence
    public var savedProofPath: String?
    public var nextActions: [String]

    public init(
        kind: String = "windowsAppWindowProof",
        endpoint: String,
        appId: String,
        provedAt: Date,
        launch: AppLaunchResponse,
        window: WindowCreatedEvent,
        frame: WindowFrameProofEvidence,
        firstFrameLatency: WindowFrameLatencyEvidence,
        savedProofPath: String? = nil,
        nextActions: [String]
    ) {
        self.kind = kind
        self.endpoint = endpoint
        self.appId = appId
        self.provedAt = provedAt
        self.launch = launch
        self.window = window
        self.frame = frame
        self.firstFrameLatency = firstFrameLatency
        self.savedProofPath = savedProofPath
        self.nextActions = nextActions
    }
}

public struct WindowsAppInputProofEvidence: Codable, Equatable, Sendable {
    public var mouseEventsPosted: [String]
    public var keyEventsPosted: [String]
    public var typedTextCharacterCount: Int
    public var clipboardOrigin: String
    public var clipboardSequence: Int
    public var clipboardTextByteCount: Int

    public init(
        mouseEventsPosted: [String],
        keyEventsPosted: [String],
        typedTextCharacterCount: Int,
        clipboardOrigin: String,
        clipboardSequence: Int,
        clipboardTextByteCount: Int
    ) {
        self.mouseEventsPosted = mouseEventsPosted
        self.keyEventsPosted = keyEventsPosted
        self.typedTextCharacterCount = typedTextCharacterCount
        self.clipboardOrigin = clipboardOrigin
        self.clipboardSequence = clipboardSequence
        self.clipboardTextByteCount = clipboardTextByteCount
    }
}

public struct WindowsAppCoherenceProofReport: Codable, Equatable, Sendable {
    public var kind: String
    public var endpoint: String
    public var appId: String
    public var provedAt: Date
    public var launch: AppLaunchResponse
    public var window: WindowCreatedEvent
    public var initialFrame: WindowFrameProofEvidence
    public var postInputFrame: WindowFrameProofEvidence
    public var initialFrameLatency: WindowFrameLatencyEvidence
    public var postInputFrameLatency: WindowFrameLatencyEvidence
    public var input: WindowsAppInputProofEvidence
    public var savedProofPath: String?
    public var nextActions: [String]

    public init(
        kind: String = "windowsAppCoherenceProof",
        endpoint: String,
        appId: String,
        provedAt: Date,
        launch: AppLaunchResponse,
        window: WindowCreatedEvent,
        initialFrame: WindowFrameProofEvidence,
        postInputFrame: WindowFrameProofEvidence,
        initialFrameLatency: WindowFrameLatencyEvidence,
        postInputFrameLatency: WindowFrameLatencyEvidence,
        input: WindowsAppInputProofEvidence,
        savedProofPath: String? = nil,
        nextActions: [String]
    ) {
        self.kind = kind
        self.endpoint = endpoint
        self.appId = appId
        self.provedAt = provedAt
        self.launch = launch
        self.window = window
        self.initialFrame = initialFrame
        self.postInputFrame = postInputFrame
        self.initialFrameLatency = initialFrameLatency
        self.postInputFrameLatency = postInputFrameLatency
        self.input = input
        self.savedProofPath = savedProofPath
        self.nextActions = nextActions
    }
}

public enum WindowsMVPProofStatus: String, Codable, Equatable, Sendable {
    case proved
    case unavailable
}

public struct WindowsMVPProofReport: Codable, Equatable, Sendable {
    public var kind: String
    public var endpoint: String
    public var appId: String
    public var status: WindowsMVPProofStatus
    public var provedAt: Date
    public var wait: AgentConnectionWaitReport
    public var coherence: WindowsAppCoherenceProofReport?
    public var savedProofPath: String?
    public var nextActions: [String]

    public init(
        kind: String = "windowsMVPProof",
        endpoint: String,
        appId: String,
        status: WindowsMVPProofStatus,
        provedAt: Date,
        wait: AgentConnectionWaitReport,
        coherence: WindowsAppCoherenceProofReport? = nil,
        savedProofPath: String? = nil,
        nextActions: [String]
    ) {
        self.kind = kind
        self.endpoint = endpoint
        self.appId = appId
        self.status = status
        self.provedAt = provedAt
        self.wait = wait
        self.coherence = coherence
        self.savedProofPath = savedProofPath
        self.nextActions = nextActions
    }
}

public enum WindowsNotificationProofStatus: String, Codable, Equatable, Sendable {
    case proved
    case unavailable
}

public struct WindowsNotificationProofReport: Codable, Equatable, Sendable {
    public var kind: String
    public var endpoint: String
    public var status: WindowsNotificationProofStatus
    public var provedAt: Date
    public var wait: AgentConnectionWaitReport
    public var notification: WindowsNotificationReceivedEvent?
    public var waitedForNotificationSeconds: Int
    public var savedProofPath: String?
    public var nextActions: [String]

    public init(
        kind: String = "windowsNotificationProof",
        endpoint: String,
        status: WindowsNotificationProofStatus,
        provedAt: Date,
        wait: AgentConnectionWaitReport,
        notification: WindowsNotificationReceivedEvent? = nil,
        waitedForNotificationSeconds: Int,
        savedProofPath: String? = nil,
        nextActions: [String]
    ) {
        self.kind = kind
        self.endpoint = endpoint
        self.status = status
        self.provedAt = provedAt
        self.wait = wait
        self.notification = notification
        self.waitedForNotificationSeconds = waitedForNotificationSeconds
        self.savedProofPath = savedProofPath
        self.nextActions = nextActions
    }
}

public enum AgentConnectionDiagnosticStatus: String, Codable, Equatable, Sendable {
    case connected
    case unavailable
}

public struct AgentConnectionDiagnostic: Codable, Equatable, Sendable {
    public var status: AgentConnectionDiagnosticStatus
    public var endpoint: String
    public var health: AgentHealthResponse?
    public var errorMessage: String?
    public var hostForwardProbe: HostForwardProbeResult?
    public var nextActions: [String]

    public init(
        status: AgentConnectionDiagnosticStatus,
        endpoint: String,
        health: AgentHealthResponse? = nil,
        errorMessage: String? = nil,
        hostForwardProbe: HostForwardProbeResult? = nil,
        nextActions: [String]
    ) {
        self.status = status
        self.endpoint = endpoint
        self.health = health
        self.errorMessage = errorMessage
        self.hostForwardProbe = hostForwardProbe
        self.nextActions = nextActions
    }

    public static func connected(endpoint: String, health: AgentHealthResponse) -> AgentConnectionDiagnostic {
        return AgentConnectionDiagnostic(
            status: .connected,
            endpoint: endpoint,
            health: health,
            nextActions: [
                "Run veil-host-probe --overview to verify app metadata.",
                "Run veil-host-probe --launch-notepad-frame to verify HWND launch, tracking, and first frame capture."
            ]
        )
    }

    public static func unavailable(
        endpoint: String,
        errorMessage: String,
        hostForwardProbe: HostForwardProbeResult? = nil
    ) -> AgentConnectionDiagnostic {
        // The forward's host port is the endpoint's, which is not 18444 after a start that found it taken.
        let hostPort = URL(string: endpoint)?.port ?? GuestAgentEndpoint.standardPort
        let forward = QEMUWindowsBootPlanner.guestAgentForwardClause(hostPort: hostPort)
        var nextActions = [
            "Confirm the Windows 11 Arm VM is running and has reached the desktop.",
            "Inside Windows, run Veil Shared\\Veil Guest Agent\\Install Veil Agent.cmd.",
            "If macOS can open the forwarded port but health still times out, run Veil Shared\\Veil Guest Agent\\Repair Veil Agent Connectivity.cmd and approve the Windows administrator prompt.",
            "If the agent still does not connect, run Veil Shared\\Veil Guest Agent\\Collect Veil Agent Diagnostics.cmd and inspect the desktop ZIP.",
            "Confirm the QEMU/HVF plan includes \(forward) and restart the VM after changing the launch plan."
        ]
        if hostForwardProbe?.status == .tcpOpen {
            nextActions.append("Mac can open the QEMU hostfwd TCP port, but WebSocket health did not respond; run the Veil connectivity repair command to refresh Windows Firewall rules and restart the agent.")
            nextActions.append("If Windows shows a disconnected network icon, attach a driver ISO or retry with an alternate QEMU NIC before relying on hostfwd for app mirroring.")
        }

        return AgentConnectionDiagnostic(
            status: .unavailable,
            endpoint: endpoint,
            errorMessage: errorMessage,
            hostForwardProbe: hostForwardProbe,
            nextActions: nextActions
        )
    }

    /// Something answered on the agent's port, and Veil would not use it.
    ///
    /// The steps for a Windows that cannot be reached (install the agent, repair its firewall rule) send
    /// the user into Windows, which is the wrong place: what answered may not be that Windows at all.
    public static func refused(endpoint: String, refusal: GuestAgentAccessError) -> AgentConnectionDiagnostic {
        AgentConnectionDiagnostic(
            status: .unavailable,
            endpoint: endpoint,
            errorMessage: refusal.errorDescription,
            nextActions: nextActions(after: refusal, endpoint: endpoint)
        )
    }

    static func nextActions(after refusal: GuestAgentAccessError, endpoint: String) -> [String] {
        switch refusal {
        case .agentPortNotOwn:
            var actions = [
                "Start Windows from Veil in this Mac account. If it does not start, the message names the port that is in use.",
                "If another account on this Mac runs Windows or another program on that port, close it there first.",
                "Once Windows runs here, update Veil Tools in Windows. A current agent proves to Veil which Windows it runs in, and this check no longer applies."
            ]
            if URL(string: endpoint)?.host?.lowercased().hasSuffix("localhost") == true {
                actions.insert(
                    "Write 127.0.0.1 in place of localhost in the agent address. localhost does not say which listener a connection reaches.",
                    at: 0
                )
            }
            return actions
        case .agentProofInvalid:
            return [
                "Restart Windows from Veil. Windows gets new agent secrets each time it starts, and what answered did not have this start's.",
                "If you loaded a snapshot with another tool, load it from Veil or veil-vmctl, which bring back the secrets kept with that snapshot."
            ]
        case .agentStoppedProving:
            return [
                "Restart Windows from Veil. After that Veil reaches an older Veil Tools again and can update it."
            ]
        }
    }
}

public enum HostForwardProbeStatus: String, Codable, Equatable, Sendable {
    case tcpOpen
    case tcpUnavailable
    case unsupportedEndpoint
}

public struct HostForwardProbeResult: Codable, Equatable, Sendable {
    public var endpoint: String
    public var host: String?
    public var port: Int?
    public var status: HostForwardProbeStatus
    public var detail: String

    public init(
        endpoint: String,
        host: String? = nil,
        port: Int? = nil,
        status: HostForwardProbeStatus,
        detail: String
    ) {
        self.endpoint = endpoint
        self.host = host
        self.port = port
        self.status = status
        self.detail = detail
    }
}

public enum AgentConnectionWaitStatus: String, Codable, Equatable, Sendable {
    case connected
    case unavailable
}

public struct AgentConnectionWaitReport: Codable, Equatable, Sendable {
    public var kind: String
    public var endpoint: String
    public var status: AgentConnectionWaitStatus
    public var waitedSeconds: Int
    public var attempts: Int
    public var connectedAt: Date?
    public var diagnostic: AgentConnectionDiagnostic
    public var nextActions: [String]

    public init(
        kind: String = "guestAgentWait",
        endpoint: String,
        status: AgentConnectionWaitStatus,
        waitedSeconds: Int,
        attempts: Int,
        connectedAt: Date? = nil,
        diagnostic: AgentConnectionDiagnostic,
        nextActions: [String]
    ) {
        self.kind = kind
        self.endpoint = endpoint
        self.status = status
        self.waitedSeconds = waitedSeconds
        self.attempts = attempts
        self.connectedAt = connectedAt
        self.diagnostic = diagnostic
        self.nextActions = nextActions
    }
}

private enum AgentConnectionProbeError: Error, LocalizedError {
    case timeout

    var errorDescription: String? {
        switch self {
        case .timeout:
            "Timed out waiting for Windows agent health."
        }
    }
}

public enum WindowsAppWindowProofError: Error, Equatable, LocalizedError, Sendable {
    case launchTimeout(appId: String)
    case frameTimeout(windowId: String)

    public var errorDescription: String? {
        switch self {
        case .launchTimeout(let appId):
            "Timed out waiting for the Windows agent to launch \(appId) and return app/window metadata."
        case .frameTimeout(let windowId):
            "Timed out waiting for the first window.frame event for \(windowId)."
        }
    }
}

public enum WindowsAppCoherenceProofError: Error, Equatable, LocalizedError, Sendable {
    case capabilityUnavailable(String)
    case unsupportedProofText(String)

    public var errorDescription: String? {
        switch self {
        case .capabilityUnavailable(let capability):
            "The Windows agent does not report \(capability) support, so Veil cannot prove Coherence-style app input yet."
        case .unsupportedProofText(let text):
            "The Coherence proof text contains unsupported keyboard characters: \(text)"
        }
    }
}

public enum WindowsNotificationProofError: Error, Equatable, LocalizedError, Sendable {
    case notificationTimeout

    public var errorDescription: String? {
        switch self {
        case .notificationTimeout:
            "Timed out waiting for notification.received from the Windows agent."
        }
    }
}

/// Reference-backed cache of the `operationAcks` health capability.
///
/// `VeilHostClient` is a struct the app holds for its whole lifetime, so a box lets
/// `loadHealth` teach the fire-and-forget senders whether this agent acknowledges operations
/// without widening the `HostDashboardService` contract for every conformer and call site.
/// A client constructed fresh starts disabled, which is the safe legacy behaviour.
private final class OperationAckCapabilityBox: @unchecked Sendable {
    private let lock = NSLock()
    private var enabled = false

    var isEnabled: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return enabled
        }
        set {
            lock.lock()
            enabled = newValue
            lock.unlock()
        }
    }
}

/// Serializes host-to-guest operations that use the short-lived control socket.
///
/// Each send opens its own WebSocket. Without a gate, a fast key-down/key-up pair can
/// be handled by two guest connections in the opposite order, which produces stuck or
/// missing keys even though both operations were individually acknowledged. Lanes are per
/// window so a slow acknowledgement for one mirrored app cannot stall input to every other app.
private actor OperationDispatchGate {
    private struct Lane {
        var occupied = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private var lanes: [String: Lane] = [:]

    func acquire(key: String) async {
        var lane = lanes[key] ?? Lane()
        if !lane.occupied {
            lane.occupied = true
            lanes[key] = lane
            return
        }

        await withCheckedContinuation { continuation in
            var waitingLane = lanes[key] ?? Lane()
            waitingLane.waiters.append(continuation)
            lanes[key] = waitingLane
        }
    }

    func release(key: String) {
        guard var lane = lanes[key] else { return }
        if lane.waiters.isEmpty {
            lanes.removeValue(forKey: key)
            return
        }

        // Keep the lane occupied while handing the permit directly to the next waiter.
        lane.waiters.removeFirst().resume()
        lanes[key] = lane
    }
}

private struct OperationAcknowledgement: Decodable {
    var type: String
    var requestId: String
    var accepted: Bool
    /// Only on `input.mouse` acknowledgements from agents that inject real input.
    var pointer: GuestPointerPosition?
}

public struct VeilHostClient: HostDashboardService, Sendable {
    private let transport: any HostTransport
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    /// Blocking: it opens a TCP socket. `diagnoseAgentConnection` runs it on a utility queue.
    private let hostForwardProbe: @Sendable (String, UInt64) -> HostForwardProbeResult?
    private let operationAckCapability = OperationAckCapabilityBox()
    private let operationDispatchGate = OperationDispatchGate()

    /// How long a negotiated sender waits for the guest's `operation.ack` before reporting
    /// unconfirmed delivery. Comfortably above the guest's 250 ms clipboard retry budget,
    /// short enough that a stalled guest cannot make typing feel broken.
    public static let operationAckTimeoutSeconds: TimeInterval = 2
    /// A clipboard image is up to 11 MB of JSON that the guest decodes and converts to a bitmap before it
    /// can acknowledge, so it gets longer than a keystroke. Still bounded: a paste that never confirms is
    /// reported rather than waited on.
    public static let clipboardImageAckTimeoutSeconds: TimeInterval = 10
    /// How long a request waits for its one response. The agent answers health, focus, close and
    /// window resize within milliseconds; without a bound, a guest that accepts the socket but never
    /// replies (hung agent, paused VM) would hang the caller and everything awaiting it.
    public static let requestReplyTimeoutSeconds: TimeInterval = 15
    /// A display resize can step the guest through several display modes before it answers.
    public static let displayResizeReplyTimeoutSeconds: TimeInterval = 30

    public init(
        transport: any HostTransport,
        encoder: JSONEncoder = .veilProtocol,
        decoder: JSONDecoder = .veilProtocol,
        hostForwardProbe: @escaping @Sendable (String, UInt64) -> HostForwardProbeResult? = { endpoint, timeout in
            VeilHostClient.probeHostForward(endpoint: endpoint, timeoutNanoseconds: timeout)
        }
    ) {
        self.transport = transport
        self.encoder = encoder
        self.decoder = decoder
        self.hostForwardProbe = hostForwardProbe
    }

    public func launchApp(appId: String) async throws -> WindowsAppLaunchResult {
        try await requestAppLaunch(appId: appId, reuseExistingWindow: true)
    }

    public func restoreApp(appId: String) async throws -> WindowsAppLaunchResult {
        try await requestAppLaunch(appId: appId, reuseExistingWindow: true)
    }

    private func requestAppLaunch(
        appId: String,
        reuseExistingWindow: Bool
    ) async throws -> WindowsAppLaunchResult {
        let overview = try await loadOverview()

        guard overview.apps.contains(where: { $0.id == appId }) else {
            throw VeilHostError.appMissing(appId)
        }

        try Task.checkCancellation()
        let launchReplies = try await transport.send(
            encoder.encode(AppLaunchRequest(
                requestId: "req_launch_\(requestIdSuffix(for: appId))",
                appId: appId,
                reuseExistingWindow: reuseExistingWindow
            )),
            expectedReplies: 2
        )
        try Task.checkCancellation()

        if let error = launchReplies.compactMap({ try? decoder.decode(ErrorResponse.self, from: $0) })
            .first(where: { $0.type == .error }) {
            throw VeilHostError.agentError(code: error.code, message: error.message)
        }

        guard let launch = launchReplies
            .compactMap({ try? decoder.decode(AppLaunchResponse.self, from: $0) })
            .first(where: { $0.type == .appLaunchResponse }) else {
            throw VeilHostError.missingReply("app launch requires app.launch.response")
        }
        guard let window = launchReplies
            .compactMap({ try? decoder.decode(WindowCreatedEvent.self, from: $0) })
            .first(where: { $0.type == .windowCreated }) else {
            throw VeilHostError.missingReply("app launch requires window.created")
        }

        guard launch.accepted,
              launch.processId == window.processId,
              window.appId == appId else {
            throw VeilHostError.appWindowMismatch(appId)
        }

        return WindowsAppLaunchResult(
            health: overview.health,
            apps: overview.apps,
            launch: launch,
            window: window
        )
    }

    public func launchNotepad() async throws -> NotepadLaunchResult {
        try await launchApp(appId: "winapp_notepad")
    }

    public func openFile(appId: String, fileName: String, contentBase64: String) async throws -> WindowsAppLaunchResult {
        let overview = try await loadOverview()

        guard overview.apps.contains(where: { $0.id == appId }) else {
            throw VeilHostError.appMissing(appId)
        }

        let openReplies = try await transport.send(
            encoder.encode(FileOpenRequest(
                requestId: "req_open_\(requestIdSuffix(for: appId))",
                appId: appId,
                fileName: fileName,
                contentBase64: contentBase64
            )),
            expectedReplies: 2
        )

        if let error = openReplies.compactMap({ try? decoder.decode(ErrorResponse.self, from: $0) })
            .first(where: { $0.type == .error }) {
            throw VeilHostError.agentError(code: error.code, message: error.message)
        }

        guard let open = openReplies
            .compactMap({ try? decoder.decode(FileOpenResponse.self, from: $0) })
            .first(where: { $0.type == .fileOpenResponse }) else {
            throw VeilHostError.missingReply("file open requires file.open.response")
        }
        guard let window = openReplies
            .compactMap({ try? decoder.decode(WindowCreatedEvent.self, from: $0) })
            .first(where: { $0.type == .windowCreated }) else {
            throw VeilHostError.missingReply("file open requires window.created")
        }

        guard open.accepted,
              open.processId == window.processId,
              window.appId == appId else {
            throw VeilHostError.appWindowMismatch(appId)
        }

        return WindowsAppLaunchResult(
            health: overview.health,
            apps: overview.apps,
            // WindowsAppLaunchResult.launch only ever has its `accepted`/`processId` fields read
            // (LaunchView.swift, VeilHostClientTests.swift) -- reusing that shape here instead of
            // adding a separate `open`-typed variant avoids a wider result-type split for a
            // launch-shaped response that only differs in how it was triggered.
            launch: AppLaunchResponse(type: .appLaunchResponse, requestId: open.requestId, accepted: open.accepted, processId: open.processId),
            window: window
        )
    }

    /// Opens a file that the host has already copied into the mounted guest-served shared folder.
    ///
    /// The guest receives only the fixed-root path and validates it again before launching. This keeps
    /// large files off the control channel while preserving the same response/window contract as a
    /// regular drag-and-drop open.
    public func openSharedFile(appId: String, fileName: String, guestPath: String) async throws -> WindowsAppLaunchResult {
        let overview = try await loadOverview()

        guard overview.apps.contains(where: { $0.id == appId }) else {
            throw VeilHostError.appMissing(appId)
        }

        let openReplies = try await transport.send(
            encoder.encode(SharedFileOpenRequest(
                requestId: "req_open_shared_\(requestIdSuffix(for: appId))",
                appId: appId,
                fileName: fileName,
                guestPath: guestPath
            )),
            expectedReplies: 2
        )

        if let error = openReplies.compactMap({ try? decoder.decode(ErrorResponse.self, from: $0) })
            .first(where: { $0.type == .error }) {
            throw VeilHostError.agentError(code: error.code, message: error.message)
        }

        guard let open = openReplies
            .compactMap({ try? decoder.decode(FileOpenResponse.self, from: $0) })
            .first(where: { $0.type == .fileOpenResponse }) else {
            throw VeilHostError.missingReply("shared file open requires file.open.response")
        }
        guard let window = openReplies
            .compactMap({ try? decoder.decode(WindowCreatedEvent.self, from: $0) })
            .first(where: { $0.type == .windowCreated }) else {
            throw VeilHostError.missingReply("shared file open requires window.created")
        }

        guard open.accepted,
              open.processId == window.processId,
              window.appId == appId else {
            throw VeilHostError.appWindowMismatch(appId)
        }

        return WindowsAppLaunchResult(
            health: overview.health,
            apps: overview.apps,
            launch: AppLaunchResponse(type: .appLaunchResponse, requestId: open.requestId, accepted: open.accepted, processId: open.processId),
            window: window
        )
    }

    public func proveAppWindow(
        appId: String,
        endpoint: String,
        eventSource: any HostEventSource,
        timeoutNanoseconds: UInt64 = 10_000_000_000
    ) async throws -> WindowsAppWindowProofReport {
        let launchResult = try await Self.withTimeout(
            timeoutNanoseconds: timeoutNanoseconds,
            timeoutError: WindowsAppWindowProofError.launchTimeout(appId: appId)
        ) {
            try await launchApp(appId: appId)
        }
        async let frame = firstFrame(
            from: eventSource,
            windowId: launchResult.window.windowId,
            timeoutNanoseconds: timeoutNanoseconds
        )
        try? await Task.sleep(nanoseconds: 500_000_000)
        let firstFrameRequestedAt = Date()
        try await subscribeWindowFrames(windowId: launchResult.window.windowId)
        let firstFrame = try await frame
        let firstFrameReceivedAt = Date()

        return WindowsAppWindowProofReport(
            endpoint: endpoint,
            appId: appId,
            provedAt: Date(),
            launch: launchResult.launch,
            window: launchResult.window,
            frame: WindowFrameProofEvidence(frame: firstFrame),
            firstFrameLatency: WindowFrameLatencyEvidence(
                measurement: "first-frame",
                requestedAt: firstFrameRequestedAt,
                receivedAt: firstFrameReceivedAt
            ),
            nextActions: [
                "Open the mirrored HWND in the Veil host shell as a macOS window.",
                "Run `veil-vmctl app-runtime-status --json` to inspect active mirrored sessions and supported actions."
            ]
        )
    }

    public func proveCoherenceAppWindow(
        appId: String,
        endpoint: String,
        eventSource: any HostEventSource,
        timeoutNanoseconds: UInt64 = 10_000_000_000,
        typedText: String = "veil",
        clipboardText: String = "Veil coherence proof"
    ) async throws -> WindowsAppCoherenceProofReport {
        let launchResult = try await Self.withTimeout(
            timeoutNanoseconds: timeoutNanoseconds,
            timeoutError: WindowsAppWindowProofError.launchTimeout(appId: appId)
        ) {
            try await launchApp(appId: appId)
        }
        guard launchResult.health.capabilities.input else {
            throw WindowsAppCoherenceProofError.capabilityUnavailable("input")
        }
        guard launchResult.health.capabilities.clipboardText else {
            throw WindowsAppCoherenceProofError.capabilityUnavailable("clipboardText")
        }

        async let frame = firstFrame(
            from: eventSource,
            windowId: launchResult.window.windowId,
            timeoutNanoseconds: timeoutNanoseconds
        )
        try? await Task.sleep(nanoseconds: 500_000_000)
        let initialFrameRequestedAt = Date()
        try await subscribeWindowFrames(windowId: launchResult.window.windowId)
        let initialFrame = try await frame
        let initialFrameReceivedAt = Date()

        async let postInputFrame = firstFrame(
            from: eventSource,
            windowId: launchResult.window.windowId,
            minimumSequenceExclusive: initialFrame.sequence,
            timeoutNanoseconds: timeoutNanoseconds
        )
        try? await Task.sleep(nanoseconds: 100_000_000)
        let postInputFrameRequestedAt = Date()

        let click = Self.proofClickPoint(for: launchResult.window.bounds)
        let mouseInputs = [
            InputMouseEvent(windowId: launchResult.window.windowId, event: "leftDown", x: click.x, y: click.y),
            InputMouseEvent(windowId: launchResult.window.windowId, event: "leftUp", x: click.x, y: click.y)
        ]
        for input in mouseInputs {
            try await sendMouseInput(input)
        }

        let keyInputs = try Self.keyInputs(windowId: launchResult.window.windowId, text: typedText)
        for input in keyInputs {
            try await sendKeyInput(input)
        }

        let clipboard = ClipboardTextSet(
            requestId: "req_clipboard_coherence_proof",
            origin: "host",
            sequence: 1,
            text: clipboardText
        )
        try await sendClipboardText(clipboard)
        let frameAfterInput = try await postInputFrame
        let postInputFrameReceivedAt = Date()

        return WindowsAppCoherenceProofReport(
            endpoint: endpoint,
            appId: appId,
            provedAt: Date(),
            launch: launchResult.launch,
            window: launchResult.window,
            initialFrame: WindowFrameProofEvidence(frame: initialFrame),
            postInputFrame: WindowFrameProofEvidence(frame: frameAfterInput),
            initialFrameLatency: WindowFrameLatencyEvidence(
                measurement: "initial-frame",
                requestedAt: initialFrameRequestedAt,
                receivedAt: initialFrameReceivedAt
            ),
            postInputFrameLatency: WindowFrameLatencyEvidence(
                measurement: "post-input-frame",
                requestedAt: postInputFrameRequestedAt,
                receivedAt: postInputFrameReceivedAt
            ),
            input: WindowsAppInputProofEvidence(
                mouseEventsPosted: mouseInputs.map(\.event),
                keyEventsPosted: keyInputs.map { "\($0.event):\($0.key)" },
                typedTextCharacterCount: typedText.count,
                clipboardOrigin: clipboard.origin,
                clipboardSequence: clipboard.sequence,
                clipboardTextByteCount: Data(clipboardText.utf8).count
            ),
            nextActions: [
                "Open the mirrored HWND in the Veil host shell as a macOS window.",
                "Use the saved proof artifact when filing app-runtime bugs or release gate evidence."
            ]
        )
    }

    public func proveMVPAppRuntime(
        appId: String,
        endpoint: String,
        eventSource: any HostEventSource,
        waitSeconds: Int = 30,
        proofTimeoutNanoseconds: UInt64 = 10_000_000_000
    ) async throws -> WindowsMVPProofReport {
        let wait = await waitForAgentConnection(endpoint: endpoint, timeoutSeconds: waitSeconds)
        guard wait.status == .connected else {
            return WindowsMVPProofReport(
                endpoint: endpoint,
                appId: appId,
                status: .unavailable,
                provedAt: Date(),
                wait: wait,
                nextActions: wait.nextActions
            )
        }

        let coherence = try await proveCoherenceAppWindow(
            appId: appId,
            endpoint: endpoint,
            eventSource: eventSource,
            timeoutNanoseconds: proofTimeoutNanoseconds
        )

        return WindowsMVPProofReport(
            endpoint: endpoint,
            appId: appId,
            status: .proved,
            provedAt: Date(),
            wait: wait,
            coherence: coherence,
            nextActions: [
                "Open the mirrored HWND in the Veil host shell as a macOS window.",
                "Attach the saved MVP proof artifact to release gates and app-runtime bug reports."
            ]
        )
    }

    public func proveWindowsNotificationBridge(
        endpoint: String,
        eventSource: any HostEventSource,
        waitSeconds: Int = 30,
        notificationTimeoutNanoseconds: UInt64 = 30_000_000_000
    ) async -> WindowsNotificationProofReport {
        let boundedWaitSeconds = max(waitSeconds, 0)
        let wait = await waitForAgentConnection(endpoint: endpoint, timeoutSeconds: boundedWaitSeconds)
        guard wait.status == .connected else {
            return WindowsNotificationProofReport(
                endpoint: endpoint,
                status: .unavailable,
                provedAt: Date(),
                wait: wait,
                waitedForNotificationSeconds: boundedWaitSeconds,
                nextActions: wait.nextActions
            )
        }

        if wait.diagnostic.health?.capabilities.packageIdentity != true {
            return WindowsNotificationProofReport(
                endpoint: endpoint,
                status: .unavailable,
                provedAt: Date(),
                wait: wait,
                waitedForNotificationSeconds: boundedWaitSeconds,
                nextActions: [
                    "Run `veil-vmctl qemu-prepare-sparse-package --json --wait-seconds 120` to register the signed sparse package.",
                    "Run `veil-vmctl app-runtime-status --json` and confirm dailyUseReadiness.packageIdentityReady is true before retrying notification-proof."
                ]
            )
        }

        do {
            let notification = try await firstNotification(
                from: eventSource,
                timeoutNanoseconds: notificationTimeoutNanoseconds
            )
            return WindowsNotificationProofReport(
                endpoint: endpoint,
                status: .proved,
                provedAt: Date(),
                wait: wait,
                notification: notification,
                waitedForNotificationSeconds: boundedWaitSeconds,
                nextActions: [
                    "Run `veil-vmctl app-runtime-status --json` to confirm notificationBridge.recommendedAction is receiving-windows-notifications.",
                    "Open Veil.app and confirm the same Windows notification appears through macOS Notification Center."
                ]
            )
        } catch {
            return WindowsNotificationProofReport(
                endpoint: endpoint,
                status: .unavailable,
                provedAt: Date(),
                wait: wait,
                waitedForNotificationSeconds: boundedWaitSeconds,
                nextActions: [
                    "Trigger a Windows toast notification from a packaged app while this command is running.",
                    "Confirm Windows Settings allows Veil Agent to access notifications, then retry `veil-vmctl notification-proof --json`.",
                    "Run `veil-vmctl app-runtime-status --json` to inspect notificationBridge.recommendedAction and latest package identity evidence."
                ]
            )
        }
    }

    public func loadHealth() async throws -> AgentHealthResponse {
        let health: AgentHealthResponse = try await request(
            AgentHealthRequest(requestId: "req_health")
        )
        // A newer agent speaks this host's version; one older than this host's minimum cannot be served.
        guard VeilProtocol.acceptsPeer(health.protocolVersion) else {
            throw VeilHostError.unsupportedAgentProtocol(agentVersion: health.protocolVersion)
        }
        operationAckCapability.isEnabled = health.capabilities.operationAcks == true
        return health
    }

    public func requestWindowsNotificationListenerConsent() async throws -> WindowsNotificationListenerResponse {
        try await request(
            WindowsNotificationListenerRequest(requestId: "req_notification_listener")
        )
    }

    /// Asks the guest to prepare the shared folder as far as it can without elevation, then report.
    ///
    /// Separate from `loadHealth()` on purpose. Health is polled, so it only ever *reads* the share
    /// state; this is the message that creates the folder and, when the agent is already elevated,
    /// publishes the SMB share.
    public func prepareSharedFolder(
        shareName: String = QEMUWindowsSharedFolderTransport.shareName,
        guestDirectoryPath: String = QEMUWindowsSharedFolderTransport.guestDirectoryPath
    ) async throws -> WindowsSharedFolderResponse {
        try await request(
            WindowsSharedFolderRequest(
                requestId: "req_shared_folder",
                shareName: shareName,
                guestDirectoryPath: guestDirectoryPath
            )
        )
    }

    /// Tells the guest the Mac's current UTC time. The guest leaves its clock alone within two seconds.
    public func syncGuestTime(hostUtc: Date, reason: GuestTimeSyncReason) async throws -> TimeSyncResponse {
        try await requestRejectingErrors(
            TimeSyncRequest(requestId: "req_time_sync", hostUtc: hostUtc, reason: reason),
            context: "time sync requires one response"
        )
    }

    /// Has the agent start the tools update from the tools disc. The agent answers before the update stops it.
    public func startToolsUpdate(_ request: ToolsUpdateRequest) async throws -> ToolsUpdateResponse {
        try await requestRejectingErrors(request, context: "tools update requires one response")
    }

    /// Has the agent ask Windows for approval to install Triton's GPU driver from the GPU driver disc.
    public func startGPUDriverInstall(_ request: GPUDriverInstallRequest) async throws -> GPUDriverInstallResponse {
        try await requestRejectingErrors(request, context: "GPU driver install requires one response")
    }

    /// Removes the drive mapping for the Mac folder. The reply has the mount reply's shape.
    public func unmountHostFolder(_ request: HostFolderUnmountRequest) async throws -> HostFolderMountResponse {
        try await requestRejectingErrors(request, context: "host folder unmount requires one response")
    }

    /// Maps the Mac folder served over WebDAV as a Windows drive letter.
    public func mountHostFolder(_ request: HostFolderMountRequest) async throws -> HostFolderMountResponse {
        try await requestRejectingErrors(request, context: "host folder mount requires one response")
    }

    /// Sets the Windows IME of the foreground window, and each later one, to on or off.
    public func setGuestImeMode(_ mode: GuestImeMode) async throws {
        try await sendAcknowledged(encoder.encode(InputImeSetRequest(requestId: "req_ime_set", mode: mode)))
    }

    /// Asks the guest to switch Windows' app and system theme to match the Mac.
    public func setGuestAppearance(theme: GuestAppearanceTheme) async throws -> AppearanceSetResponse {
        try await requestRejectingErrors(
            AppearanceSetRequest(requestId: "req_appearance_set", theme: theme),
            context: "appearance set requires one response"
        )
    }

    /// Asks the guest to register the task that corrects its clock; Windows asks the user to approve.
    public func repairGuestTimeSync() async throws -> TimeSyncRepairResponse {
        try await requestRejectingErrors(
            TimeSyncRepairRequest(requestId: "req_time_sync_repair"),
            context: "time sync repair requires one response"
        )
    }

    /// Asks the guest to turn Windows' transparency and animations down, or to put back what the user had.
    public func setGuestVisualEffects(reduced: Bool) async throws -> VisualEffectsSetResponse {
        try await requestRejectingErrors(
            VisualEffectsSetRequest(requestId: "req_visual_effects_set", reduced: reduced),
            context: "visual effects set requires one response"
        )
    }

    public func diagnoseAgentConnection(
        endpoint: String,
        timeoutNanoseconds: UInt64 = 5_000_000_000
    ) async -> AgentConnectionDiagnostic {
        do {
            let health = try await loadHealth(timeoutNanoseconds: timeoutNanoseconds)
            return .connected(endpoint: endpoint, health: health)
        } catch let refusal as GuestAgentAccessError {
            // The port answered, so there is nothing to learn from opening it again.
            return .refused(endpoint: endpoint, refusal: refusal)
        } catch {
            let probe = await Self.runBlocking(hostForwardProbe, endpoint, min(timeoutNanoseconds, 750_000_000))
            return .unavailable(
                endpoint: endpoint,
                errorMessage: Self.errorMessage(for: error),
                hostForwardProbe: probe
            )
        }
    }

    /// `HostDashboardService` conformance. Delegates to `pollForAgentConnection` using the standard
    /// production poll cadence — kept as a distinct method (not a defaulted parameter on
    /// `pollForAgentConnection`) so tuning the poll cadence for tests can never silently change what
    /// this protocol-required overload does.
    public func waitForAgentConnection(
        endpoint: String,
        timeoutSeconds: Int
    ) async -> AgentConnectionWaitReport {
        await pollForAgentConnection(
            endpoint: endpoint,
            timeoutSeconds: timeoutSeconds,
            pollIntervalNanoseconds: 1_000_000_000,
            perAttemptTimeoutNanoseconds: 2_000_000_000
        )
    }

    /// The tunable implementation. Production callers should use `waitForAgentConnection` for the
    /// standard cadence; pass explicit `pollIntervalNanoseconds`/`perAttemptTimeoutNanoseconds` only
    /// where a caller (e.g. tests) genuinely needs a different cadence.
    public func pollForAgentConnection(
        endpoint: String,
        timeoutSeconds: Int = 30,
        pollIntervalNanoseconds: UInt64 = 1_000_000_000,
        perAttemptTimeoutNanoseconds: UInt64 = 2_000_000_000
    ) async -> AgentConnectionWaitReport {
        let boundedTimeoutSeconds = min(max(timeoutSeconds, 0), 300)
        let startedAt = Date()
        let deadline = startedAt.addingTimeInterval(TimeInterval(boundedTimeoutSeconds))
        var attempts = 0
        var latestDiagnostic = AgentConnectionDiagnostic.unavailable(
            endpoint: endpoint,
            errorMessage: "Guest agent wait has not started."
        )

        while true {
            attempts += 1
            latestDiagnostic = await diagnoseAgentConnection(
                endpoint: endpoint,
                timeoutNanoseconds: perAttemptTimeoutNanoseconds
            )

            if latestDiagnostic.status == .connected {
                return AgentConnectionWaitReport(
                    endpoint: endpoint,
                    status: .connected,
                    waitedSeconds: Self.elapsedSeconds(since: startedAt),
                    attempts: attempts,
                    connectedAt: Date(),
                    diagnostic: latestDiagnostic,
                    nextActions: [
                        "Run `veil-vmctl app-runtime-status --json` to inspect app launch readiness.",
                        "Run `veil-vmctl app-window-proof --json --app-id winapp_notepad` to verify HWND launch, tracking, and first frame capture.",
                        "Run `veil-vmctl mvp-proof --json --app-id winapp_notepad` to verify the Notepad launch, frame, input, and clipboard MVP loop."
                    ]
                )
            }

            guard Date() < deadline else {
                return AgentConnectionWaitReport(
                    endpoint: endpoint,
                    status: .unavailable,
                    waitedSeconds: boundedTimeoutSeconds,
                    attempts: attempts,
                    diagnostic: latestDiagnostic,
                    nextActions: latestDiagnostic.nextActions
                )
            }

            let remainingNanoseconds = max(0, UInt64(deadline.timeIntervalSinceNow * 1_000_000_000))
            try? await Task.sleep(nanoseconds: min(pollIntervalNanoseconds, remainingNanoseconds))
        }
    }

    private func loadHealth(timeoutNanoseconds: UInt64) async throws -> AgentHealthResponse {
        try await Self.withTimeout(
            timeoutNanoseconds: timeoutNanoseconds,
            timeoutError: AgentConnectionProbeError.timeout
        ) {
            try await loadHealth()
        }
    }

    private static func withTimeout<T: Sendable>(
        timeoutNanoseconds: UInt64,
        timeoutError: any Error,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(nanoseconds: timeoutNanoseconds)
                throw timeoutError
            }

            guard let result = try await group.next() else {
                throw timeoutError
            }
            group.cancelAll()
            return result
        }
    }

    /// Runs the blocking probe off the cooperative pool and resumes with its result.
    ///
    /// The probe used to be an async function awaiting `Task.detached`. Built with Swift 6.2
    /// (Xcode 26) on the macos-26 runner, the test process crashed on entry to it with
    /// EXC_BAD_ACCESS in the task allocator, so the probe is synchronous and only this hop is async.
    private static func runBlocking(
        _ probe: @escaping @Sendable (String, UInt64) -> HostForwardProbeResult?,
        _ endpoint: String,
        _ timeoutNanoseconds: UInt64
    ) async -> HostForwardProbeResult? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: probe(endpoint, timeoutNanoseconds))
            }
        }
    }

    /// Checks whether the host-forwarded TCP port accepts a connection. Blocks for up to the timeout.
    public static func probeHostForward(
        endpoint: String,
        timeoutNanoseconds: UInt64 = 750_000_000
    ) -> HostForwardProbeResult? {
        guard let url = URL(string: endpoint),
              let host = url.host,
              let port = url.port else {
            return HostForwardProbeResult(
                endpoint: endpoint,
                status: .unsupportedEndpoint,
                detail: "Endpoint is not a host/port WebSocket URL."
            )
        }

        return probeTCP(endpoint: endpoint, host: host, port: port, timeoutNanoseconds: timeoutNanoseconds)
    }

    private static func probeTCP(
        endpoint: String,
        host: String,
        port: Int,
        timeoutNanoseconds: UInt64
    ) -> HostForwardProbeResult {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP

        var resultPointer: UnsafeMutablePointer<addrinfo>?
        let lookupStatus = getaddrinfo(host, "\(port)", &hints, &resultPointer)
        guard lookupStatus == 0, let firstResult = resultPointer else {
            return HostForwardProbeResult(
                endpoint: endpoint,
                host: host,
                port: port,
                status: .tcpUnavailable,
                detail: String(cString: gai_strerror(lookupStatus))
            )
        }
        defer {
            freeaddrinfo(firstResult)
        }

        var candidate: UnsafeMutablePointer<addrinfo>? = firstResult
        var lastError = "TCP connection attempt failed."
        let timeoutMilliseconds = max(1, Int32(timeoutNanoseconds / 1_000_000))

        while let addressInfo = candidate {
            let descriptor = socket(addressInfo.pointee.ai_family, addressInfo.pointee.ai_socktype, addressInfo.pointee.ai_protocol)
            if descriptor < 0 {
                lastError = String(cString: strerror(errno))
                candidate = addressInfo.pointee.ai_next
                continue
            }
            defer {
                close(descriptor)
            }

            let flags = fcntl(descriptor, F_GETFL, 0)
            if flags >= 0 {
                _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)
            }

            let connectStatus = connect(descriptor, addressInfo.pointee.ai_addr, addressInfo.pointee.ai_addrlen)
            if connectStatus == 0 || errno == EISCONN {
                return HostForwardProbeResult(
                    endpoint: endpoint,
                    host: host,
                    port: port,
                    status: .tcpOpen,
                    detail: "TCP connection to the host-forwarded endpoint succeeded."
                )
            }

            if errno == EINPROGRESS {
                var pollDescriptor = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                let pollStatus = poll(&pollDescriptor, 1, timeoutMilliseconds)
                if pollStatus > 0 {
                    var socketError: Int32 = 0
                    var socketErrorLength = socklen_t(MemoryLayout<Int32>.size)
                    if getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &socketError, &socketErrorLength) == 0,
                       socketError == 0 {
                        return HostForwardProbeResult(
                            endpoint: endpoint,
                            host: host,
                            port: port,
                            status: .tcpOpen,
                            detail: "TCP connection to the host-forwarded endpoint succeeded."
                        )
                    }

                    lastError = String(cString: strerror(socketError == 0 ? errno : socketError))
                } else if pollStatus == 0 {
                    lastError = "TCP connection attempt timed out."
                } else {
                    lastError = String(cString: strerror(errno))
                }
            } else {
                lastError = String(cString: strerror(errno))
            }

            candidate = addressInfo.pointee.ai_next
        }

        return HostForwardProbeResult(
            endpoint: endpoint,
            host: host,
            port: port,
            status: .tcpUnavailable,
            detail: lastError
        )
    }

    public func closeWindow(windowId: String) async throws -> WindowCloseResponse {
        try await request(
            WindowCloseRequest(requestId: "req_close_notepad", windowId: windowId)
        )
    }

    public func focusWindow(windowId: String) async throws -> WindowFocusResponse {
        try await request(
            WindowFocusRequest(requestId: "req_focus_\(requestIdSuffix(for: windowId))", windowId: windowId)
        )
    }

    public func resizeWindow(windowId: String, width: Int, height: Int) async throws -> WindowResizeResponse {
        let input = WindowResizeRequest(
            requestId: "req_resize_\(requestIdSuffix(for: windowId))",
            windowId: windowId,
            width: width,
            height: height
        )
        guard input.isPlausible else {
            throw VeilHostError.invalidWindowSize(width: width, height: height)
        }

        let replies = try await transport.send(encoder.encode(input), expectedReplies: 1,
            replyTimeout: Self.requestReplyTimeoutSeconds
        )
        if let error = replies
            .compactMap({ try? decoder.decode(ErrorResponse.self, from: $0) })
            .first(where: { $0.type == .error }) {
            throw VeilHostError.agentError(code: error.code, message: error.message)
        }

        guard let data = replies.first else {
            throw VeilHostError.missingReply("window resize requires one response")
        }

        return try decoder.decode(WindowResizeResponse.self, from: data)
    }

    public func requestSystemShutdown() async throws -> SystemShutdownResponse {
        let input = SystemShutdownRequest(requestId: "req_system_shutdown_\(requestIdSuffix(for: "shutdown"))")
        let replies = try await transport.send(encoder.encode(input), expectedReplies: 1,
            replyTimeout: Self.requestReplyTimeoutSeconds
        )
        if let error = replies
            .compactMap({ try? decoder.decode(ErrorResponse.self, from: $0) })
            .first(where: { $0.type == .error }) {
            throw VeilHostError.agentError(code: error.code, message: error.message)
        }

        guard let data = replies.first else {
            throw VeilHostError.missingReply("system shutdown requires one response")
        }

        return try decoder.decode(SystemShutdownResponse.self, from: data)
    }

    public func resizeDisplay(width: Int, height: Int) async throws -> DisplayResizeResponse {
        let input = DisplayResizeRequest(
            requestId: "req_display_resize_\(requestIdSuffix(for: "\(width)x\(height)"))",
            width: width,
            height: height
        )
        guard input.isPlausible else {
            throw VeilHostError.invalidWindowSize(width: width, height: height)
        }

        let replies = try await transport.send(encoder.encode(input), expectedReplies: 1,
            replyTimeout: Self.displayResizeReplyTimeoutSeconds
        )
        if let error = replies
            .compactMap({ try? decoder.decode(ErrorResponse.self, from: $0) })
            .first(where: { $0.type == .error }) {
            throw VeilHostError.agentError(code: error.code, message: error.message)
        }

        guard let data = replies.first else {
            throw VeilHostError.missingReply("display resize requires one response")
        }

        return try decoder.decode(DisplayResizeResponse.self, from: data)
    }

    public func setDisplayScale(scalePercent: Int?) async throws -> DisplayScaleResponse {
        let input = DisplayScaleRequest(
            requestId: "req_display_scale_\(requestIdSuffix(for: scalePercent.map(String.init) ?? "user"))",
            scalePercent: scalePercent
        )
        // Windows redraws every Per-Monitor DPI aware window before the call returns, which takes as long
        // as a display mode change.
        let replies = try await transport.send(encoder.encode(input), expectedReplies: 1,
            replyTimeout: Self.displayResizeReplyTimeoutSeconds
        )
        if let error = replies
            .compactMap({ try? decoder.decode(ErrorResponse.self, from: $0) })
            .first(where: { $0.type == .error }) {
            throw VeilHostError.agentError(code: error.code, message: error.message)
        }

        guard let data = replies.first else {
            throw VeilHostError.missingReply("display scale requires one response")
        }

        return try decoder.decode(DisplayScaleResponse.self, from: data)
    }

    public func sendMouseInput(_ input: InputMouseEvent) async throws {
        try await sendAcknowledged(encoder.encode(input))
    }

    public func sendMouseInputReportingPointer(_ input: InputMouseEvent) async throws -> GuestPointerPosition? {
        try await sendAcknowledged(encoder.encode(input))?.pointer
    }

    public func sendKeyInput(_ input: InputKeyEvent) async throws {
        try await sendAcknowledged(encoder.encode(input))
    }

    public func sendTextInput(_ input: InputTextEvent) async throws {
        try await sendAcknowledged(encoder.encode(input))
    }

    public func sendClipboardText(_ clipboard: ClipboardTextSet) async throws {
        try await sendAcknowledged(encoder.encode(clipboard))
    }

    public func sendClipboardImage(_ clipboard: ClipboardImageSet) async throws {
        try await sendAcknowledged(encoder.encode(clipboard), replyTimeout: Self.clipboardImageAckTimeoutSeconds)
    }

    public func sendClipboardFiles(_ clipboard: ClipboardFilesSet) async throws {
        try await sendAcknowledged(encoder.encode(clipboard))
    }

    public func subscribeWindowFrames(windowId: String) async throws {
        try await sendAcknowledged(
            encoder.encode(
                WindowFrameSubscribeRequest(
                    requestId: "req_frame_subscribe_\(requestIdSuffix(for: windowId))",
                    windowId: windowId,
                    tileFormat: VeilFrameChannelCodec.bgraDeflateFormatName
                )
            )
        )
    }

    public func unsubscribeWindowFrames(windowId: String) async throws {
        try await sendAcknowledged(
            encoder.encode(
                WindowFrameUnsubscribeRequest(
                    requestId: "req_frame_unsubscribe_\(requestIdSuffix(for: windowId))",
                    windowId: windowId
                )
            )
        )
    }

    public func moveWindow(windowId: String, x: Int, y: Int) async throws {
        try await sendAcknowledged(
            encoder.encode(
                WindowMoveRequest(
                    requestId: "req_window_move_\(requestIdSuffix(for: windowId))",
                    windowId: windowId,
                    x: x,
                    y: y
                )
            )
        )
    }

    public func setCroppedWindows(windowIds: [String], hidesDesktop: Bool) async throws {
        try await sendAcknowledged(
            encoder.encode(
                WindowCropSetRequest(
                    requestId: "req_window_crop_\(UUID().uuidString.prefix(8))",
                    windowIds: windowIds,
                    hidesDesktop: hidesDesktop
                )
            )
        )
    }

    /// Sends a message the guest treats as fire-and-forget, but waits for the one reply frame
    /// when the agent advertises `operationAcks`: an `error` frame fails the call with the guest's
    /// own code, and a matching positive `operation.ack` confirms it. Only agents that have not
    /// advertised acknowledgements use legacy delivery. Silence from a negotiated agent is
    /// unconfirmed delivery, especially for clipboard writes that precede a paste shortcut.
    @discardableResult
    private func sendAcknowledged(
        _ message: Data,
        replyTimeout: TimeInterval = VeilHostClient.operationAckTimeoutSeconds
    ) async throws -> OperationAcknowledgement? {
        try Task.checkCancellation()
        let dispatchKey = operationDispatchKey(for: message)
        await operationDispatchGate.acquire(key: dispatchKey)
        do {
            try Task.checkCancellation()
            guard operationAckCapability.isEnabled else {
                _ = try await transport.send(message, expectedReplies: 0)
                await operationDispatchGate.release(key: dispatchKey)
                return nil
            }

            // Input events have no ID in the legacy protocol. Add one only to the negotiated
            // wire envelope, preserving the public event models and older-agent delivery.
            guard var envelope = try JSONSerialization.jsonObject(with: message) as? [String: Any] else {
                throw VeilHostError.missingReply("Operation must be a protocol message object.")
            }
            let existingRequestId = envelope["requestId"] as? String
            let requestId = existingRequestId.flatMap { $0.isEmpty ? nil : $0 }
                ?? "req_operation_\(UUID().uuidString)"
            envelope["requestId"] = requestId
            let acknowledgedMessage = try JSONSerialization.data(withJSONObject: envelope)
            let replies = try await transport.send(
                acknowledgedMessage,
                expectedReplies: 1,
                replyTimeout: replyTimeout
            )
            try Task.checkCancellation()

            if let error = replies
                .compactMap({ try? decoder.decode(ErrorResponse.self, from: $0) })
                .first(where: { $0.type == .error && ($0.requestId == nil || $0.requestId == requestId) }) {
                throw VeilHostError.agentError(code: error.code, message: error.message)
            }
            guard replies.count == 1,
                  let reply = replies.first,
                  let acknowledgement = try? decoder.decode(OperationAcknowledgement.self, from: reply),
                  acknowledgement.type == MessageType.operationAck.rawValue,
                  acknowledgement.requestId == requestId,
                  acknowledgement.accepted else {
                throw VeilHostError.missingReply("Windows did not confirm the operation. Check the app before trying again.")
            }
            await operationDispatchGate.release(key: dispatchKey)
            return acknowledgement
        } catch {
            await operationDispatchGate.release(key: dispatchKey)
            throw error
        }
    }

    /// Returns the ordering lane for a short-lived operation. Window-scoped operations can
    /// progress independently; clipboard and any malformed/internal payload remain on a
    /// conservative global lane because they do not identify a mirrored app window.
    private func operationDispatchKey(for message: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: message) as? [String: Any],
              let windowId = object["windowId"] as? String,
              !windowId.isEmpty else {
            return "global"
        }
        return "window:\(windowId)"
    }

    public func loadOverview() async throws -> HostOverview {
        let health = try await loadHealth()

        let appList: AppListResponse = try await request(
            AppListRequest(requestId: "req_apps")
        )

        return HostOverview(health: health, apps: appList.apps)
    }

    /// Like `request(_:)`, but surfaces a structured guest `error` reply as `VeilHostError.agentError`
    /// instead of a decoding failure, so the caller can log what the guest actually said.
    private func requestRejectingErrors<Request: Encodable, Response: Decodable>(
        _ message: Request,
        context: String
    ) async throws -> Response {
        let replies = try await transport.send(encoder.encode(message), expectedReplies: 1)
        if let error = replies
            .compactMap({ try? decoder.decode(ErrorResponse.self, from: $0) })
            .first(where: { $0.type == .error }) {
            throw VeilHostError.agentError(code: error.code, message: error.message)
        }

        guard let data = replies.first else {
            throw VeilHostError.missingReply(context)
        }

        return try decoder.decode(Response.self, from: data)
    }

    private func request<Request: Encodable, Response: Decodable>(_ message: Request) async throws -> Response {
        try Task.checkCancellation()
        let replies = try await transport.send(encoder.encode(message), expectedReplies: 1,
            replyTimeout: Self.requestReplyTimeoutSeconds
        )
        try Task.checkCancellation()
        guard let data = replies.first else {
            throw VeilHostError.missingReply("expected one response")
        }

        return try decoder.decode(Response.self, from: data)
    }

    private func firstFrame(
        from eventSource: any HostEventSource,
        windowId: String,
        minimumSequenceExclusive: Int? = nil,
        timeoutNanoseconds: UInt64
    ) async throws -> WindowFrameEvent {
        try await withThrowingTaskGroup(of: WindowFrameEvent.self) { group in
            group.addTask {
                for try await message in eventSource.eventMessages() {
                    let envelope = try decoder.decode(ProtocolMessageEnvelope.self, from: message)
                    guard envelope.type == .windowFrame else {
                        continue
                    }

                    let frame = try decoder.decode(WindowFrameEvent.self, from: message)
                    if frame.windowId == windowId,
                       minimumSequenceExclusive.map({ frame.sequence > $0 }) ?? true {
                        return frame
                    }
                }

                throw WindowsAppWindowProofError.frameTimeout(windowId: windowId)
            }

            group.addTask {
                try await Task.sleep(nanoseconds: timeoutNanoseconds)
                throw WindowsAppWindowProofError.frameTimeout(windowId: windowId)
            }

            guard let frame = try await group.next() else {
                throw WindowsAppWindowProofError.frameTimeout(windowId: windowId)
            }
            group.cancelAll()
            return frame
        }
    }

    private func firstNotification(
        from eventSource: any HostEventSource,
        timeoutNanoseconds: UInt64
    ) async throws -> WindowsNotificationReceivedEvent {
        try await withThrowingTaskGroup(of: WindowsNotificationReceivedEvent.self) { group in
            group.addTask {
                for try await message in eventSource.eventMessages() {
                    let envelope = try decoder.decode(ProtocolMessageEnvelope.self, from: message)
                    guard envelope.type == .notificationReceived else {
                        continue
                    }

                    return try decoder.decode(WindowsNotificationReceivedEvent.self, from: message)
                }

                throw WindowsNotificationProofError.notificationTimeout
            }

            group.addTask {
                try await Task.sleep(nanoseconds: timeoutNanoseconds)
                throw WindowsNotificationProofError.notificationTimeout
            }

            guard let notification = try await group.next() else {
                throw WindowsNotificationProofError.notificationTimeout
            }
            group.cancelAll()
            return notification
        }
    }

    private func requestIdSuffix(for windowId: String) -> String {
        windowId.map { character in
            character.isLetter || character.isNumber ? character : "_"
        }
        .map(String.init)
        .joined()
    }

    private static func proofClickPoint(for bounds: WindowBounds) -> (x: Int, y: Int) {
        let maxX = max(bounds.width - 1, 1)
        let maxY = max(bounds.height - 1, 1)
        return (
            x: min(max(240, 1), maxX),
            y: min(max(130, 1), maxY)
        )
    }

    public static func keyInputs(windowId: String, text: String) throws -> [InputKeyEvent] {
        var inputs: [InputKeyEvent] = []
        for scalar in text.unicodeScalars {
            let value = scalar.value
            guard (65...90).contains(value) || (97...122).contains(value) || (48...57).contains(value) else {
                throw WindowsAppCoherenceProofError.unsupportedProofText(text)
            }

            let key = String(scalar).lowercased()
            let virtualKey: Int
            if (97...122).contains(value) {
                virtualKey = Int(value - 32)
            } else {
                virtualKey = Int(value)
            }

            inputs.append(InputKeyEvent(windowId: windowId, event: "keyDown", key: key, windowsVirtualKey: virtualKey))
            inputs.append(InputKeyEvent(windowId: windowId, event: "keyUp", key: key, windowsVirtualKey: virtualKey))
        }

        return inputs
    }

    private static func errorMessage(for error: any Error) -> String {
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription {
            return description
        }

        return String(describing: error)
    }

    private static func elapsedSeconds(since date: Date) -> Int {
        max(0, Int(Date().timeIntervalSince(date).rounded(.up)))
    }
}
