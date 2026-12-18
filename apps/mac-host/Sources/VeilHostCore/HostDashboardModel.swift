import CoreGraphics
import Foundation
import Observation

@MainActor
@Observable
public final class HostDashboardModel {
    /// Where the agent is reached now; see ``GuestAgentEndpoint``. Not always port 18444.
    nonisolated public static var defaultAgentEndpoint: String {
        GuestAgentEndpoint.current()
    }

    public internal(set) var phase: HostDashboardPhase = .idle
    public internal(set) var health: AgentHealthResponse?
    @ObservationIgnored var lastSentImeMode: (mode: GuestImeMode, connection: String?)?
    public internal(set) var apps: [WindowsApp] = []
    public internal(set) var lastLaunch: NotepadLaunchResult?
    /// Tracked guest windows. Like `mirrorSessions`, a change that only moves or resizes a window is
    /// published with the batched frame bookkeeping instead of at once: a live resize reports new bounds
    /// several times a second, and each report re-rendered the launcher and the menu bar menu.
    public internal(set) var activeWindows: [WindowCreatedEvent] {
        get {
            _ = activeWindowsRevision
            return activeWindowStorage
        }
        set {
            activeWindowStorage = newValue
            activeWindowsRevision &+= 1
        }
    }
    @ObservationIgnored var activeWindowStorage: [WindowCreatedEvent] = []
    var activeWindowsRevision = 0
    /// Mirrored windows. Structural changes notify observers at once; per-frame bookkeeping is written to
    /// `mirrorSessionStorage` directly and published at most every `frameChurnPublishInterval`.
    ///
    /// Every frame used to invalidate every view that read this array. The launcher's status report and the
    /// menu bar menu then recomputed on the main thread for each frame, about 200 ms apiece while an app was
    /// redrawing, and mouse input to the mirrored app queued behind them. The mirrored window itself is
    /// redrawn per frame by its presenter and does not need the notification.
    public internal(set) var mirrorSessions: [WindowMirrorSession] {
        get {
            _ = mirrorSessionsRevision
            return mirrorSessionStorage
        }
        set {
            mirrorSessionStorage = newValue
            mirrorSessionsRevision &+= 1
        }
    }
    @ObservationIgnored var mirrorSessionStorage: [WindowMirrorSession] = []
    var mirrorSessionsRevision = 0
    @ObservationIgnored var frameChurnPublishPending = false
    static let frameChurnPublishInterval: Duration = .milliseconds(500)
    public internal(set) var errorMessage: String?
    /// The guest display size from the last accepted display resize. Nil until one succeeds, since the agent
    /// does not report the size it booted with.
    public internal(set) var guestDisplaySize: GuestDisplaySize?
    /// Called with where each applied mirrored-window mouse event put the guest cursor, so the app can move
    /// QEMU's tablet there; see `QEMUTabletPositionSync`.
    /// True when Windows' clock is off and cannot be corrected until the user approves, once, the task that
    /// does it (`time.sync.repair.request`). Set after each guest state sync.
    public internal(set) var guestClockNeedsRepair = false
    /// How far the guest clock is from the Mac's while `guestClockNeedsRepair`, as the agent last said.
    public internal(set) var guestClockSkewMilliseconds: Int?
    @ObservationIgnored public var onGuestPointerMoved: (@MainActor (GuestPointerPosition) -> Void)?
    /// Carries input to windows the agent cannot reach, such as an installer run as administrator; see
    /// `HardwareInputTranslator`. Nil where there is no virtual hardware to send through.
    @ObservationIgnored public var hardwareInput: (any GuestHardwareInputSending)?
    @ObservationIgnored var hardwareInputTranslator = HardwareInputTranslator()
    @ObservationIgnored var pendingMirrorResizes: [String: PendingMirrorResize] = [:]
    @ObservationIgnored var mirrorResizesInFlight: Set<String> = []
    /// The most recent refused drag-and-drop, so a surface can react to the kind of refusal without
    /// matching on the prose in ``errorMessage``.
    public internal(set) var lastFileDropRefusal: WindowsAppFileDropRefusal?
    /// Windows whose frame stream is paused because nothing on screen can show it, currently minimized ones.
    ///
    /// Held here rather than as a field on `WindowMirrorSession` because that type is `Codable`, and a
    /// non-optional property added to it would make previously encoded JSON fail to decode.
    var pausedFrameStreamWindowIds: Set<String> = []
    /// True once the guest has answered `window.list.request` on the current event connection, which only
    /// an agent that reports every app window does. Known from the connection itself, because the agent's
    /// health can still be the previous agent's when its first windows arrive.
    var guestAnnouncesDesktopWindows = false
    /// True while Veil types a command into the Windows Run dialog, which takes the keyboard for as long as
    /// the typing lasts. Anything the host sends that makes another window the foreground one sends the rest
    /// of the command there: a focus request, a click or a key meant for a mirrored window, or a new Mac
    /// window whose order Windows is then made to follow. On the live guest, two characters of a command
    /// ended up in an open Notepad document. So while this is set the host does not show new guest windows
    /// and does not focus, resize, or send input to mirrored ones. It asks for the open windows again
    /// afterwards.
    public var defersNewGuestWindows = false
    /// Serializes minimize/restore transitions per HWND. AppKit can deliver a restore before the guest has
    /// acknowledged the preceding unsubscribe; keeping the tail here preserves unsubscribe -> subscribe order
    /// and prevents a fast visibility toggle from leaving a visible window paused forever.
    @ObservationIgnored var frameStreamVisibilityTasks: [String: Task<Bool, Never>] = [:]
    @ObservationIgnored var frameStreamVisibilityOperationIDs: [String: UUID] = [:]
    @ObservationIgnored var pendingFrameStreamVisibility: [String: Bool] = [:]
    /// Prevents a binary-channel recovery signal and the periodic stale sweep from restarting one HWND
    /// concurrently. The guest stream has one owner per window; overlapping unsubscribe/subscribe pairs
    /// can otherwise let an older completion retire the newer stream.
    var frameStreamRestartInFlightWindowIds: Set<String> = []
    /// Guest events cross into things the user owns — the pasteboard and Notification Center — and the guest
    /// controls both their content and their timing. Bounding one message does nothing about a megabyte every
    /// ten milliseconds.
    var guestClipboardRateLimiter = GuestEventRateLimiter.guestClipboard
    var guestNotificationRateLimiter = GuestEventRateLimiter.guestNotifications
    public internal(set) var connectionMode: HostConnectionMode = .agent
    public internal(set) var connectionDetail: String?
    public internal(set) var agentDiagnostic: AgentConnectionDiagnostic?
    public internal(set) var latestAgentWait: AgentConnectionWaitReport?
    public internal(set) var pendingLaunchAppId: String?
    public internal(set) var clipboardSequence = 0
    public internal(set) var latestGuestClipboardText: String?
    /// The latest verified guest image. Its hash is what lets a later ⌘V of the same picture be
    /// recognised as Windows' own content rather than a new copy.
    public internal(set) var latestGuestClipboardImage: ClipboardImagePayload?
    /// The latest checked guest file copy, not yet copied to the Mac. The shell copies it out of the shared
    /// folder only while Veil is active; see ``ClipboardGuestFiles``.
    public internal(set) var latestGuestClipboardFiles: ClipboardGuestFilesPlan?
    public internal(set) var lastGuestClipboardSequence = 0
    /// The pasteboard change count and guest sequence of the last guest files the shell wrote to the Mac
    /// pasteboard. While both still match, Windows' clipboard already holds those files, so a ⌘V into Windows
    /// pastes them without copying them back into the share.
    public var guestFilesPasteboardMarker: GuestFilesPasteboardMarker?
    public internal(set) var latestWindowsNotifications: [WindowsNotificationReceivedEvent] = []
    public internal(set) var restorableAppIds: [String] = []
    public internal(set) var restorableAppWindowCounts: [String: Int] = [:]
    public internal(set) var hasOpenedAppWindowThisSession = false
    public var selectedAppId: String?
    public var restorableWindowCount: Int {
        // The ordinary product path restores one macOS window per app. Counts from older
        // sessions are migration/diagnostic input, not a user-visible restore queue.
        restorableAppIds.count
    }

    let service: any HostDashboardService
    let restoreIntentStore: any WindowRestoreIntentStore
    let pendingLaunchIntentStore: any PendingLaunchIntentStore
    /// Holds the authoritative full-window image per mirrored window.
    ///
    /// `@ObservationIgnored` on purpose: the pixels must not be part of observable value-type state, or
    /// every frame would copy a full-resolution bitmap through the session array. Views observe
    /// `WindowMirrorSession.compositedFrameGeneration` instead and read the image through
    /// `compositedFrameImage(for:)`.
    @ObservationIgnored let frameCompositor: WindowFrameCompositor
    /// Optional throughput/efficiency instrumentation. Absent in normal app runs; supplied by the
    /// measurement command so a bounded diagnostic run can report what the pipeline actually did.
    @ObservationIgnored let framePipelineMetrics: FramePipelineMetrics?
    /// Reads saved app check artifacts; see ``ProofArtifactScanner``.
    @ObservationIgnored let proofArtifactScanner = ProofArtifactScanner()
    @ObservationIgnored var appLaunchTasks: [String: Task<WindowsAppLaunchResult?, Never>] = [:]
    let automaticQuietDelaySeconds = 8
    /// How many windows Veil will adopt for one app from the guest's discovery stream.
    ///
    /// Bounds guest-driven window creation rather than expressing a preference. See
    /// ``shouldAdoptAdditionalWindow(_:)`` for why a bound belongs here but not on the total.
    static let maximumAdoptedWindowsPerApp = 8

    public init(
        service: any HostDashboardService,
        initialApps: [WindowsApp] = [],
        restoreIntentStore: any WindowRestoreIntentStore = JSONWindowRestoreIntentStore(),
        pendingLaunchIntentStore: any PendingLaunchIntentStore = JSONPendingLaunchIntentStore(),
        frameCompositor: WindowFrameCompositor = WindowFrameCompositor(),
        framePipelineMetrics: FramePipelineMetrics? = nil
    ) {
        self.service = service
        self.apps = initialApps
        self.selectedAppId = initialApps.first?.id
        self.restoreIntentStore = restoreIntentStore
        self.pendingLaunchIntentStore = pendingLaunchIntentStore
        self.frameCompositor = frameCompositor
        self.framePipelineMetrics = framePipelineMetrics
    }

    public var statusText: String {
        switch phase {
        case .idle:
            "Ready to connect"
        case .loading:
            "Connecting to Windows agent"
        case .connected:
            if let lastLaunch {
                connectionMode == .demo
                    ? "Demo launched \(lastLaunch.window.title)"
                    : "Launched \(lastLaunch.window.title)"
            } else if let health {
                connectionMode == .demo
                    ? "Demo mode: Windows agent unavailable"
                    : "Connected to Windows agent \(health.agentVersion)"
            } else {
                "Connected"
            }
        case .launching:
            "Launching Notepad"
        case .failed:
            errorMessage ?? "Connection failed"
        case .reconnecting:
            "Reconnecting to Windows agent"
        }
    }

    public var selectedApp: WindowsApp? {
        guard let selectedAppId else {
            return nil
        }

        return apps.first { $0.id == selectedAppId }
    }

    public var canLaunchSelectedApp: Bool {
        guard let selectedAppId else {
            return false
        }

        return canLaunchApp(appId: selectedAppId)
    }

    public var canRequestSelectedAppLaunch: Bool {
        guard let selectedAppId else {
            return false
        }

        return canRequestAppLaunch(appId: selectedAppId)
    }

    public var canFulfillPendingLaunch: Bool {
        guard let pendingLaunchAppId else {
            return false
        }

        return canLaunchApp(appId: pendingLaunchAppId)
    }

    public var hasLiveAgentConnection: Bool {
        phase == .connected && connectionMode == .agent && health != nil
    }

    public var canCloseAllMirrorSessions: Bool {
        !mirrorSessions.isEmpty && phase != .loading
    }

    /// Whether an open IME composition can be typed into the guest (`input.text` with `replaceLength`).
    public var supportsTextComposition: Bool {
        hasLiveAgentConnection && health?.capabilities.textComposition == true
    }

    public var canSendHostClipboardText: Bool {
        hasLiveAgentConnection && health?.capabilities.clipboardText == true
    }

    public var canSendHostClipboardImage: Bool {
        hasLiveAgentConnection && health?.capabilities.clipboardImage == true
    }

    public var canSendHostClipboardFiles: Bool {
        hasLiveAgentConnection && health?.capabilities.clipboardFiles == true
    }

    public var canRunAppWindowProof: Bool {
        guard let selectedAppId else {
            return false
        }

        return canLaunchApp(appId: selectedAppId)
            && health?.capabilities.windowCapture == true
    }

    public var canRunCoherenceProof: Bool {
        canRunAppWindowProof
            && health?.capabilities.input == true
            && health?.capabilities.clipboardText == true
    }

    public var canRestoreMirrorSessions: Bool {
        hasLiveAgentConnection
            && !restorableAppIds.isEmpty
            && mirrorSessions.isEmpty
            && phase != .loading
            && phase != .launching
    }

    public var canReconnectRestoreMirrorSessions: Bool {
        !restorableAppIds.isEmpty
            && mirrorSessions.isEmpty
            && phase != .loading
            && phase != .launching
    }

    public var canQuietRuntimeWhenIdle: Bool {
        hasOpenedAppWindowThisSession
            && mirrorSessions.isEmpty
            && hasLiveAgentConnection
            && phase == .connected
    }

    public func canRequestAppLaunch(appId: String) -> Bool {
        apps.contains { $0.id == appId }
            && phase != .loading
            && phase != .launching
            && (!hasLiveAgentConnection || health?.capabilities.appLaunch == true)
    }

    public func canLaunchApp(appId: String) -> Bool {
        canRequestAppLaunch(appId: appId)
            && hasLiveAgentConnection
            && health?.capabilities.appLaunch == true
    }

    public func canFocusMirrorSession(windowId: String) -> Bool {
        phase != .loading
            && !defersNewGuestWindows
            && (
                mirrorSessions.contains { $0.id == windowId }
                    || activeWindows.contains { $0.windowId == windowId }
            )
    }

    public func canCloseMirrorSession(windowId: String) -> Bool {
        phase != .loading
            && (
                mirrorSessions.contains { $0.id == windowId }
                    || activeWindows.contains { $0.windowId == windowId }
            )
    }

    public func canSendInput(to windowId: String) -> Bool {
        mirrorSessions.contains { $0.id == windowId }
            && !defersNewGuestWindows
            && hasLiveAgentConnection
            && health?.capabilities.input == true
    }

    public func canResizeMirrorSession(windowId: String) -> Bool {
        mirrorSessions.contains { $0.id == windowId }
            && !defersNewGuestWindows
            && hasLiveAgentConnection
            && health?.capabilities.windowResize == true
    }

    public var canResizeDisplay: Bool {
        hasLiveAgentConnection && health?.capabilities.displayResize == true
    }

    public var canSetDisplayScale: Bool {
        hasLiveAgentConnection && health?.capabilities.displayScale == true
    }

    /// Sets Windows' display scale, or gives back the user's own when `scalePercent` is nil. Returns the
    /// scale Windows reports afterwards, or nil when the agent cannot or did not change it.
    public func setDisplayScale(scalePercent: Int?) async -> Int? {
        guard canSetDisplayScale else {
            return nil
        }
        do {
            let response = try await service.setDisplayScale(scalePercent: scalePercent)
            VeilLog.window.notice(
                "Guest display scale \(scalePercent.map(String.init) ?? "user", privacy: .public): accepted=\(response.accepted, privacy: .public) now=\(response.scalePercent.map(String.init) ?? "unknown", privacy: .public)"
            )
            return response.accepted ? response.scalePercent : nil
        } catch {
            return nil
        }
    }

    public var canRequestSystemShutdown: Bool {
        hasLiveAgentConnection && health?.capabilities.systemShutdown == true
    }

    /// Asks Windows to shut down through the agent. Returns whether Windows accepted; the caller then
    /// waits for the VM to power off, which can take minutes while Windows installs updates.
    public func requestSystemShutdown() async -> Bool {
        guard canRequestSystemShutdown else {
            return false
        }
        do {
            return try await service.requestSystemShutdown().accepted
        } catch {
            return false
        }
    }

    /// Asks the Windows agent to change the active desktop monitor mode. This is the fallback for
    /// guests whose QEMU RFB server rejects ExtendedDesktopSize.
    @discardableResult
    /// Forgets the guest display size Veil last set, when something else may have changed it, such as the
    /// full desktop view resizing Windows to its window. The next mirrored resize then settles it again.
    public func forgetGuestDisplaySize() {
        guestDisplaySize = nil
    }

    public func resizeDisplay(width: Int, height: Int) async -> DisplayResizeResponse? {
        guard canResizeDisplay,
              DisplayResizeRequest.isPlausible(width: width, height: height) else {
            return nil
        }

        do {
            let response = try await service.resizeDisplay(width: width, height: height)
            if response.accepted {
                guestDisplaySize = GuestDisplaySize(
                    width: response.width ?? width,
                    height: response.height ?? height
                )
            }
            return response
        } catch {
            // Display fallback is best effort. The RFB surface already has a truthful aspect-fit
            // fallback, so a guest API refusal must not tear down the host dashboard connection.
            return nil
        }
    }

}
