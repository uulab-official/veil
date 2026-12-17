import Foundation
import Testing

@testable import VeilHostCore

@Suite("Host dashboard model")
struct HostDashboardModelTests {
    @Test("retains the bootstrap app catalog when the live agent is unavailable")
    @MainActor
    func retainsBootstrapCatalogAcrossConnectionFailure() async {
        let service = FakeDashboardService(
            error: HostDashboardServiceError.agentEndpointUnavailable(
                endpoint: "ws://127.0.0.1:18444",
                detail: "Connection refused",
                nextActions: []
            )
        )
        let model = HostDashboardModel(
            service: service,
            initialApps: [.notepad]
        )

        await model.load()

        #expect(model.apps.map(\.id) == ["winapp_notepad"])
        #expect(model.selectedAppId == "winapp_notepad")
        #expect(model.canRequestSelectedAppLaunch)
    }

    @Test("shuts Windows down through the agent only when it reports the capability")
    @MainActor
    func systemShutdownFollowsCapability() async {
        let older = FakeDashboardService()
        let olderModel = HostDashboardModel(service: older)
        await olderModel.load()
        #expect(await olderModel.requestSystemShutdown() == false)
        #expect(older.shutdownRequests == 0)

        let current = FakeDashboardService()
        current.health.capabilities.systemShutdown = true
        let currentModel = HostDashboardModel(service: current)
        await currentModel.load()
        #expect(await currentModel.requestSystemShutdown())
        #expect(current.shutdownRequests == 1)
    }

    @Test("loads agent overview into dashboard state")
    @MainActor
    func loadsAgentOverview() async throws {
        let service = FakeDashboardService()
        let model = HostDashboardModel(service: service)

        await model.load()

        #expect(model.phase == .connected)
        #expect(model.health?.agentVersion == "0.1.0")
        #expect(model.apps.map(\.id) == ["winapp_notepad"])
        #expect(model.selectedAppId == "winapp_notepad")
        #expect(model.selectedApp?.name == "Notepad")
        #expect(model.canLaunchSelectedApp)
        #expect(model.statusText == "Connected to Windows agent 0.1.0")
        #expect(model.connectionMode == .agent)
        #expect(model.hasLiveAgentConnection)
        #expect(model.agentDiagnostic?.status == .connected)
        #expect(model.guestAgentInstallEvidence?.kind == .guestAgent)
        #expect(model.guestAgentInstallEvidence?.isInstalled == true)
        #expect(model.errorMessage == nil)
    }

    @Test("one-screen hero readiness follows supported primary action ids")
    @MainActor
    func oneScreenHeroReadinessFollowsSupportedPrimaryActionIds() {
        let model = HostDashboardModel(service: FakeDashboardService())
        let launcherVisibility = WindowsAppRuntimeLauncherVisibilityStatus(
            isEnabled: true,
            canOpenMainWindow: true,
            shouldHideMainWindow: false,
            keepsDockMenuAvailable: true,
            recommendedAction: "show-launcher",
            reason: "Launcher visible."
        )
        let visibleSurfacePolicy = WindowsAppRuntimeVisibleSurfacePolicyStatus(
            isEnabled: true,
            primarySurface: "launcher",
            expectedVisibleSurfaceCount: 1,
            shouldHideLauncher: false,
            keepsRecoveryDisplayManual: true,
            reason: "Launcher surface."
        )
        let macWindowIntegration = WindowsAppRuntimeMacWindowIntegrationStatus(
            isEnabled: true,
            acceptsGuestWindowEvents: false,
            opensMacWindowsAutomatically: true,
            hidesLauncherWhenMirroring: false,
            mirroredWindowCount: 0,
            foregroundableWindowCount: 0,
            pendingFrameWindowCount: 0,
            streamingWindowCount: 0,
            freshFrameWindowCount: 0,
            delayedFrameWindowCount: 0,
            staleFrameWindowCount: 0,
            reason: "Waiting."
        )
        let menuBarIntegration = WindowsAppRuntimeMenuBarIntegrationStatus(
            isEnabled: true,
            statusTitle: "Ready",
            symbolName: "play.rectangle",
            primaryActionId: "windowsApps.launchSelected",
            primaryActionTitle: "Open App",
            primaryActionAvailable: true,
            canOpenMainWindow: true,
            canBringWindowsAppsForward: false,
            canRestorePreviousApps: false,
            canReconnectPreviousApps: false,
            canLaunchSelectedApp: true,
            canFulfillPendingLaunch: false
        )

        let supported = model.oneScreenUXStatus(
            launcherVisibility: launcherVisibility,
            visibleSurfacePolicy: visibleSurfacePolicy,
            macWindowIntegration: macWindowIntegration,
            menuBarIntegration: menuBarIntegration,
            primaryNextAction: WindowsAppRuntimePrimaryNextActionStatus(
                id: "closeOrRestore",
                title: "Close Apps",
                source: "releaseGate",
                isAvailable: true,
                runsInApp: true,
                actionId: "windowsApps.closeAll",
                command: "veil-vmctl app-runtime-action --json --action close-all",
                reason: "Close all app windows."
            )
        )
        let unsupported = model.oneScreenUXStatus(
            launcherVisibility: launcherVisibility,
            visibleSurfacePolicy: visibleSurfacePolicy,
            macWindowIntegration: macWindowIntegration,
            menuBarIntegration: menuBarIntegration,
            primaryNextAction: WindowsAppRuntimePrimaryNextActionStatus(
                id: "futureAction",
                title: "Future Action",
                source: "releaseGate",
                isAvailable: true,
                runsInApp: true,
                actionId: "runtime.futureAction",
                command: "veil-vmctl app-runtime-action --json --action future",
                reason: "Future app action."
            )
        )

        #expect(supported.heroRunsPrimaryAction)
        #expect(unsupported.heroRunsPrimaryAction == false)

        let packageIdentitySupported = model.oneScreenUXStatus(
            launcherVisibility: launcherVisibility,
            visibleSurfacePolicy: visibleSurfacePolicy,
            macWindowIntegration: macWindowIntegration,
            menuBarIntegration: menuBarIntegration,
            primaryNextAction: WindowsAppRuntimePrimaryNextActionStatus(
                id: "openWindowsApp",
                title: "Prepare Identity",
                source: "releaseGate",
                isAvailable: true,
                runsInApp: true,
                actionId: "runtime.prepareSparsePackage",
                command: "veil-vmctl app-runtime-action --json --action prepare-sparse-package --wait-seconds 120",
                reason: "Prepare package identity before Daily Use checks."
            )
        )

        #expect(packageIdentitySupported.heroRunsPrimaryAction)

        let releaseGate = WindowsAppRuntimeReleaseGateStatus(
            requiredStepCount: 1,
            passingStepCount: 0,
            isPassing: false,
            recommendedAction: "closeOrRestore",
            steps: [],
            screenshotSlots: [],
            reason: "One app-flow step remains."
        )
        let supportedPrimaryNextAction = WindowsAppRuntimePrimaryNextActionStatus(
            id: "closeOrRestore",
            title: "Close Apps",
            source: "releaseGate",
            isAvailable: true,
            runsInApp: true,
            actionId: "windowsApps.closeAll",
            command: "veil-vmctl app-runtime-action --json --action close-all",
            reason: "Close all app windows."
        )
        let supportedOnboarding = model.launchOnboardingStatus(
            releaseGate: releaseGate,
            primaryNextAction: supportedPrimaryNextAction,
            oneScreenUX: supported
        )
        let unsupportedOnboarding = model.launchOnboardingStatus(
            releaseGate: releaseGate,
            primaryNextAction: WindowsAppRuntimePrimaryNextActionStatus(
                id: "futureAction",
                title: "Future Action",
                source: "releaseGate",
                isAvailable: true,
                runsInApp: true,
                actionId: "runtime.futureAction",
                command: "veil-vmctl app-runtime-action --json --action future",
                reason: "Future app action."
            ),
            oneScreenUX: unsupported
        )

        #expect(supportedOnboarding.state == "continue-in-app")
        #expect(supportedOnboarding.canContinueInApp)
        #expect(supportedOnboarding.primaryActionId == "windowsApps.closeAll")

        let packageIdentityOnboarding = model.launchOnboardingStatus(
            releaseGate: releaseGate,
            primaryNextAction: WindowsAppRuntimePrimaryNextActionStatus(
                id: "openWindowsApp",
                title: "Prepare Identity",
                source: "releaseGate",
                isAvailable: true,
                runsInApp: true,
                actionId: "runtime.prepareSparsePackage",
                command: "veil-vmctl app-runtime-action --json --action prepare-sparse-package --wait-seconds 120",
                reason: "Prepare package identity before Daily Use checks."
            ),
            oneScreenUX: packageIdentitySupported
        )
        #expect(packageIdentityOnboarding.state == "continue-in-app")
        #expect(packageIdentityOnboarding.canContinueInApp)
        #expect(packageIdentityOnboarding.currentStepDetail == "Prepare Windows app identity, then continue Daily Use checks from Veil.")

        #expect(unsupportedOnboarding.state == "external-check")
        #expect(unsupportedOnboarding.canContinueInApp == false)
    }

    @Test("marks phase failed and keeps recovery diagnostics when waiting for the live agent times out")
    @MainActor
    func waitForLiveAgentConnectionMarksPhaseFailedWhenUnavailable() async throws {
        let service = FakeDashboardService()
        let model = HostDashboardModel(service: service)

        let report = await model.waitForLiveAgentConnection(timeoutSeconds: 1)

        #expect(report.status == .unavailable)
        #expect(model.latestAgentWait == report)
        #expect(model.phase == .failed)
        #expect(model.errorMessage != nil)
        #expect(model.agentDiagnostic?.status == .unavailable)
    }

    @Test("says what to do when what answered on the agent port was refused")
    @MainActor
    func loadKeepsTheStepsForARefusedConnection() async throws {
        let service = FakeDashboardService()
        service.error = GuestAgentAccessError.agentProofInvalid
        let model = HostDashboardModel(service: service)

        await model.load()

        #expect(model.phase == .failed)
        #expect(model.errorMessage == GuestAgentAccessError.agentProofInvalid.errorDescription)
        #expect(model.agentDiagnostic?.status == .unavailable)
        #expect(model.agentDiagnostic?.nextActions.first?.hasPrefix("Restart Windows from Veil.") == true)
        #expect(model.agentDiagnostic?.nextActions.contains { $0.contains(".cmd") } == false)
    }

    @Test("reloads overview after waiting for a live agent connection")
    @MainActor
    func waitForLiveAgentConnectionReloadsOverviewAfterConnection() async throws {
        let service = FakeDashboardService(
            agentWaitReport: AgentConnectionWaitReport(
                endpoint: "ws://127.0.0.1:18444",
                status: .connected,
                waitedSeconds: 1,
                attempts: 2,
                connectedAt: Date(timeIntervalSince1970: 1_000),
                diagnostic: .connected(endpoint: "ws://127.0.0.1:18444", health: .fixture),
                nextActions: [
                    "Run `veil-vmctl app-runtime-status --json` to inspect app launch readiness."
                ]
            )
        )
        let model = HostDashboardModel(service: service)

        let report = await model.waitForLiveAgentConnection(endpoint: "ws://127.0.0.1:18444", timeoutSeconds: 5)

        #expect(report.status == .connected)
        #expect(model.latestAgentWait == report)
        #expect(model.agentDiagnostic?.status == .connected)
        #expect(model.hasLiveAgentConnection)
        #expect(service.loadCount == 1)
    }

    @Test("stores Notepad launch result")
    @MainActor
    func storesNotepadLaunchResult() async throws {
        let service = FakeDashboardService()
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()

        #expect(model.phase == .connected)
        #expect(model.lastLaunch?.launch.processId == 4912)
        #expect(model.lastLaunch?.window.windowId == "hwnd:0003029A")
        #expect(model.activeWindows.map(\.windowId) == ["hwnd:0003029A"])
        #expect(model.mirrorSessions.map(\.id) == ["hwnd:0003029A"])
        #expect(model.mirrorSessions.first?.captureState == .unavailable)
        #expect(model.selectedAppId == "winapp_notepad")
        #expect(model.canLaunchSelectedApp)
        #expect(model.statusText == "Launched Untitled - Notepad")
    }

    @Test("stores a pending capture mirror session when the live agent supports capture")
    @MainActor
    func storesPendingCaptureMirrorSessionWhenAgentSupportsCapture() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()

        let session = try #require(model.mirrorSessions.first)
        #expect(session.id == "hwnd:0003029A")
        #expect(session.window.title == "Untitled - Notepad")
        #expect(session.connectionMode == .agent)
        #expect(session.captureState == .pending)
        #expect(service.frameSubscriptions == ["hwnd:0003029A"])
    }

    @Test("only offers mirrored resize when the live agent advertises support")
    @MainActor
    func onlyOffersMirroredResizeWhenAgentAdvertisesSupport() async throws {
        let legacyModel = HostDashboardModel(service: FakeDashboardService(health: .captureReady))
        await legacyModel.launchNotepad()
        #expect(legacyModel.canResizeMirrorSession(windowId: "hwnd:0003029A") == false)

        var currentHealth = AgentHealthResponse.captureReady
        currentHealth.capabilities.windowResize = true
        let currentModel = HostDashboardModel(service: FakeDashboardService(health: currentHealth))
        await currentModel.launchNotepad()
        #expect(currentModel.canResizeMirrorSession(windowId: "hwnd:0003029A"))
    }

    @Test("routes a mirrored resize through the negotiated agent service")
    @MainActor
    func routesMirroredResizeThroughNegotiatedAgentService() async throws {
        var health = AgentHealthResponse.captureReady
        health.capabilities.windowResize = true
        let service = FakeDashboardService(health: health)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        let response = await model.resizeMirrorSession(
            windowId: "hwnd:0003029A",
            width: 1440,
            height: 900
        )

        #expect(response?.accepted == true)
        #expect(service.resizedWindowRequests.map { $0.windowId } == ["hwnd:0003029A"])
        #expect(service.resizedWindowRequests.map { $0.width } == [1440])
        #expect(service.resizedWindowRequests.map { $0.height } == [900])
    }

    @Test("grows the guest display before a mirrored window outgrows it")
    @MainActor
    func growsGuestDisplayBeforeMirroredWindowOutgrowsIt() async throws {
        var health = AgentHealthResponse.captureReady
        health.capabilities.windowResize = true
        health.capabilities.displayResize = true
        let service = FakeDashboardService(health: health)
        let model = HostDashboardModel(service: service)
        await model.launchNotepad()

        _ = await model.resizeMirrorSession(
            windowId: "hwnd:0003029A",
            width: 1963,
            height: 1177,
            macScreenWidth: 2048,
            macScreenHeight: 1280
        )
        _ = await model.resizeMirrorSession(
            windowId: "hwnd:0003029A",
            width: 1182,
            height: 708,
            macScreenWidth: 2048,
            macScreenHeight: 1280
        )

        #expect(service.resizedDisplayRequests.map { $0.width } == [2048])
        #expect(service.resizedDisplayRequests.map { $0.height } == [1280])
        #expect(model.guestDisplaySize == GuestDisplaySize(width: 2048, height: 1280))
        #expect(service.resizedWindowRequests.map { $0.width } == [1963, 1182])
    }

    @Test("publishes per-frame bookkeeping to observers in batches, not per frame")
    @MainActor
    func batchesFrameChurnNotifications() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)
        await model.launchNotepad()
        let revisionBeforeFrames = model.mirrorSessionsRevision

        model.receiveWindowFrame(.notepadFirstFrame)
        model.receiveWindowFrame(.notepadFirstFrame)

        // Readers see the new frame at once; observers are only told once the batch interval passes.
        #expect(model.mirrorSessions.first?.frameTiming?.receivedFrameCount == 2)
        #expect(model.mirrorSessionsRevision == revisionBeforeFrames)
        // Polled rather than slept for a fixed time: on a loaded CI runner the publish task can run late.
        let deadline = ContinuousClock.now + .seconds(5)
        while model.mirrorSessionsRevision == revisionBeforeFrames, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.mirrorSessionsRevision == revisionBeforeFrames + 1)
    }

    @Test("stores the latest frame on the matching mirror session")
    @MainActor
    func storesLatestFrameOnMatchingMirrorSession() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        model.receiveWindowFrame(.notepadFirstFrame)

        let session = try #require(model.mirrorSessions.first)
        #expect(session.captureState == .streaming)
        #expect(session.latestFrame?.windowId == "hwnd:0003029A")
        #expect(session.latestFrame?.frameId == "frame_000001")
        #expect(session.latestFrame?.sequence == 1)
        #expect(session.latestFrame?.format == "png")
        #expect(session.latestFrame?.encodedData.hasPrefix("iVBOR") == true)
        #expect(session.frameTiming?.receivedFrameCount == 1)
        #expect(session.frameTiming?.latestFrameIntervalMilliseconds == nil)
    }

    @Test("repeated window discovery refreshes metadata without erasing the live frame")
    @MainActor
    func repeatedWindowDiscoveryPreservesLiveFrameState() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        let receivedAt = Date(timeIntervalSince1970: 1_000)
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: receivedAt)
        let duplicate = try JSONEncoder.veilProtocol.encode(WindowCreatedEvent.notepad)

        let result = try await model.receiveProtocolMessage(duplicate)

        #expect(result == .handledWindowCreated(windowId: "hwnd:0003029A"))
        let session = try #require(model.mirrorSessions.first)
        #expect(session.captureState == .streaming)
        #expect(session.latestFrame == .notepadFirstFrame)
        #expect(session.frameTiming?.firstFrameReceivedAt == receivedAt)
        #expect(session.frameTiming?.receivedFrameCount == 1)
        #expect(session.frameStreamRestartCount == 0)
        // Reconnect discovery still reattaches the guest stream, but it must not destroy the host's
        // usable picture while that acknowledgement and next key frame are in flight.
        #expect(service.frameSubscriptions == ["hwnd:0003029A", "hwnd:0003029A"])
    }

    @Test("repeated discovery does not resume a deliberately paused window")
    @MainActor
    func repeatedWindowDiscoveryKeepsPausedStreamPaused() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        #expect(await model.pauseFrameStream(windowId: "hwnd:0003029A"))
        let duplicate = try JSONEncoder.veilProtocol.encode(WindowCreatedEvent.notepad)

        let result = try await model.receiveProtocolMessage(duplicate)

        #expect(result == .handledWindowCreated(windowId: "hwnd:0003029A"))
        #expect(model.isFrameStreamPaused(windowId: "hwnd:0003029A"))
        #expect(service.frameSubscriptions == ["hwnd:0003029A"])
        #expect(service.frameUnsubscriptions == ["hwnd:0003029A"])
    }

    @Test("records frame timing and cadence for mirrored windows")
    @MainActor
    func recordsFrameTimingAndCadenceForMirroredWindows() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)
        let firstFrameAt = Date(timeIntervalSince1970: 1_000)
        let secondFrameAt = Date(timeIntervalSince1970: 1_000.125)

        await model.launchNotepad()
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: firstFrameAt)
        model.receiveWindowFrame(.notepadSecondFrame, receivedAt: secondFrameAt)

        let session = try #require(model.mirrorSessions.first)
        #expect(session.latestFrame?.frameId == "frame_000002")
        #expect(session.frameTiming?.firstFrameReceivedAt == firstFrameAt)
        #expect(session.frameTiming?.latestFrameReceivedAt == secondFrameAt)
        #expect(session.frameTiming?.latestFrameIntervalMilliseconds == 125)
        #expect(session.frameTiming?.receivedFrameCount == 2)

        let report = model.runtimeStatusReport(generatedAt: Date(timeIntervalSince1970: 1_000.625))
        let windowStatus = try #require(report.mirrorSessions.first)
        #expect(windowStatus.frameStreamStatus == .fresh)
        #expect(windowStatus.latestFrameReceivedAt == secondFrameAt)
        #expect(windowStatus.latestFrameAgeMilliseconds == 500)
        #expect(windowStatus.latestFrameIntervalMilliseconds == 125)
        #expect(windowStatus.frameStreamWaitingAgeMilliseconds == nil)
        #expect(windowStatus.receivedFrameCount == 2)
        #expect(windowStatus.frameStreamRecommendedAction == "none")
        #expect(windowStatus.frameStreamRestartCount == 0)
        #expect(windowStatus.latestFrameStreamRestartedAt == nil)
        #expect(windowStatus.frameStreamRecoveryEscalated == false)
        #expect(windowStatus.frameStreamReopenEscalated == false)
        #expect(report.macWindowIntegration.freshFrameWindowCount == 1)
        #expect(report.macWindowIntegration.delayedFrameWindowCount == 0)
        #expect(report.macWindowIntegration.staleFrameWindowCount == 0)
        #expect(report.macWindowIntegration.frameLatencyHealth == "healthy")
        #expect(report.macWindowIntegration.frameLatencyBudgetMilliseconds == 1_000)
        #expect(report.macWindowIntegration.frameStaleTimeoutMilliseconds == 5_000)
        #expect(report.macWindowIntegration.slowestFrameWindowId == "hwnd:0003029A")
        #expect(report.macWindowIntegration.slowestFrameWindowTitle == "Untitled - Notepad")
        #expect(report.macWindowIntegration.slowestFrameAgeMilliseconds == 500)
        #expect(report.macWindowIntegration.frameLatencyRecommendedAction == "none")
    }

    @Test("reports stale frame streams and exposes restart action")
    @MainActor
    func reportsStaleFrameStreamsAndRestartAction() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)
        let frameAt = Date(timeIntervalSince1970: 1_000)

        await model.launchNotepad()
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: frameAt)

        let report = model.runtimeStatusReport(generatedAt: Date(timeIntervalSince1970: 1_006.250))
        let windowStatus = try #require(report.mirrorSessions.first)
        let restartAction = try #require(report.actions.first { $0.id == "windowsApps.restartFrameStream" })
        let maintainAction = try #require(report.actions.first { $0.id == "windowsApps.maintainFrameStreams" })

        #expect(windowStatus.frameStreamStatus == .stale)
        #expect(windowStatus.latestFrameAgeMilliseconds == 6_250)
        #expect(windowStatus.frameStreamRecommendedAction == "restart-frame-subscription")
        #expect(windowStatus.frameStreamRestartCount == 0)
        #expect(windowStatus.frameStreamRecoveryEscalated == false)
        #expect(windowStatus.frameStreamReopenEscalated == false)
        #expect(report.macWindowIntegration.staleFrameWindowCount == 1)
        #expect(report.macWindowIntegration.frameLatencyHealth == "stale")
        #expect(report.macWindowIntegration.slowestFrameWindowId == "hwnd:0003029A")
        #expect(report.macWindowIntegration.slowestFrameAgeMilliseconds == 6_250)
        #expect(report.macWindowIntegration.frameLatencyRecommendedAction == "maintain-frame-streams")
        #expect(restartAction.title == "Restart App Screen")
        #expect(restartAction.isAvailable)
        #expect(maintainAction.title == "Keep App Screens Live")
        #expect(maintainAction.isAvailable)
    }

    @Test("promotes first frame timeout to stale frame stream")
    @MainActor
    func promotesFirstFrameTimeoutToStaleFrameStream() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        let requestedAt = try #require(model.mirrorSessions.first?.frameStreamRequestedAt)
        let report = model.runtimeStatusReport(generatedAt: requestedAt.addingTimeInterval(8.25))
        let windowStatus = try #require(report.mirrorSessions.first)
        let maintainAction = try #require(report.actions.first { $0.id == "windowsApps.maintainFrameStreams" })

        #expect(windowStatus.frameStreamStatus == .stale)
        #expect(windowStatus.frameStreamRequestedAt == requestedAt)
        #expect(windowStatus.frameStreamWaitingAgeMilliseconds == 8_250)
        #expect(windowStatus.latestFrameReceivedAt == nil)
        #expect(windowStatus.latestFrameAgeMilliseconds == nil)
        #expect(windowStatus.receivedFrameCount == 0)
        #expect(windowStatus.frameStreamRecommendedAction == "restart-frame-subscription")
        #expect(report.macWindowIntegration.staleFrameWindowCount == 1)
        #expect(report.macWindowIntegration.frameLatencyHealth == "stale")
        #expect(report.macWindowIntegration.slowestFrameWindowId == "hwnd:0003029A")
        #expect(report.macWindowIntegration.slowestFrameAgeMilliseconds == 8_250)
        #expect(report.macWindowIntegration.frameLatencyRecommendedAction == "maintain-frame-streams")
        #expect(maintainAction.isAvailable)
    }

    @Test("restarts frame subscription for a mirrored window")
    @MainActor
    func restartsFrameSubscriptionForMirroredWindow() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_000))

        let restartedAt = Date(timeIntervalSince1970: 1_001)
        let didRestart = await model.restartFrameSubscription(
            windowId: "hwnd:0003029A",
            restartedAt: restartedAt
        )
        let session = try #require(model.mirrorSessions.first)

        #expect(didRestart)
        #expect(service.frameUnsubscriptions == ["hwnd:0003029A"])
        #expect(service.frameSubscriptions == ["hwnd:0003029A", "hwnd:0003029A"])
        #expect(session.captureState == .pending)
        #expect(session.latestFrame == nil)
        #expect(session.frameTiming == nil)
        #expect(session.frameStreamRequestedAt == restartedAt)
        #expect(session.frameStreamRestartCount == 1)
        #expect(session.latestFrameStreamRestartedAt == restartedAt)
    }

    @Test("drops a mirror session the guest reports as untracked instead of escalating recovery")
    @MainActor
    func dropsMirrorSessionTheGuestReportsAsUntracked() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        _ = try #require(await model.launchNotepad())
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_000))
        // The window disappears after launch, not during the initial subscription.
        service.frameSubscriptionError = VeilHostError.agentError(
            code: "window_not_tracked",
            message: "No tracked window exists for id hwnd:0003029A."
        )

        let didRestart = await model.restartFrameSubscription(
            windowId: "hwnd:0003029A",
            restartedAt: Date(timeIntervalSince1970: 1_001)
        )

        #expect(!didRestart)
        #expect(model.mirrorSessions.isEmpty)
        #expect(model.activeWindows.isEmpty)
        #expect(model.errorMessage == nil)
        #expect(model.phase != .failed)
    }

    @Test("input to a window the guest no longer tracks drops the session without a lost-connection phase")
    @MainActor
    func inputToUntrackedWindowDropsSessionWithoutFailedPhase() async throws {
        let service = FakeDashboardService(
            inputError: VeilHostError.agentError(
                code: "window_not_tracked",
                message: "No tracked window exists for id hwnd:0003029A."
            ),
            health: .inputReady
        )
        let model = HostDashboardModel(service: service)

        _ = try #require(await model.launchNotepad())

        await model.sendMouseInput(
            windowId: "hwnd:0003029A",
            event: "leftDown",
            x: 20,
            y: 30
        )

        #expect(model.mirrorSessions.isEmpty)
        #expect(model.phase != .failed)

        _ = try #require(await model.launchNotepad())
        let typed = await model.sendTextInput(windowId: "hwnd:0003029A", text: "안녕")
        #expect(!typed)
        #expect(model.mirrorSessions.isEmpty)
        #expect(model.phase != .failed)
    }

    @Test("maintenance restarts timed out first frame streams")
    @MainActor
    func maintenanceRestartsTimedOutFirstFrameStreams() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        let requestedAt = try #require(model.mirrorSessions.first?.frameStreamRequestedAt)
        let maintenanceAt = requestedAt.addingTimeInterval(8.25)
        let result = await model.maintainStaleFrameStreams(generatedAt: maintenanceAt)
        let session = try #require(model.mirrorSessions.first)

        #expect(result.didPerformMaintenance)
        #expect(result.reopenedWindows == [])
        #expect(result.recoveredFrameWindowIds == [])
        #expect(result.restartedFrameWindowIds == ["hwnd:0003029A"])
        #expect(service.frameUnsubscriptions == ["hwnd:0003029A"])
        #expect(service.frameSubscriptions == ["hwnd:0003029A", "hwnd:0003029A"])
        #expect(session.captureState == .pending)
        #expect(session.frameTiming == nil)
        #expect(session.frameStreamRequestedAt == maintenanceAt)
        #expect(session.frameStreamRestartCount == 1)
        #expect(session.latestFrameStreamRestartedAt == maintenanceAt)
    }

    @Test("restarts all stale frame subscriptions")
    @MainActor
    func restartsAllStaleFrameSubscriptions() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_000))

        let restartedWindowIds = await model.restartStaleFrameSubscriptions(
            generatedAt: Date(timeIntervalSince1970: 1_006)
        )

        #expect(restartedWindowIds == ["hwnd:0003029A"])
        #expect(service.frameUnsubscriptions == ["hwnd:0003029A"])
        #expect(service.frameSubscriptions == ["hwnd:0003029A", "hwnd:0003029A"])
        #expect(model.mirrorSessions.first?.captureState == .pending)
        #expect(model.mirrorSessions.first?.frameStreamRestartCount == 1)
        #expect(model.mirrorSessions.first?.latestFrameStreamRestartedAt == Date(timeIntervalSince1970: 1_006))
    }

    @Test("escalates frame stream recovery after repeated stale restarts")
    @MainActor
    func escalatesFrameStreamRecoveryAfterRepeatedStaleRestarts() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_000))
        await model.restartFrameSubscription(
            windowId: "hwnd:0003029A",
            restartedAt: Date(timeIntervalSince1970: 1_001)
        )
        model.receiveWindowFrame(.notepadSecondFrame, receivedAt: Date(timeIntervalSince1970: 1_002))
        await model.restartFrameSubscription(
            windowId: "hwnd:0003029A",
            restartedAt: Date(timeIntervalSince1970: 1_003)
        )
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_004))

        let report = model.runtimeStatusReport(generatedAt: Date(timeIntervalSince1970: 1_010))
        let windowStatus = try #require(report.mirrorSessions.first)
        let recoverAction = try #require(report.actions.first { $0.id == "windowsApps.recoverWindowCapture" })

        #expect(windowStatus.frameStreamStatus == .stale)
        #expect(windowStatus.frameStreamRecommendedAction == "recover-window-capture")
        #expect(windowStatus.frameStreamRestartCount == 2)
        #expect(windowStatus.latestFrameStreamRestartedAt == Date(timeIntervalSince1970: 1_003))
        #expect(windowStatus.frameStreamRecoveryEscalated)
        #expect(windowStatus.frameStreamReopenEscalated == false)
        #expect(recoverAction.title == "Recover App Screen")
        #expect(recoverAction.isAvailable)
    }

    @Test("recovers escalated frame capture with focus and resubscribe")
    @MainActor
    func recoversEscalatedFrameCaptureWithFocusAndResubscribe() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_000))
        await model.restartFrameSubscription(
            windowId: "hwnd:0003029A",
            restartedAt: Date(timeIntervalSince1970: 1_001)
        )
        model.receiveWindowFrame(.notepadSecondFrame, receivedAt: Date(timeIntervalSince1970: 1_002))
        await model.restartFrameSubscription(
            windowId: "hwnd:0003029A",
            restartedAt: Date(timeIntervalSince1970: 1_003)
        )
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_004))

        let recoveredWindowIds = await model.recoverEscalatedFrameCaptures(
            generatedAt: Date(timeIntervalSince1970: 1_010)
        )
        let session = try #require(model.mirrorSessions.first)

        #expect(recoveredWindowIds == ["hwnd:0003029A"])
        #expect(service.focusedWindowIds == ["hwnd:0003029A"])
        #expect(service.frameUnsubscriptions == ["hwnd:0003029A", "hwnd:0003029A", "hwnd:0003029A"])
        #expect(service.frameSubscriptions == ["hwnd:0003029A", "hwnd:0003029A", "hwnd:0003029A", "hwnd:0003029A"])
        #expect(session.captureState == .pending)
        #expect(session.latestFrame == nil)
        #expect(session.frameTiming == nil)
        #expect(session.frameStreamRestartCount == 3)
        #expect(session.latestFrameStreamRestartedAt == Date(timeIntervalSince1970: 1_010))
    }

    @Test("escalates frame stream recovery to app window reopen after capture recovery stalls")
    @MainActor
    func escalatesFrameStreamRecoveryToAppWindowReopenAfterCaptureRecoveryStalls() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_000))
        await model.restartFrameSubscription(
            windowId: "hwnd:0003029A",
            restartedAt: Date(timeIntervalSince1970: 1_001)
        )
        model.receiveWindowFrame(.notepadSecondFrame, receivedAt: Date(timeIntervalSince1970: 1_002))
        await model.restartFrameSubscription(
            windowId: "hwnd:0003029A",
            restartedAt: Date(timeIntervalSince1970: 1_003)
        )
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_004))
        await model.recoverFrameCapture(
            windowId: "hwnd:0003029A",
            recoveredAt: Date(timeIntervalSince1970: 1_005)
        )
        model.receiveWindowFrame(.notepadSecondFrame, receivedAt: Date(timeIntervalSince1970: 1_006))

        let report = model.runtimeStatusReport(generatedAt: Date(timeIntervalSince1970: 1_012))
        let windowStatus = try #require(report.mirrorSessions.first)
        let reopenAction = try #require(report.actions.first { $0.id == "windowsApps.reopenWindow" })
        let recoverAction = try #require(report.actions.first { $0.id == "windowsApps.recoverWindowCapture" })

        #expect(windowStatus.frameStreamStatus == .stale)
        #expect(windowStatus.frameStreamRecommendedAction == "reopen-windows-app")
        #expect(windowStatus.frameStreamRestartCount == 3)
        #expect(windowStatus.latestFrameStreamRestartedAt == Date(timeIntervalSince1970: 1_005))
        #expect(windowStatus.frameStreamRecoveryEscalated == false)
        #expect(windowStatus.frameStreamReopenEscalated)
        #expect(reopenAction.title == "Reopen App Window")
        #expect(reopenAction.isAvailable)
        #expect(recoverAction.isAvailable == false)
    }

    @Test("reopens escalated app windows by closing the stale HWND and launching the same app")
    @MainActor
    func reopensEscalatedAppWindowsByClosingStaleHWNDAndLaunchingSameApp() async throws {
        let service = FakeDashboardService(health: .captureReady)
        service.launchWindows = [.notepad, .secondNotepad]
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_000))
        await model.restartFrameSubscription(
            windowId: "hwnd:0003029A",
            restartedAt: Date(timeIntervalSince1970: 1_001)
        )
        model.receiveWindowFrame(.notepadSecondFrame, receivedAt: Date(timeIntervalSince1970: 1_002))
        await model.restartFrameSubscription(
            windowId: "hwnd:0003029A",
            restartedAt: Date(timeIntervalSince1970: 1_003)
        )
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_004))
        await model.recoverFrameCapture(
            windowId: "hwnd:0003029A",
            recoveredAt: Date(timeIntervalSince1970: 1_005)
        )
        model.receiveWindowFrame(.notepadSecondFrame, receivedAt: Date(timeIntervalSince1970: 1_006))

        let results = await model.reopenEscalatedAppWindows(generatedAt: Date(timeIntervalSince1970: 1_012))

        #expect(results.map(\.requestedWindowId) == ["hwnd:0003029A"])
        #expect(results.map(\.launch.window.windowId) == ["hwnd:00010500"])
        #expect(service.closedWindowIds == ["hwnd:0003029A"])
        #expect(service.launchedAppIds == ["winapp_notepad", "winapp_notepad"])
        #expect(model.mirrorSessions.map(\.id) == ["hwnd:00010500"])
        #expect(model.mirrorSessions.first?.captureState == .pending)
        #expect(model.mirrorSessions.first?.frameStreamRestartCount == 0)
    }

    @Test("maintains stale frame streams with the strongest recovery")
    @MainActor
    func maintainsStaleFrameStreamsWithStrongestRecovery() async throws {
        let service = FakeDashboardService(health: .captureReady)
        service.launchWindows = [.notepad, .secondNotepad]
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_000))
        await model.restartFrameSubscription(
            windowId: "hwnd:0003029A",
            restartedAt: Date(timeIntervalSince1970: 1_001)
        )
        model.receiveWindowFrame(.notepadSecondFrame, receivedAt: Date(timeIntervalSince1970: 1_002))
        await model.restartFrameSubscription(
            windowId: "hwnd:0003029A",
            restartedAt: Date(timeIntervalSince1970: 1_003)
        )
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_004))
        await model.recoverFrameCapture(
            windowId: "hwnd:0003029A",
            recoveredAt: Date(timeIntervalSince1970: 1_005)
        )
        model.receiveWindowFrame(.notepadSecondFrame, receivedAt: Date(timeIntervalSince1970: 1_006))

        let result = await model.maintainStaleFrameStreams(generatedAt: Date(timeIntervalSince1970: 1_012))

        #expect(result.didPerformMaintenance)
        #expect(result.reopenedWindows.map(\.requestedWindowId) == ["hwnd:0003029A"])
        #expect(result.reopenedWindows.map(\.launch.window.windowId) == ["hwnd:00010500"])
        #expect(result.recoveredFrameWindowIds == [])
        #expect(result.restartedFrameWindowIds == [])
        #expect(service.closedWindowIds == ["hwnd:0003029A"])
        #expect(model.mirrorSessions.map(\.id) == ["hwnd:00010500"])
    }

    @Test("maintenance that runs by itself never closes or focuses a stale window")
    @MainActor
    func automaticMaintenanceDoesNotReopen() async throws {
        let service = FakeDashboardService(health: .captureReady)
        service.launchWindows = [.notepad, .secondNotepad]
        let model = HostDashboardModel(service: service)

        // The same history that makes the next maintenance pass reopen the window when a person asks.
        await model.launchNotepad()
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_000))
        await model.restartFrameSubscription(windowId: "hwnd:0003029A", restartedAt: Date(timeIntervalSince1970: 1_001))
        model.receiveWindowFrame(.notepadSecondFrame, receivedAt: Date(timeIntervalSince1970: 1_002))
        await model.restartFrameSubscription(windowId: "hwnd:0003029A", restartedAt: Date(timeIntervalSince1970: 1_003))
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_004))
        await model.recoverFrameCapture(windowId: "hwnd:0003029A", recoveredAt: Date(timeIntervalSince1970: 1_005))
        model.receiveWindowFrame(.notepadSecondFrame, receivedAt: Date(timeIntervalSince1970: 1_006))

        // The history above includes one recovery the person asked for, which focused the window.
        let focusedBefore = service.focusedWindowIds
        let result = await model.maintainStaleFrameStreams(
            generatedAt: Date(timeIntervalSince1970: 1_012),
            reopensWindows: false
        )

        // Closing the window could discard unsaved work, and focusing it brings it in front of whatever
        // the person just opened. Only its frame subscription is restarted.
        #expect(result.reopenedWindows.isEmpty)
        #expect(service.closedWindowIds.isEmpty)
        #expect(result.recoveredFrameWindowIds.isEmpty)
        #expect(service.focusedWindowIds == focusedBefore)
        #expect(result.restartedFrameWindowIds == ["hwnd:0003029A"])
        #expect(model.mirrorSessions.map(\.id) == ["hwnd:0003029A"])
    }

    @Test("the agent starts the tools update once Windows has mounted the disc")
    @MainActor
    func agentStartsToolsUpdateAfterTheDiscMounts() async throws {
        var health = AgentHealthResponse.captureReady
        health.capabilities.toolsUpdate = true
        let service = FakeDashboardService(health: health)
        // Windows has not mounted the disc at the first request.
        service.toolsUpdateResults = [
            .failure(VeilHostError.agentError(code: "tools_media_missing", message: "No disc.")),
            .success(ToolsUpdateResponse(requestId: "req_tools_update", accepted: true, entryPoint: #"H:\Veil Guest Agent\U.cmd"#)),
        ]
        let model = HostDashboardModel(service: service)
        await model.load()

        let entryPoint = await model.startToolsUpdateThroughAgent(retryDelay: .milliseconds(1))

        #expect(model.agentStartsToolsUpdate)
        #expect(entryPoint == #"H:\Veil Guest Agent\U.cmd"#)
        #expect(service.toolsUpdateRequests == 2)
    }

    @Test("without the capability, or without a disc, the agent is not what starts the update")
    @MainActor
    func toolsUpdateFallsBackWhenTheAgentCannot() async throws {
        let older = FakeDashboardService(health: .captureReady)
        let olderModel = HostDashboardModel(service: older)
        await olderModel.load()

        #expect(await olderModel.startToolsUpdateThroughAgent(retryDelay: .milliseconds(1)) == nil)
        // An agent that does not know the message is never sent it.
        #expect(older.toolsUpdateRequests == 0)

        var health = AgentHealthResponse.captureReady
        health.capabilities.toolsUpdate = true
        let noDisc = FakeDashboardService(health: health)
        let noDiscModel = HostDashboardModel(service: noDisc)
        await noDiscModel.load()

        #expect(await noDiscModel.startToolsUpdateThroughAgent(attempts: 3, retryDelay: .milliseconds(1)) == nil)
        #expect(noDisc.toolsUpdateRequests == 3)
    }

    @Test("a guest that answers the window list gets a Mac window for an app Veil never opened")
    @MainActor
    func adoptsWindowAfterWindowListResponse() async throws {
        // The health still describes an agent without the capability, as it does when a new agent's first
        // windows arrive before the host has asked it for its health.
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))
        await model.load()
        let created = Data("""
        {"type":"window.created","windowId":"hwnd:000103A4","processId":7,"appId":"winapp_paint",
         "title":"제목 없음 - 그림판","bounds":{"x":59,"y":9,"width":1180,"height":700},
         "state":"normal","focused":false}
        """.utf8)

        #expect(try await model.receiveProtocolMessage(created) == .ignored)

        let list = Data(#"{"type":"window.list.response","requestId":"events","windowIds":["hwnd:000103A4"]}"#.utf8)
        #expect(try await model.receiveProtocolMessage(list) == .ignored)
        #expect(try await model.receiveProtocolMessage(created) == .handledWindowCreated(windowId: "hwnd:000103A4"))
        #expect(model.mirrorSessions.map(\.id) == ["hwnd:000103A4"])
    }

    @Test("routes a protocol frame message into the matching mirror session")
    @MainActor
    func routesProtocolFrameMessageIntoMirrorSession() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)
        let message = Data(WindowFrameEvent.notepadFirstFrameJSON.utf8)

        await model.launchNotepad()
        let result = try await model.receiveProtocolMessage(message)

        let session = try #require(model.mirrorSessions.first)
        #expect(result == .handledWindowFrame(windowId: "hwnd:0003029A"))
        #expect(session.captureState == .streaming)
        #expect(session.latestFrame?.frameId == "frame_000001")
    }

    @Test("ignores unrequested protocol created messages")
    @MainActor
    func ignoresUnrequestedProtocolCreatedMessage() async throws {
        let service = FakeDashboardService(health: .captureReady, apps: [.notepad, .paint])
        let model = HostDashboardModel(service: service)
        let message = Data(WindowCreatedEvent.paintCreatedJSON.utf8)

        await model.load()
        let result = try await model.receiveProtocolMessage(message)

        #expect(result == .ignored)
        #expect(model.activeWindows.isEmpty)
        #expect(model.mirrorSessions.isEmpty)
        #expect(model.restorableAppIds.isEmpty)
        #expect(service.frameSubscriptions.isEmpty)
    }

    @Test("ignores discovery before the live agent overview is established")
    @MainActor
    func ignoresProtocolCreatedMessageBeforeLiveAgentOverview() async throws {
        let service = FakeDashboardService(health: .captureReady, apps: [.notepad, .paint])
        let model = HostDashboardModel(service: service)
        let message = Data(WindowCreatedEvent.paintCreatedJSON.utf8)

        let result = try await model.receiveProtocolMessage(message)

        #expect(result == .ignored)
        #expect(model.activeWindows.isEmpty)
        #expect(model.mirrorSessions.isEmpty)
        #expect(service.frameSubscriptions.isEmpty)
    }

    @Test("routes a protocol updated message into mirrored window metadata")
    @MainActor
    func routesProtocolUpdatedMessageIntoMirroredWindowMetadata() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)
        let message = Data(WindowUpdatedEvent.notepadUpdatedJSON.utf8)

        await model.launchNotepad()
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_000))
        let result = try await model.receiveProtocolMessage(message)

        let session = try #require(model.mirrorSessions.first)
        #expect(result == .handledWindowUpdated(windowId: "hwnd:0003029A"))
        #expect(model.activeWindows.first?.title == "Notes.txt - Notepad")
        #expect(model.activeWindows.first?.bounds.width == 1360)
        #expect(session.window.title == "Notes.txt - Notepad")
        #expect(session.window.bounds.height == 860)
        #expect(session.latestFrame?.frameId == "frame_000001")
        #expect(session.frameTiming?.receivedFrameCount == 1)
    }

    @Test("routes a protocol closed message into mirrored window cleanup")
    @MainActor
    func routesProtocolClosedMessageIntoMirroredWindowCleanup() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)
        let message = Data(WindowClosedEvent.notepadClosedJSON.utf8)

        await model.launchNotepad()
        let result = try await model.receiveProtocolMessage(message)

        #expect(result == .handledWindowClosed(windowId: "hwnd:0003029A"))
        #expect(model.activeWindows.isEmpty)
        #expect(model.mirrorSessions.isEmpty)
        #expect(model.lastLaunch == nil)
        #expect(model.restorableAppIds.isEmpty)

        let report = model.runtimeStatusReport()
        #expect(report.launcherVisibility.shouldHideMainWindow == false)
        #expect(report.visibleSurfacePolicy.primarySurface == "launcher")
        #expect(report.visibleSurfacePolicy.expectedVisibleSurfaceCount == 1)
        #expect(report.oneScreenUX.mode == "launcher")
        #expect(report.oneScreenUX.expectedVisibleSurfaceCount == 1)
        #expect(report.oneScreenUX.usesSinglePrimarySurfaceFamily)
        #expect(report.oneScreenUX.hidesLauncherDuringAppMirroring)
        #expect(report.oneScreenUX.keepsMenuBarControlAvailable)
        #expect(report.oneScreenUX.keepsDockControlAvailable)
        #expect(report.oneScreenUX.canRecoverFromMenuOrDock)
        #expect(report.oneScreenUX.returnsToLauncherWhenNoAppWindows)
        #expect(report.oneScreenUX.keepsDisplayRecoveryManual)
        #expect(report.oneScreenUX.heroRunsPrimaryAction)
        #expect(report.quietRuntime.hasOpenedAppWindowThisSession)
        #expect(report.quietRuntime.openWindowCount == 0)
        #expect(report.quietRuntime.canQuietRuntime)
        #expect(report.quietRuntime.willQuietAutomatically)
    }

    @Test("consumes protocol frames from an event source")
    @MainActor
    func consumesProtocolFramesFromEventSource() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)
        let source = StaticHostEventSource(messages: [
            Data(WindowFrameEvent.notepadFirstFrameJSON.utf8)
        ])
        var handledResults: [HostProtocolMessageResult] = []

        await model.launchNotepad()
        await model.consumeProtocolMessages(from: source) { result in
            handledResults.append(result)
        }

        let session = try #require(model.mirrorSessions.first)
        #expect(handledResults == [.handledWindowFrame(windowId: "hwnd:0003029A")])
        #expect(session.captureState == .streaming)
        #expect(session.latestFrame?.frameId == "frame_000001")
    }

    @Test("marks phase reconnecting when the event stream drops, and connected while messages flow again")
    @MainActor
    func marksPhaseReconnectingWhenEventStreamDropsAndConnectedAgainOnRecovery() async throws {
        // The production HostEventSource (WebSocketTransport.eventMessages()) only ever ends by
        // throwing -- it never completes normally -- so this test only asserts the phase mid-stream
        // (via the onMessageHandled callback) rather than after a finite fake stream naturally ends,
        // which would otherwise flip phase back to .reconnecting for a reason that can't happen in
        // production.
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)
        await model.load()
        #expect(model.phase == .connected)

        let failingSource = StaticHostEventSource(messages: [], failure: URLError(.networkConnectionLost))
        await model.consumeProtocolMessages(from: failingSource) { _ in }
        #expect(model.phase == .reconnecting)

        let recoveredSource = StaticHostEventSource(messages: [
            Data(WindowFrameEvent.notepadFirstFrameJSON.utf8)
        ])
        await model.launchNotepad()
        var phaseWhileMessageWasHandled: HostDashboardPhase?
        await model.consumeProtocolMessages(from: recoveredSource) { _ in
            phaseWhileMessageWasHandled = model.phase
        }

        #expect(phaseWhileMessageWasHandled == .connected)
    }

    @Test("does not clobber an unrelated phase when the event stream drops")
    @MainActor
    func doesNotClobberAnUnrelatedPhaseWhenTheEventStreamDrops() async throws {
        // consumeProtocolMessages() runs continuously in the background alongside user-triggered
        // flows that share the same `phase` property (launching an app, loading, etc.) -- it must
        // only ever move between .connected and .reconnecting, never stomp on those other states.
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)
        await model.launchNotepad()
        #expect(model.phase == .connected)

        service.error = URLError(.cannotFindHost)
        await model.launchNotepad()
        #expect(model.phase == .failed)

        let failingSource = StaticHostEventSource(messages: [], failure: URLError(.networkConnectionLost))
        await model.consumeProtocolMessages(from: failingSource) { _ in }

        #expect(model.phase == .failed)
    }

    @Test("carries a decoded app icon through to the loaded app catalog")
    @MainActor
    func carriesDecodedAppIconThroughToLoadedAppCatalog() async throws {
        let service = FakeDashboardService(health: .captureReady, apps: [.notepad, .calculator])
        let model = HostDashboardModel(service: service)

        await model.load()

        let notepad = try #require(model.apps.first { $0.id == "winapp_notepad" })
        let iconBase64 = try #require(notepad.iconPngBase64)
        #expect(Data(base64Encoded: iconBase64) != nil)

        let calculator = try #require(model.apps.first { $0.id == "winapp_calculator" })
        #expect(calculator.iconPngBase64 == nil)
    }

    @Test("consumes guest clipboard text from an event source once")
    @MainActor
    func consumesGuestClipboardTextFromEventSourceOnce() async throws {
        let service = FakeDashboardService(health: .clipboardReady)
        let model = HostDashboardModel(service: service)
        let source = StaticHostEventSource(messages: [
            Data(ClipboardTextSet.guestEventJSON.utf8),
            Data(ClipboardTextSet.guestEventJSON.utf8)
        ])
        var handledResults: [HostProtocolMessageResult] = []

        await model.load()
        await model.consumeProtocolMessages(from: source) { result in
            handledResults.append(result)
        }

        #expect(model.latestGuestClipboardText == "hello from Windows")
        #expect(model.lastGuestClipboardSequence == 43)
        #expect(handledResults == [
            .handledClipboardText(sequence: 43),
            .ignored
        ])
    }

    @Test("consumes Windows notification events once")
    @MainActor
    func consumesWindowsNotificationEventsOnce() async throws {
        let service = FakeDashboardService(health: .dailyUseReady)
        let model = HostDashboardModel(service: service)

        await model.load()
        let firstResult = try await model.receiveProtocolMessage(
            Data(WindowsNotificationReceivedEvent.notepadEventJSON.utf8)
        )
        let duplicateResult = try await model.receiveProtocolMessage(
            Data(WindowsNotificationReceivedEvent.notepadEventJSON.utf8)
        )

        let notification = try #require(model.latestWindowsNotifications.first)
        let report = model.runtimeStatusReport()
        #expect(notification.notificationId == "toast:winapp_notepad:0001")
        #expect(notification.title == "Notepad")
        #expect(report.notificationBridge.canReceiveNotifications)
        #expect(report.notificationBridge.deliveredNotificationCount == 1)
        #expect(report.notificationBridge.latestNotification?.notificationId == "toast:winapp_notepad:0001")
        #expect(report.notificationBridge.recommendedAction == "receiving-windows-notifications")
        #expect(firstResult == .handledWindowsNotification(notificationId: "toast:winapp_notepad:0001"))
        #expect(duplicateResult == .ignored)
    }

    @Test("ignores frames for windows without a mirror session")
    @MainActor
    func ignoresFramesWithoutMirrorSession() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        model.receiveWindowFrame(.orphanFrame)

        let session = try #require(model.mirrorSessions.first)
        #expect(session.captureState == .pending)
        #expect(session.latestFrame == nil)
    }

    @Test("closes mirrored Windows windows through the agent")
    @MainActor
    func closesMirroredWindowsThroughAgent() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        let response = await model.closeMirrorSession(windowId: "hwnd:0003029A")

        #expect(response?.accepted == true)
        #expect(service.closedWindowIds == ["hwnd:0003029A"])
        #expect(model.activeWindows.isEmpty)
        #expect(model.mirrorSessions.isEmpty)
        #expect(model.lastLaunch == nil)
        #expect(model.phase == .connected)
        #expect(service.frameUnsubscriptions == ["hwnd:0003029A"])
    }

    @Test("keeps mirrored window state when the agent rejects close")
    @MainActor
    func keepsMirroredWindowWhenAgentRejectsClose() async throws {
        let service = FakeDashboardService(health: .captureReady, closeAccepted: false)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        let response = await model.closeMirrorSession(windowId: "hwnd:0003029A")

        #expect(response?.accepted == false)
        #expect(model.activeWindows.map(\.windowId) == ["hwnd:0003029A"])
        #expect(model.mirrorSessions.map(\.id) == ["hwnd:0003029A"])
        #expect(model.lastLaunch?.window.windowId == "hwnd:0003029A")
    }

    @Test("closes all mirrored Windows windows through the agent")
    @MainActor
    func closesAllMirroredWindowsThroughAgent() async throws {
        let service = FakeDashboardService(health: .captureReady, apps: [.notepad, .calculator])
        let model = HostDashboardModel(service: service)

        await model.launchApp(appId: "winapp_notepad")
        await model.launchApp(appId: "winapp_calculator")
        let responses = await model.closeAllMirrorSessions()

        #expect(responses.map(\.windowId) == ["hwnd:0003029A", "hwnd:0003030B"])
        #expect(responses.map(\.accepted) == [true, true])
        #expect(service.closedWindowIds == ["hwnd:0003029A", "hwnd:0003030B"])
        #expect(service.frameUnsubscriptions == ["hwnd:0003029A", "hwnd:0003030B"])
        #expect(model.activeWindows.isEmpty)
        #expect(model.mirrorSessions.isEmpty)
        #expect(model.phase == .connected)
    }

    @Test("forwards mouse input for mirrored windows")
    @MainActor
    func forwardsMouseInputForMirroredWindows() async throws {
        let service = FakeDashboardService(health: .inputReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        await model.sendMouseInput(windowId: "hwnd:0003029A", event: "leftDown", x: 240, y: 130)

        #expect(service.mouseInputs == [
            InputMouseEvent(windowId: "hwnd:0003029A", event: "leftDown", x: 240, y: 130)
        ])
        #expect(model.phase == .connected)
    }

    @Test("sends input for a window run as administrator through the hardware, not the agent")
    @MainActor
    func routesElevatedWindowInputThroughHardware() async throws {
        final class Recorder: GuestHardwareInputSending {
            var isReady = true
            var events: [HardwareInputEvent] = []
            func send(_ events: [HardwareInputEvent]) { self.events += events }
        }
        let service = FakeDashboardService(health: .inputReady)
        let model = HostDashboardModel(service: service)
        let recorder = Recorder()
        model.hardwareInput = recorder
        await model.launchNotepad()
        func layout(elevated: Bool) -> WindowLayoutEvent {
            WindowLayoutEvent(
                sequence: 1,
                display: GuestPixelRect(x: 0, y: 0, width: 1920, height: 1080),
                windows: [
                    .init(
                        windowId: "hwnd:0003029A",
                        frame: GuestPixelRect(x: 400, y: 300, width: 800, height: 600),
                        zOrder: 0,
                        isForeground: true,
                        isShown: true,
                        fullyVisible: true,
                        elevated: elevated
                    )
                ]
            )
        }
        defer { GuestWindowLayoutStore.shared.reset() }

        GuestWindowLayoutStore.shared.reset()
        GuestWindowLayoutStore.shared.apply(layout(elevated: true))
        await model.sendMouseInput(windowId: "hwnd:0003029A", event: "leftDown", x: 240, y: 130)
        #expect(service.mouseInputs.isEmpty)
        #expect(recorder.events.last == .pointer(x: 640, y: 430, buttons: 1))

        GuestWindowLayoutStore.shared.reset()
        GuestWindowLayoutStore.shared.apply(layout(elevated: true))
        await model.sendKeyInput(windowId: "hwnd:0003029A", event: "keyDown", key: "enter", windowsVirtualKey: 13)
        #expect(recorder.events.last == .key(keysym: 0xFF0D, isDown: true))

        // Without a hardware connection the input is dropped; the agent's would be discarded silently.
        recorder.isReady = false
        let before = recorder.events.count
        GuestWindowLayoutStore.shared.reset()
        GuestWindowLayoutStore.shared.apply(layout(elevated: true))
        await model.sendMouseInput(windowId: "hwnd:0003029A", event: "leftUp", x: 240, y: 130)
        #expect(recorder.events.count == before)
        #expect(service.mouseInputs.isEmpty)
        #expect(model.phase == .connected)

        // An ordinary window still goes to the agent.
        GuestWindowLayoutStore.shared.reset()
        GuestWindowLayoutStore.shared.apply(layout(elevated: false))
        await model.sendMouseInput(windowId: "hwnd:0003029A", event: "move", x: 1, y: 1)
        #expect(service.mouseInputs.count == 1)
    }

    @Test("hands the agent-reported cursor position to the tablet sync")
    @MainActor
    func handsReportedCursorPositionToTabletSync() async throws {
        let service = FakeDashboardService(health: .inputReady)
        service.reportedPointer = GuestPointerPosition(x: 16384, y: 8192)
        let model = HostDashboardModel(service: service)
        var moved: [GuestPointerPosition] = []
        model.onGuestPointerMoved = { moved.append($0) }

        await model.launchNotepad()
        await model.sendMouseInput(windowId: "hwnd:0003029A", event: "move", x: 240, y: 130)

        #expect(moved == [GuestPointerPosition(x: 16384, y: 8192)])
    }

    @Test("ignores mouse input for windows without a mirror session")
    @MainActor
    func ignoresMouseInputForUnknownWindows() async throws {
        let service = FakeDashboardService(health: .inputReady)
        let model = HostDashboardModel(service: service)

        await model.sendMouseInput(windowId: "hwnd:DEADBEEF", event: "leftDown", x: 20, y: 20)

        #expect(service.mouseInputs.isEmpty)
        #expect(model.phase == .idle)
    }

    @Test("forwards key input for mirrored windows")
    @MainActor
    func forwardsKeyInputForMirroredWindows() async throws {
        let service = FakeDashboardService(health: .inputReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        await model.sendKeyInput(
            windowId: "hwnd:0003029A",
            event: "keyDown",
            key: "c",
            windowsVirtualKey: 67,
            modifiers: ["ctrl"]
        )

        #expect(service.keyInputs == [
            InputKeyEvent(
                windowId: "hwnd:0003029A",
                event: "keyDown",
                key: "c",
                windowsVirtualKey: 67,
                modifiers: ["ctrl"]
            )
        ])
        #expect(model.phase == .connected)
    }

    @Test("an unchanged-frame heartbeat advances liveness without disturbing the displayed frame")
    @MainActor
    func unchangedFrameHeartbeatAdvancesLivenessOnly() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)
        let frameAt = Date(timeIntervalSince1970: 2_000)

        await model.launchNotepad()
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: frameAt)
        let accepted = model.receiveWindowFrameUnchanged(
            .notepadHeartbeat(sequence: 2),
            receivedAt: frameAt.addingTimeInterval(9.75)
        )

        let timing = try #require(model.mirrorSessions.first?.frameTiming)
        #expect(accepted)
        #expect(timing.latestFrameReceivedAt == frameAt)
        #expect(timing.latestActivityAt == frameAt.addingTimeInterval(9.75))
        #expect(timing.receivedFrameCount == 1)
        #expect(timing.unchangedHeartbeatCount == 1)
        // The heartbeat must never replace what is on screen.
        #expect(model.mirrorSessions.first?.latestFrame?.frameId == "frame_000001")

        // An idle window with a 10 second old picture is healthy, not stale. Before the liveness split
        // this reported `stale` and escalated into subscription restart.
        let report = model.runtimeStatusReport(generatedAt: frameAt.addingTimeInterval(10))
        let windowStatus = try #require(report.mirrorSessions.first)
        #expect(windowStatus.frameStreamStatus == .fresh)
        #expect(windowStatus.latestFrameAgeMilliseconds == 10_000)
        #expect(windowStatus.latestActivityAgeMilliseconds == 250)
        #expect(windowStatus.unchangedHeartbeatCount == 1)
        #expect(windowStatus.receivedFrameCount == 1)
        #expect(windowStatus.frameStreamRecommendedAction == "none")
    }

    @Test("a restarted stream that stays alive for a minute is forgiven its restarts")
    @MainActor
    func recoveredStreamResetsRestartLadder() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)
        let restartedAt = Date(timeIntervalSince1970: 3_000)

        await model.launchNotepad()
        #expect(await model.restartFrameSubscription(windowId: "hwnd:0003029A", restartedAt: restartedAt))
        #expect(await model.restartFrameSubscription(windowId: "hwnd:0003029A", restartedAt: restartedAt))
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: restartedAt.addingTimeInterval(1))
        model.receiveWindowFrameUnchanged(.notepadHeartbeat(sequence: 1), receivedAt: restartedAt.addingTimeInterval(30))
        // Half a minute of health is not yet enough; a stream that keeps failing must still escalate.
        #expect(model.mirrorSessions.first?.frameStreamRestartCount == 2)

        model.receiveWindowFrameUnchanged(.notepadHeartbeat(sequence: 1), receivedAt: restartedAt.addingTimeInterval(61))

        #expect(model.mirrorSessions.first?.frameStreamRestartCount == 0)
    }

    @Test("ignores an unchanged-frame heartbeat before the first real frame")
    @MainActor
    func ignoresUnchangedFrameHeartbeatBeforeFirstFrame() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        // A stream that has never produced an image is still waiting for its first frame. Letting a
        // heartbeat satisfy that would hide capture that never started.
        let accepted = model.receiveWindowFrameUnchanged(.notepadHeartbeat(sequence: 1))

        #expect(!accepted)
        #expect(model.mirrorSessions.first?.frameTiming == nil)
    }

    @Test("ignores an unchanged-frame heartbeat for windows without a mirror session")
    @MainActor
    func ignoresUnchangedFrameHeartbeatForUnknownWindows() async throws {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))

        #expect(!model.receiveWindowFrameUnchanged(.heartbeat(windowId: "hwnd:DEADBEEF", sequence: 1)))
    }

    @Test("routes an unchanged-frame heartbeat through the protocol message pump")
    @MainActor
    func routesUnchangedFrameHeartbeatThroughProtocolPump() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        await model.load()
        await model.launchNotepad()
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 2_000))

        let result = try await model.receiveProtocolMessage(
            Data(WindowFrameUnchangedEvent.notepadHeartbeatJSON.utf8)
        )

        #expect(result == .handledWindowFrameUnchanged(windowId: "hwnd:0003029A"))
        #expect(model.mirrorSessions.first?.frameTiming?.unchangedHeartbeatCount == 1)
    }

    @Test("ignores key input for windows without a mirror session")
    @MainActor
    func ignoresKeyInputForUnknownWindows() async throws {
        let service = FakeDashboardService(health: .inputReady)
        let model = HostDashboardModel(service: service)

        await model.sendKeyInput(windowId: "hwnd:DEADBEEF", event: "keyDown", key: "c", windowsVirtualKey: 67)

        #expect(service.keyInputs.isEmpty)
        #expect(model.phase == .idle)
    }

    @Test("sends committed Korean text that no Windows virtual key can express")
    @MainActor
    func sendsCommittedKoreanText() async throws {
        let service = FakeDashboardService(health: .inputReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        let accepted = await model.sendTextInput(windowId: "hwnd:0003029A", text: "안녕하세요")

        #expect(accepted)
        #expect(service.textInputs == [
            InputTextEvent(windowId: "hwnd:0003029A", text: "안녕하세요")
        ])
        #expect(model.errorMessage == nil)
        #expect(model.phase == .connected)
    }

    @Test("ignores committed text for windows without a mirror session")
    @MainActor
    func ignoresCommittedTextForUnknownWindows() async throws {
        let service = FakeDashboardService(health: .inputReady)
        let model = HostDashboardModel(service: service)

        let accepted = await model.sendTextInput(windowId: "hwnd:DEADBEEF", text: "안녕")

        #expect(!accepted)
        #expect(service.textInputs.isEmpty)
        #expect(model.phase == .idle)
    }

    @Test("refuses committed text the guest contract would reject")
    @MainActor
    func refusesCommittedTextTheGuestWouldReject() async throws {
        let service = FakeDashboardService(health: .inputReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()

        // Rejected on the host so the guest never has to fail these: empty payloads, oversized
        // payloads, and Enter/Tab, which belong on the virtual-key path.
        for text in ["", "line\nbreak", "tab\there", String(repeating: "가", count: InputTextEvent.maximumUTF16Length + 1)] {
            let accepted = await model.sendTextInput(windowId: "hwnd:0003029A", text: text)
            #expect(!accepted, "\(text.count) characters")
        }

        #expect(service.textInputs.isEmpty)
        #expect(model.errorMessage == nil)
    }

    @Test("sends host clipboard text with increasing sequence")
    @MainActor
    func sendsHostClipboardTextWithIncreasingSequence() async throws {
        let service = FakeDashboardService(health: .clipboardReady)
        let model = HostDashboardModel(service: service)

        await model.load()
        await model.sendHostClipboardText("hello")
        await model.sendHostClipboardText("world")

        #expect(service.clipboardTexts.map(\.text) == ["hello", "world"])
        #expect(service.clipboardTexts.map(\.origin) == ["host", "host"])
        #expect(service.clipboardTexts.map(\.sequence) == [1, 2])
        #expect(model.clipboardSequence == 2)
        #expect(model.phase == .connected)
    }

    @Test("does not send host clipboard text without live clipboard support")
    @MainActor
    func doesNotSendClipboardTextWithoutLiveClipboardSupport() async throws {
        let service = FakeDashboardService(health: .inputReady)
        let model = HostDashboardModel(service: service)

        await model.load()
        await model.sendHostClipboardText("hello")

        #expect(service.clipboardTexts.isEmpty)
        #expect(model.clipboardSequence == 0)
        #expect(model.phase == .connected)
    }

    @Test("reports command availability from live agent capabilities")
    @MainActor
    func reportsCommandAvailabilityFromLiveAgentCapabilities() async throws {
        let service = FakeDashboardService(health: .clipboardReady)
        let model = HostDashboardModel(service: service)

        await model.load()

        #expect(model.canRequestAppLaunch(appId: "winapp_notepad"))
        #expect(model.canLaunchApp(appId: "winapp_notepad"))
        #expect(!model.canRequestAppLaunch(appId: "winapp_missing"))
        #expect(!model.canFocusMirrorSession(windowId: "hwnd:0003029A"))
        #expect(!model.canCloseMirrorSession(windowId: "hwnd:0003029A"))
        #expect(!model.canCloseAllMirrorSessions)
        #expect(!model.canSendInput(to: "hwnd:0003029A"))
        #expect(model.canSendHostClipboardText)
        #expect(!model.canRestoreMirrorSessions)

        await model.launchNotepad()

        #expect(model.canFocusMirrorSession(windowId: "hwnd:0003029A"))
        #expect(model.canCloseMirrorSession(windowId: "hwnd:0003029A"))
        #expect(model.canCloseAllMirrorSessions)
        #expect(model.canSendInput(to: "hwnd:0003029A"))
        #expect(model.canSendHostClipboardText)
        #expect(!model.canRestoreMirrorSessions)
    }

    @Test("focuses a mirrored window through the live agent")
    @MainActor
    func focusesMirrorSessionThroughLiveAgent() async throws {
        let service = FakeDashboardService(
            health: .inputReady,
            apps: [.notepad, .calculator]
        )
        let model = HostDashboardModel(service: service)

        await model.load()
        await model.launchApp(appId: "winapp_notepad")
        await model.launchApp(appId: "winapp_calculator")
        let response = await model.focusMirrorSession(windowId: "hwnd:0003030B")

        #expect(response?.type == .windowFocusResponse)
        #expect(response?.accepted == true)
        #expect(service.focusedWindowIds == ["hwnd:0003030B"])
        #expect(model.activeWindows.first { $0.windowId == "hwnd:0003029A" }?.focused == false)
        #expect(model.activeWindows.first { $0.windowId == "hwnd:0003030B" }?.focused == true)
        #expect(model.mirrorSessions.first { $0.id == "hwnd:0003029A" }?.window.focused == false)
        #expect(model.mirrorSessions.first { $0.id == "hwnd:0003030B" }?.window.focused == true)
    }

    @Test("disables unsupported input and clipboard commands")
    @MainActor
    func disablesUnsupportedInputAndClipboardCommands() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        await model.load()
        await model.launchNotepad()

        #expect(model.canRequestAppLaunch(appId: "winapp_notepad"))
        #expect(model.canLaunchApp(appId: "winapp_notepad"))
        #expect(!model.canSendInput(to: "hwnd:0003029A"))
        #expect(!model.canSendHostClipboardText)
    }

    @Test("builds app runtime status report for harness automation")
    @MainActor
    func buildsAppRuntimeStatusReportForHarnessAutomation() async throws {
        let service = FakeDashboardService(health: .clipboardReadyWithSparsePackageStatus)
        let model = HostDashboardModel(service: service)
        let generatedAt = Date(timeIntervalSince1970: 1_782_800_000)

        await model.load()
        await model.launchNotepad()
        let report = model.runtimeStatusReport(generatedAt: generatedAt)

        #expect(report.kind == "windowsAppRuntimeStatus")
        #expect(report.generatedAt == generatedAt)
        #expect(report.connection.mode == .agent)
        #expect(report.connection.hasLiveAgentConnection)
        #expect(report.connection.agentVersion == "0.1.0")
        #expect(report.connection.capabilities?.windowCapture == true)
        #expect(report.connection.capabilities?.input == true)
        #expect(report.connection.capabilities?.clipboardText == true)
        #expect(report.connection.capabilities?.packageIdentity == false)
        #expect(report.connection.packageIdentityStatus?.stage == "packageSigned")
        #expect(report.dailyUseReadiness.packageIdentityReady == false)
        #expect(report.dailyUseReadiness.packageIdentityStatus?.statusPath.contains("sparse-package-status.json") == true)
        #expect(report.dailyUseReadiness.packageIdentityStage == "packageSigned")
        #expect(report.dailyUseReadiness.packageIdentitySucceeded == false)
        #expect(report.dailyUseReadiness.packageIdentityMessage == "SignTool signed the sparse identity package.")
        #expect(report.dailyUseReadiness.packageIdentityEvidencePath?.contains("sparse-package-status.json") == true)
        #expect(report.dailyUseReadiness.reason.contains("stage packageSigned"))
        #expect(report.dailyUseReadiness.borderlessCapturePreflightPassed == false)
        #expect(report.dailyUseReadiness.borderlessCaptureRecommendedAction == "prepare-sparse-package")
        #expect(report.dailyUseReadiness.borderlessCaptureRequirement.contains("signed sparse package identity"))
        #expect(report.dailyUseReadiness.borderlessCaptureRequirement.contains("windowCapture capability"))
        #expect(report.dailyUseReadiness.notificationBridgePreflightPassed == false)
        #expect(report.dailyUseReadiness.notificationBridgeRecommendedAction == "prepare-sparse-package")
        #expect(report.dailyUseReadiness.notificationBridgeRequirement.contains("Windows UserNotificationListener consent"))
        #expect(report.dailyUseReadiness.printerBridgeMode == "manual-ipp-experiment")
        #expect(report.dailyUseReadiness.printerBridgeRecommendedAction == "manual-ipp-experiment")
        #expect(report.dailyUseReadiness.printerBridgeEndpointTemplate == "http://10.0.2.2:631/printers/<shared-printer-name>")
        #expect(report.dailyUseReadiness.printerBridgePlanCommand == "veil-vmctl printer-bridge-plan --json --shared-printer <shared-printer-name>")
        #expect(report.dailyUseReadiness.printerBridgeSetupHint.contains("Share the Mac printer"))
        #expect(report.dailyUseReadiness.printerBridgeSetupHint.contains("IPP network printer"))
        #expect(report.actions.contains { $0.id == "dailyUse.planPrinterBridge" && $0.title == "Printer Setup" && $0.isAvailable })
        #expect(report.dailyUseReadiness.recommendedAction == "prepare-sparse-package")
        #expect(report.dailyUseReadiness.recommendedCommand == "veil-vmctl app-runtime-action --json --action prepare-sparse-package --wait-seconds 120")
        #expect(report.guestAgentDiagnostics.endpoint == HostDashboardModel.defaultAgentEndpoint)
        #expect(report.guestAgentDiagnostics.isConnected)
        #expect(report.guestAgentDiagnostics.diagnosticCommand == "veil-host-probe --diagnose-agent")
        #expect(report.guestAgentDiagnostics.waitCommand == "veil-vmctl guest-agent-wait --json --wait-seconds 30")
        #expect(report.guestAgentDiagnostics.recommendedAction == "run-app-window-proof")
        #expect(report.localRuntime.isKnown == false)
        #expect(report.localRuntime.canStart)
        #expect(report.localRuntime.recommendedAction == "inspect-local-runtime")
        #expect(report.apps.map(\.id) == ["winapp_notepad"])
        #expect(report.apps.map(\.canRequestLaunch) == [true])
        #expect(report.apps.map(\.canLaunchNow) == [true])
        #expect(report.mirrorSessions.map(\.windowId) == ["hwnd:0003029A"])
        #expect(report.mirrorSessions.map(\.title) == ["Untitled - Notepad"])
        #expect(report.mirrorSessions.map(\.frameStreamStatus) == [.waitingForFirstFrame])
        #expect(report.mirrorSessions.map(\.latestFrameAgeMilliseconds) == [nil])
        #expect(report.mirrorSessions.map(\.latestFrameIntervalMilliseconds) == [nil])
        #expect(report.mirrorSessions.map(\.receivedFrameCount) == [0])
        #expect(report.mirrorSessions.map(\.frameStreamRecommendedAction) == ["wait-for-first-frame"])
        #expect(report.mirrorSessions.map(\.frameStreamRestartCount) == [0])
        #expect(report.mirrorSessions.map(\.latestFrameStreamRestartedAt) == [nil])
        #expect(report.mirrorSessions.map(\.frameStreamRecoveryEscalated) == [false])
        #expect(report.mirrorSessions.map(\.canFocus) == [true])
        #expect(report.mirrorSessions.map(\.canClose) == [true])
        #expect(report.mirrorSessions.map(\.canSendInput) == [true])
        #expect(report.restorableAppIds == ["winapp_notepad"])
        #expect(report.dockIntegration.isEnabled)
        #expect(report.dockIntegration.openWindowCount == 1)
        #expect(report.dockIntegration.pendingLaunchCount == 0)
        #expect(report.dockIntegration.restorableAppCount == 1)
        #expect(report.dockIntegration.restorableWindowCount == 1)
        #expect(report.dockIntegration.badgeLabel == "1")
        #expect(report.dockIntegration.canOpenMainWindow)
        #expect(report.dockIntegration.canBringWindowsAppsForward)
        #expect(report.dockIntegration.canRestorePreviousApps == false)
        #expect(report.dockIntegration.canReconnectPreviousApps == false)
        #expect(report.dockIntegration.canLaunchSelectedApp)
        #expect(report.menuBarIntegration.isEnabled)
        #expect(report.menuBarIntegration.statusTitle == "1 Windows App Open")
        #expect(report.menuBarIntegration.symbolName == "rectangle.stack.fill")
        #expect(report.menuBarIntegration.primaryActionId == "dock.bringWindowsAppsForward")
        #expect(report.menuBarIntegration.primaryActionTitle == "Bring Notepad Forward")
        #expect(report.menuBarIntegration.primaryActionAvailable)
        #expect(report.menuBarIntegration.canBringWindowsAppsForward)
        #expect(report.menuBarIntegration.canLaunchSelectedApp)
        #expect(report.launcherVisibility.isEnabled)
        #expect(report.launcherVisibility.canOpenMainWindow)
        #expect(report.launcherVisibility.shouldHideMainWindow)
        #expect(report.launcherVisibility.keepsDockMenuAvailable)
        #expect(report.launcherVisibility.recommendedAction == "hide-main-window-use-app-windows")
        #expect(report.visibleSurfacePolicy.isEnabled)
        #expect(report.visibleSurfacePolicy.primarySurface == "windows-app-windows")
        #expect(report.visibleSurfacePolicy.expectedVisibleSurfaceCount == 1)
        #expect(report.visibleSurfacePolicy.shouldHideLauncher)
        #expect(report.visibleSurfacePolicy.keepsRecoveryDisplayManual)
        #expect(report.oneScreenUX.isEnabled)
        #expect(report.oneScreenUX.mode == "windows-app-windows")
        #expect(report.oneScreenUX.expectedVisibleSurfaceCount == 1)
        #expect(report.oneScreenUX.usesSinglePrimarySurfaceFamily)
        #expect(report.oneScreenUX.hidesLauncherDuringAppMirroring)
        #expect(report.oneScreenUX.keepsMenuBarControlAvailable)
        #expect(report.oneScreenUX.keepsDockControlAvailable)
        #expect(report.oneScreenUX.canRecoverFromMenuOrDock)
        #expect(report.oneScreenUX.returnsToLauncherWhenNoAppWindows)
        #expect(report.oneScreenUX.keepsDisplayRecoveryManual)
        #expect(report.oneScreenUX.primaryActionId == "runtime.refreshStatus")
        #expect(report.oneScreenUX.heroRunsPrimaryAction)
        #expect(report.macWindowIntegration.isEnabled)
        #expect(report.macWindowIntegration.acceptsGuestWindowEvents)
        #expect(report.macWindowIntegration.opensMacWindowsAutomatically)
        #expect(report.macWindowIntegration.hidesLauncherWhenMirroring)
        #expect(report.macWindowIntegration.mirroredWindowCount == 1)
        #expect(report.macWindowIntegration.foregroundableWindowCount == 1)
        #expect(report.macWindowIntegration.foregroundWindowId == "hwnd:0003029A")
        #expect(report.macWindowIntegration.foregroundWindowTitle == "Untitled - Notepad")
        #expect(report.macWindowIntegration.pendingFrameWindowCount == 1)
        #expect(report.macWindowIntegration.streamingWindowCount == 0)
        #expect(report.macWindowIntegration.freshFrameWindowCount == 0)
        #expect(report.macWindowIntegration.delayedFrameWindowCount == 0)
        #expect(report.macWindowIntegration.staleFrameWindowCount == 0)
        #expect(report.macWindowIntegration.frameLatencyHealth == "waiting")
        #expect(report.macWindowIntegration.frameLatencyBudgetMilliseconds == 1_000)
        #expect(report.macWindowIntegration.frameStaleTimeoutMilliseconds == 5_000)
        #expect(report.macWindowIntegration.slowestFrameWindowId == "hwnd:0003029A")
        #expect(report.macWindowIntegration.slowestFrameWindowTitle == "Untitled - Notepad")
        #expect(report.macWindowIntegration.slowestFrameAgeMilliseconds == 0)
        #expect(report.macWindowIntegration.frameLatencyRecommendedAction == "wait-for-first-frame")
        #expect(report.macWindowIntegration.reason == "Windows app windows are mirrored and waiting for the first app screen frame.")
        #expect(!report.macWindowIntegration.reason.contains("Windows agent"))
        #expect(!report.macWindowIntegration.reason.contains("HWND"))
        #expect(report.quietRuntime.isEnabled)
        #expect(report.quietRuntime.hasOpenedAppWindowThisSession)
        #expect(report.quietRuntime.openWindowCount == 1)
        #expect(report.quietRuntime.canQuietRuntime == false)
        #expect(report.quietRuntime.willQuietAutomatically == false)
        #expect(report.quietRuntime.automaticQuietDelaySeconds == 8)
        #expect(report.quietRuntime.recommendedAction == "keep-running")
        #expect(report.quietRuntime.recommendedStopCommand == nil)
        #expect(report.quietRuntime.reason == "Windows app windows are still open.")
        #expect(report.launchPlan.selectedAppId == "winapp_notepad")
        #expect(report.launchPlan.canRequestSelectedAppLaunch)
        #expect(report.launchPlan.canLaunchSelectedAppNow)
        #expect(report.launchPlan.willOpenAppAutomatically)
        #expect(report.launchPlan.requiresRuntimeStart == false)
        #expect(report.launchPlan.requiresGuestAgent == false)
        #expect(report.launchPlan.recommendedAction == "launch-now")
        #expect(report.launchPlan.recommendedLaunchCommand == "veil-vmctl app-runtime-action --json --action launch --app-id winapp_notepad")
        #expect(report.proofPlan.selectedAppId == "winapp_notepad")
        #expect(report.proofPlan.canRunAppWindowProof)
        #expect(report.proofPlan.canRunCoherenceProof)
        #expect(report.proofPlan.canRunMVPProof)
        #expect(report.proofPlan.recommendedProofKind == "mvp")
        #expect(report.proofPlan.recommendedProofCommand == "veil-vmctl mvp-proof --json --app-id winapp_notepad --require-proved")
        #expect(report.proofPlan.recommendedAppWindowProofCommand == "veil-vmctl app-window-proof --json --app-id winapp_notepad")
        #expect(report.proofPlan.recommendedCoherenceProofCommand == "veil-vmctl coherence-proof --json --app-id winapp_notepad")
        #expect(report.proofPlan.recommendedMVPProofCommand == "veil-vmctl mvp-proof --json --app-id winapp_notepad --require-proved")
        #expect(report.proofPlan.reason == "The Windows app connection can run window, input, and full app checks for the selected app.")
        #expect(!report.proofPlan.reason.contains("Windows agent"))
        #expect(!report.proofPlan.reason.contains("proof"))
        #expect(report.releaseGate.isEnabled)
        #expect(report.releaseGate.requiredStepCount == 5)
        #expect((3...4).contains(report.releaseGate.passingStepCount))
        #expect(report.releaseGate.isPassing == false)
        #expect(report.releaseGate.recommendedAction == "windowsSetup")
        #expect(report.releaseGate.steps.map(\.id) == [
            "windowsSetup",
            "oneScreenPath",
            "openWindowsApp",
            "appCheckEvidence",
            "closeOrRestore"
        ])
        #expect(report.releaseGate.steps.first { $0.id == "oneScreenPath" }?.isPassing == true)
        #expect(report.releaseGate.steps.first { $0.id == "openWindowsApp" }?.nextActionCommand == "veil-vmctl app-runtime-action --json --action launch --app-id winapp_notepad")
        #expect(report.releaseGate.steps.first { $0.id == "closeOrRestore" }?.nextActionCommand == "veil-vmctl app-runtime-action --json --action close-all")
        #expect(report.releaseGate.screenshotSlots.map(\.id) == [
            "preBootLauncher",
            "firstAppLaunch",
            "appWindowOnly",
            "menuRestore",
            "closeQuiet"
        ])
        #expect(report.releaseGate.steps.map(\.title).allSatisfy { !$0.contains("Guest Agent") })
        #expect(report.releaseGate.steps.map(\.title).allSatisfy { !$0.contains("Runtime") })
        #expect(report.releaseGate.steps.map(\.title).allSatisfy { !$0.contains("Proof") })
        #expect(report.releaseGate.steps.map(\.title).allSatisfy { !$0.contains("HWND") })
        #expect(report.primaryNextAction.id == "windowsSetup")
        #expect(report.primaryNextAction.title == "Windows Setup Ready")
        #expect(report.primaryNextAction.source == "releaseGate")
        #expect(report.primaryNextAction.isAvailable)
        #expect(report.primaryNextAction.runsInApp)
        #expect(report.primaryNextAction.actionId == "runtime.refreshStatus")
        #expect(report.primaryNextAction.command == "veil-vmctl qemu-install-status --json")
        #expect(report.primaryNextAction.reason == report.releaseGate.steps.first { $0.id == "windowsSetup" }?.evidence)
        #expect(report.actions.first { $0.id == "dock.openMainWindow" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "dock.bringWindowsAppsForward" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "clipboard.setText" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "windowsApps.restorePrevious" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "macWindows.autoOpen" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "windowsApps.launchSelected" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "runtime.prepareWindows" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "runtime.refreshStatus" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "runtime.startWindowsForApp" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "runtime.repairGuestAgentForApp" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "runtime.prepareSparsePackage" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "dailyUse.verifyIntegrations" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "dailyUse.verifyWindowCapture" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "dailyUse.requestNotificationConsent" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "runtime.recoverDisplay" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "runtime.fulfillPendingLaunch" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "runtime.waitAgent" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "runtime.quietWhenIdle" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "runtime.stopWhenIdle" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "proof.appWindow" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "proof.coherence" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "proof.mvp" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "proof.recommended" }?.isAvailable == true)

        let actionTitles = report.actions.map(\.title)
        #expect(actionTitles.contains("Repair App Connection"))
        #expect(actionTitles.contains("Check Windows App"))
        #expect(actionTitles.contains("Check App Connection"))
        #expect(actionTitles.contains("Verify Daily Use"))
        #expect(actionTitles.contains("Verify Window Capture"))
        #expect(actionTitles.contains("Check Notifications"))
        #expect(actionTitles.allSatisfy { !$0.contains("Guest Agent") })
        #expect(actionTitles.allSatisfy { !$0.contains("Runtime") })
        #expect(actionTitles.allSatisfy { !$0.contains("Proof") })
        #expect(actionTitles.allSatisfy { !$0.contains("HWND") })
    }

    @Test("menu bar promotes package identity preparation when no Windows app is open")
    @MainActor
    func menuBarPromotesPackageIdentityPreparationWhenNoWindowsAppIsOpen() async throws {
        let service = FakeDashboardService(health: .clipboardReadyWithSparsePackageStatus)
        let model = HostDashboardModel(service: service)

        await model.load()
        let report = model.runtimeStatusReport()

        #expect(report.mirrorSessions.isEmpty)
        #expect(report.dailyUseReadiness.recommendedAction == "prepare-sparse-package")
        #expect(report.dailyUseReadiness.recommendedCommand == "veil-vmctl app-runtime-action --json --action prepare-sparse-package --wait-seconds 120")
        #expect(report.menuBarIntegration.statusTitle == "App Identity Needed")
        #expect(report.menuBarIntegration.symbolName == "shippingbox")
        #expect(report.menuBarIntegration.primaryActionId == "runtime.prepareSparsePackage")
        #expect(report.menuBarIntegration.primaryActionTitle == "Prepare Identity")
        #expect(report.menuBarIntegration.primaryActionAvailable)
    }

    @Test("daily use readiness continues into the strongest app check after package identity")
    @MainActor
    func dailyUseReadinessContinuesIntoStrongestAppCheckAfterPackageIdentity() async throws {
        let service = FakeDashboardService(health: .dailyUseReady)
        let model = HostDashboardModel(service: service)

        await model.load()
        let report = model.runtimeStatusReport()

        #expect(report.connection.capabilities?.packageIdentity == true)
        #expect(report.dailyUseReadiness.packageIdentityReady)
        #expect(report.dailyUseReadiness.packageIdentityStage == "registered")
        #expect(report.dailyUseReadiness.packageIdentitySucceeded == true)
        #expect(report.dailyUseReadiness.packageIdentityMessage == "Sparse package registered and agent restarted with package identity.")
        #expect(report.dailyUseReadiness.packageIdentityEvidencePath?.contains("sparse-package-status.json") == true)
        #expect(report.dailyUseReadiness.borderlessCapturePreflightPassed)
        #expect(report.dailyUseReadiness.borderlessCaptureRecommendedAction == "verify-daily-use-integrations")
        #expect(report.dailyUseReadiness.borderlessCaptureRequirement.contains("borderless Windows Graphics Capture consent"))
        #expect(report.dailyUseReadiness.notificationBridgePreflightPassed)
        #expect(report.dailyUseReadiness.notificationBridgeRecommendedAction == "verify-notification-listener-consent")
        #expect(report.dailyUseReadiness.notificationBridgeRequirement.contains("signed sparse package identity"))
        #expect(report.dailyUseReadiness.printerBridgeEndpointTemplate == "http://10.0.2.2:631/printers/<shared-printer-name>")
        #expect(report.dailyUseReadiness.printerBridgePlanCommand == "veil-vmctl printer-bridge-plan --json --shared-printer <shared-printer-name>")
        #expect(report.dailyUseReadiness.printerBridgeSetupHint.contains("IPP network printer"))
        #expect(report.dailyUseReadiness.recommendedAction == "verify-daily-use-integrations")
        #expect(report.dailyUseReadiness.recommendedCommand == "veil-vmctl app-runtime-action --json --action proof-recommended")
        #expect(report.menuBarIntegration.statusTitle == "App Check Needed")
        #expect(report.menuBarIntegration.symbolName == "checkmark.seal")
        #expect(report.menuBarIntegration.primaryActionId == "dailyUse.verifyIntegrations")
        #expect(report.menuBarIntegration.primaryActionTitle == "Verify Daily Use")
        #expect(report.menuBarIntegration.primaryActionAvailable)
        #expect(report.actions.first { $0.id == "runtime.prepareSparsePackage" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "dailyUse.verifyIntegrations" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "dailyUse.verifyWindowCapture" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "dailyUse.requestNotificationConsent" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "proof.recommended" }?.isAvailable == true)
    }

    @Test("Daily Use readiness blocks notification bridge until Windows listener consent")
    @MainActor
    func dailyUseReadinessBlocksNotificationBridgeUntilWindowsListenerConsent() async throws {
        let service = FakeDashboardService(health: .notificationConsentDenied)
        let model = HostDashboardModel(service: service)

        await model.load()
        let report = model.runtimeStatusReport()

        #expect(report.connection.notificationListener?.accessStatus == "denied")
        #expect(report.connection.notificationListener?.canListen == false)
        #expect(report.dailyUseReadiness.packageIdentityReady)
        #expect(report.dailyUseReadiness.notificationBridgePreflightPassed == false)
        #expect(report.dailyUseReadiness.notificationBridgeRecommendedAction == "enable-notification-listener-settings")
        #expect(report.notificationBridge.canReceiveNotifications == false)
        #expect(report.notificationBridge.recommendedAction == "enable-notification-listener-settings")
        #expect(report.notificationBridge.reason.contains("listener consent"))
        #expect(report.actions.first { $0.id == "dailyUse.requestNotificationConsent" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "dailyUse.verifyNotifications" }?.isAvailable == false)
        #expect(report.menuBarIntegration.statusTitle == "Notifications Need Access")
        #expect(report.menuBarIntegration.symbolName == "bell.badge")
        #expect(report.menuBarIntegration.primaryActionId == "dailyUse.requestNotificationConsent")
        #expect(report.menuBarIntegration.primaryActionTitle == "Allow Notifications")
        #expect(report.menuBarIntegration.primaryActionAvailable)
        #expect(report.oneScreenUX.primaryActionId == "dailyUse.requestNotificationConsent")
        #expect(report.oneScreenUX.heroRunsPrimaryAction)
        #expect(report.launchOnboarding.primaryActionId == "dailyUse.requestNotificationConsent")
        #expect(report.launchOnboarding.canContinueInApp)
    }

    @Test("Daily Use readiness allows notification proof after Windows listener consent")
    @MainActor
    func dailyUseReadinessAllowsNotificationProofAfterWindowsListenerConsent() async throws {
        let service = FakeDashboardService(health: .notificationConsentAllowed)
        let model = HostDashboardModel(service: service)

        await model.load()
        let report = model.runtimeStatusReport()

        #expect(report.connection.notificationListener?.accessStatus == "allowed")
        #expect(report.connection.notificationListener?.canListen == true)
        #expect(report.dailyUseReadiness.notificationBridgePreflightPassed)
        #expect(report.dailyUseReadiness.notificationBridgeRecommendedAction == "run-notification-proof")
        #expect(report.notificationBridge.canReceiveNotifications)
        #expect(report.notificationBridge.deliveredNotificationCount == 0)
        #expect(report.notificationBridge.recommendedAction == "run-notification-proof")
        #expect(report.notificationBridge.reason.contains("run notification-proof"))
        #expect(report.actions.first { $0.id == "dailyUse.requestNotificationConsent" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "dailyUse.verifyNotifications" }?.isAvailable == true)
        #expect(report.menuBarIntegration.primaryActionId == "dailyUse.verifyNotifications")
        #expect(report.menuBarIntegration.primaryActionTitle == "Check Notifications")
        #expect(report.oneScreenUX.primaryActionId == "dailyUse.verifyNotifications")
        #expect(report.oneScreenUX.heroRunsPrimaryAction)
    }

    @Test("Daily Use readiness prefers multi-app proof when every target app is launchable")
    @MainActor
    func dailyUseReadinessPrefersMultiAppProofWhenEveryTargetAppIsLaunchable() async throws {
        let service = FakeDashboardService(
            health: .dailyUseReady,
            apps: [.notepad, .calculator, .paint]
        )
        let model = HostDashboardModel(service: service)

        await model.load()
        let report = model.runtimeStatusReport()

        #expect(report.proofPlan.canRunMultiAppProof)
        #expect(report.proofPlan.recommendedMultiAppProofCommand == "veil-vmctl multi-app-proof --json --require-complete")
        #expect(report.dailyUseReadiness.recommendedAction == "verify-daily-use-integrations")
        #expect(report.dailyUseReadiness.recommendedCommand == "veil-vmctl app-runtime-action --json --action proof-multi-app")
        #expect(report.actions.first { $0.id == "dailyUse.verifyIntegrations" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "proof.multiApp" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "dailyUse.verifyNotifications" }?.isAvailable == false)
        #expect(report.menuBarIntegration.primaryActionId == "dailyUse.verifyIntegrations")
        #expect(report.oneScreenUX.primaryActionId == "dailyUse.verifyIntegrations")
        #expect(report.oneScreenUX.heroRunsPrimaryAction)
    }

    @Test("Daily Use window capture action is available between package identity and capture readiness")
    @MainActor
    func dailyUseWindowCaptureActionIsAvailableBetweenPackageIdentityAndCaptureReadiness() async throws {
        let service = FakeDashboardService(health: .packageIdentityWithoutWindowCapture)
        let model = HostDashboardModel(service: service)

        await model.load()
        let report = model.runtimeStatusReport()

        #expect(report.connection.capabilities?.packageIdentity == true)
        #expect(report.connection.capabilities?.windowCapture == false)
        #expect(report.dailyUseReadiness.packageIdentityReady)
        #expect(report.dailyUseReadiness.borderlessCapturePreflightPassed == false)
        #expect(report.dailyUseReadiness.borderlessCaptureRecommendedAction == "verify-window-capture")
        #expect(report.dailyUseReadiness.notificationBridgeRecommendedAction == "verify-notification-listener-consent")
        #expect(report.dailyUseReadiness.recommendedAction == "verify-window-capture")
        #expect(report.dailyUseReadiness.recommendedCommand == "veil-vmctl app-runtime-status --json")
        #expect(report.actions.first { $0.id == "runtime.prepareSparsePackage" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "dailyUse.verifyWindowCapture" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "dailyUse.verifyIntegrations" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "dailyUse.requestNotificationConsent" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "dailyUse.verifyNotifications" }?.isAvailable == false)
        #expect(report.menuBarIntegration.statusTitle == "App Screen Check Needed")
        #expect(report.menuBarIntegration.symbolName == "rectangle.dashed")
        #expect(report.menuBarIntegration.primaryActionId == "dailyUse.verifyWindowCapture")
        #expect(report.menuBarIntegration.primaryActionTitle == "Check App Screen")
        #expect(report.menuBarIntegration.primaryActionAvailable)
        #expect(report.oneScreenUX.primaryActionId == "dailyUse.verifyWindowCapture")
        #expect(report.oneScreenUX.heroRunsPrimaryAction)
        #expect(report.launchOnboarding.primaryActionId == "dailyUse.verifyWindowCapture")
        #expect(report.launchOnboarding.canContinueInApp)
    }

    @Test("reports quiet runtime readiness after the final Windows app window closes")
    @MainActor
    func reportsQuietRuntimeReadinessAfterFinalWindowCloses() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        _ = await model.closeMirrorSession(windowId: "hwnd:0003029A")
        let report = model.runtimeStatusReport()

        #expect(model.hasOpenedAppWindowThisSession)
        #expect(model.canQuietRuntimeWhenIdle)
        #expect(report.mirrorSessions.isEmpty)
        #expect(report.quietRuntime.hasOpenedAppWindowThisSession)
        #expect(report.quietRuntime.openWindowCount == 0)
        #expect(report.quietRuntime.canQuietRuntime)
        #expect(report.quietRuntime.willQuietAutomatically)
        #expect(report.quietRuntime.automaticQuietDelaySeconds == 8)
        // No snapshot was supplied, so session persistence is unknown and the honest resolution is to
        // stop rather than promise a suspend Veil cannot deliver.
        #expect(report.quietRuntime.quietMode == "stop")
        #expect(report.quietRuntime.canSuspendSession == false)
        #expect(report.quietRuntime.recommendedAction == "stop-runtime")
        #expect(report.quietRuntime.recommendedSuspendCommand == nil)
        #expect(report.quietRuntime.recommendedStopCommand == "veil-vmctl app-runtime-action --json --action stop-runtime")
        #expect(report.quietRuntime.reason.contains("open apps will not survive"))
        #expect(!report.quietRuntime.reason.contains("live agent"))
        #expect(!report.quietRuntime.reason.contains("runtime"))
        #expect(report.guestAgentDiagnostics.isConnected)
        #expect(report.guestAgentDiagnostics.recommendedAction == "run-app-window-proof")
        #expect(report.macWindowIntegration.acceptsGuestWindowEvents)
        #expect(report.macWindowIntegration.hidesLauncherWhenMirroring == false)
        #expect(report.macWindowIntegration.mirroredWindowCount == 0)
        #expect(report.macWindowIntegration.foregroundWindowId == nil)
        #expect(report.macWindowIntegration.foregroundWindowTitle == nil)
        #expect(report.launcherVisibility.shouldHideMainWindow == false)
        #expect(report.launcherVisibility.recommendedAction == "show-launcher")
        #expect(report.visibleSurfacePolicy.primarySurface == "launcher")
        #expect(report.visibleSurfacePolicy.expectedVisibleSurfaceCount == 1)
        #expect(report.visibleSurfacePolicy.shouldHideLauncher == false)
        #expect(report.visibleSurfacePolicy.keepsRecoveryDisplayManual)
        #expect(report.oneScreenUX.mode == "launcher")
        #expect(report.oneScreenUX.expectedVisibleSurfaceCount == 1)
        #expect(report.oneScreenUX.usesSinglePrimarySurfaceFamily)
        #expect(report.oneScreenUX.hidesLauncherDuringAppMirroring)
        #expect(report.oneScreenUX.keepsMenuBarControlAvailable)
        #expect(report.oneScreenUX.keepsDockControlAvailable)
        #expect(report.oneScreenUX.canRecoverFromMenuOrDock)
        #expect(report.oneScreenUX.returnsToLauncherWhenNoAppWindows)
        #expect(report.oneScreenUX.keepsDisplayRecoveryManual)
        #expect(report.oneScreenUX.heroRunsPrimaryAction)
        #expect(report.proofPlan.selectedAppId == "winapp_notepad")
        #expect(report.proofPlan.canRunAppWindowProof)
        #expect(report.proofPlan.canRunCoherenceProof == false)
        #expect(report.proofPlan.canRunMVPProof == false)
        #expect(report.proofPlan.recommendedProofKind == "app-window")
        #expect(report.proofPlan.recommendedProofCommand == "veil-vmctl app-window-proof --json --app-id winapp_notepad")
        #expect(report.proofPlan.recommendedAppWindowProofCommand == "veil-vmctl app-window-proof --json --app-id winapp_notepad")
        #expect(report.proofPlan.recommendedCoherenceProofCommand == nil)
        #expect(report.proofPlan.recommendedMVPProofCommand == nil)
        #expect(report.actions.first { $0.id == "runtime.quietWhenIdle" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "runtime.waitAgent" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "runtime.stopWhenIdle" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "proof.appWindow" }?.isAvailable == true)
        #expect(report.actions.first { $0.id == "proof.coherence" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "proof.mvp" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "proof.recommended" }?.isAvailable == true)

        let stoppedRuntime = WindowsAppRuntimeLocalRuntimeStatus(
            isKnown: true,
            state: .stopped,
            bootReady: true,
            canStart: true,
            isRunning: false,
            windowsInstalled: true,
            recommendedAction: "start-runtime",
            recommendedInstallStatusCommand: "veil-vmctl qemu-install-status --json",
            reason: "The local Windows runtime is already stopped."
        )
        let stoppedReport = model.runtimeStatusReport(localRuntime: stoppedRuntime)

        #expect(stoppedReport.quietRuntime.canQuietRuntime == false)
        #expect(stoppedReport.quietRuntime.willQuietAutomatically == false)
        #expect(stoppedReport.quietRuntime.recommendedAction == "already-quiet")
        #expect(stoppedReport.quietRuntime.recommendedStopCommand == nil)
        #expect(stoppedReport.quietRuntime.reason == "All Windows app windows are closed and Windows is already quiet.")
        #expect(stoppedReport.actions.first { $0.id == "runtime.quietWhenIdle" }?.isAvailable == false)
        #expect(stoppedReport.actions.first { $0.id == "runtime.stopWhenIdle" }?.isAvailable == false)
    }

    @Test("reports passing release gate when setup app check and restore evidence are present")
    @MainActor
    func reportsPassingReleaseGateWhenEvidenceIsPresent() async throws {
        let service = FakeDashboardService(health: .clipboardReady)
        let model = HostDashboardModel(service: service)

        await model.load()
        await model.launchNotepad()

        let localRuntime = WindowsAppRuntimeLocalRuntimeStatus(
            isKnown: true,
            state: .running,
            bootReady: true,
            canStart: false,
            isRunning: true,
            windowsInstalled: true,
            recommendedAction: "wait-for-guest-agent",
            recommendedInstallStatusCommand: "veil-vmctl qemu-install-status --json",
            reason: "Windows is installed and ready for app checks."
        )
        let macWindowIntegration = model.macWindowIntegrationStatus()
        let launcherVisibility = model.launcherVisibilityStatus(
            macWindowIntegration: macWindowIntegration
        )
        let visibleSurfacePolicy = model.visibleSurfacePolicyStatus(
            launcherVisibility: launcherVisibility,
            macWindowIntegration: macWindowIntegration
        )
        let releaseGate = model.releaseGateStatus(
            localRuntime: localRuntime,
            launcherVisibility: launcherVisibility,
            visibleSurfacePolicy: visibleSurfacePolicy,
            macWindowIntegration: macWindowIntegration,
            quietRuntime: model.quietRuntimeStatus(localRuntime: localRuntime),
            launchPlan: model.launchPlanStatus(localRuntime: localRuntime),
            pendingLaunch: model.pendingLaunchStatus(),
            proofPlan: model.proofPlanStatus(),
            proofArtifacts: WindowsAppRuntimeProofArtifactStatus(
                diagnosticsDirectory: "/tmp/Veil/Diagnostics",
                recommendedProofDirectory: "/tmp/Veil/Diagnostics/Recommended Proof",
                notificationProofDirectory: "/tmp/Veil/Diagnostics/Notification Proof",
                printerProofDirectory: "/tmp/Veil/Diagnostics/Printer Proof",
                latestProofKind: "mvp",
                latestProofPath: "/tmp/Veil/Diagnostics/Recommended Proof/mvp-proof-latest.json",
                latestProofFileName: "mvp-proof-latest.json",
                latestProofModifiedAt: Date(timeIntervalSince1970: 1_700_000_100),
                reason: "Latest app check artifact is available in Veil diagnostics."
            )
        )

        #expect(releaseGate.requiredStepCount == 5)
        #expect(releaseGate.passingStepCount == 5)
        #expect(releaseGate.isPassing)
        #expect(releaseGate.recommendedAction == "ready-for-release-card")
        #expect(releaseGate.reason == "The one-screen Windows app release gate has current setup, launch, app check, and close or restore evidence.")
        #expect(releaseGate.steps.first { $0.id == "appCheckEvidence" }?.state == "passed")
        #expect(releaseGate.steps.first { $0.id == "closeOrRestore" }?.state == "ready")
        #expect(releaseGate.steps.first { $0.id == "closeOrRestore" }?.nextActionCommand == "veil-vmctl app-runtime-action --json --action close-all")
    }

    @Test("reports latest proof artifact from diagnostics")
    @MainActor
    func reportsLatestProofArtifactFromDiagnostics() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)
        let diagnosticsDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("veil-proof-artifacts-\(UUID().uuidString)", isDirectory: true)
        let appWindowDirectory = diagnosticsDirectory
            .appendingPathComponent("App Window Proof", isDirectory: true)
        let recommendedDirectory = diagnosticsDirectory
            .appendingPathComponent("Recommended Proof", isDirectory: true)
        let notificationProofDirectory = diagnosticsDirectory
            .appendingPathComponent("Notification Proof", isDirectory: true)
        let printerProofDirectory = diagnosticsDirectory
            .appendingPathComponent("Printer Proof", isDirectory: true)
        try FileManager.default.createDirectory(at: appWindowDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: recommendedDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: notificationProofDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: printerProofDirectory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: diagnosticsDirectory)
        }

        let olderProofURL = appWindowDirectory.appendingPathComponent("app-window-proof.json")
        let calculatorProofURL = appWindowDirectory.appendingPathComponent("calculator-app-window-proof.json")
        let paintProofURL = appWindowDirectory.appendingPathComponent("paint-app-window-proof.json")
        let latestProofURL = recommendedDirectory.appendingPathComponent("mvp-proof-latest.json")
        let notificationProofURL = notificationProofDirectory.appendingPathComponent("notification-proof.json")
        let printerProofURL = printerProofDirectory.appendingPathComponent("printer-bridge-proof.json")
        try Data("{}".utf8).write(to: olderProofURL)
        try Data(
            """
            {
              "kind": "windowsAppWindowProof",
              "appId": "winapp_calculator",
              "firstFrameLatency": {
                "measurement": "first-frame",
                "elapsedMilliseconds": 780,
                "freshFrameBudgetMilliseconds": 1000,
                "staleFrameTimeoutMilliseconds": 5000,
                "recommendedAction": "none"
              }
            }
            """.utf8
        ).write(to: calculatorProofURL)
        try Data(
            """
            {
              "kind": "windowsAppWindowProof",
              "appId": "winapp_paint",
              "firstFrameLatency": {
                "measurement": "first-frame",
                "elapsedMilliseconds": 5400,
                "freshFrameBudgetMilliseconds": 1000,
                "staleFrameTimeoutMilliseconds": 5000,
                "recommendedAction": "tune-frame-latency"
              }
            }
            """.utf8
        ).write(to: paintProofURL)
        try Data(
            """
            {
              "kind": "windowsMVPProof",
              "appId": "winapp_notepad",
              "coherence": {
                "initialFrameLatency": {
                  "measurement": "initial-frame",
                  "elapsedMilliseconds": 900,
                  "freshFrameBudgetMilliseconds": 1000,
                  "staleFrameTimeoutMilliseconds": 5000,
                  "recommendedAction": "none"
                },
                "postInputFrameLatency": {
                  "measurement": "post-input-frame",
                  "elapsedMilliseconds": 1400,
                  "freshFrameBudgetMilliseconds": 1000,
                  "staleFrameTimeoutMilliseconds": 5000,
                  "recommendedAction": "measure-again"
                }
              }
            }
            """.utf8
        ).write(to: latestProofURL)
        try Data(
            """
            {
              "kind": "windowsNotificationProof",
              "endpoint": "ws://127.0.0.1:18444",
              "status": "proved",
              "notification": {
                "type": "notification.received",
                "notificationId": "toast:winapp_notepad:0001",
                "title": "Notepad",
                "receivedAt": "2026-07-10T12:15:00Z"
              }
            }
            """.utf8
        ).write(to: notificationProofURL)
        try Data(
            """
            {
              "kind": "windowsPrinterBridgeProof",
              "status": "proved",
              "evidencePath": "/tmp/Veil/printer-test-page.pdf",
              "evidenceFileName": "printer-test-page.pdf",
              "evidenceByteCount": 4096,
              "evidenceModifiedAt": "2026-07-10T12:20:00Z",
              "plan": {
                "sharedPrinterName": "Office Printer",
                "windowsPrinterName": "Veil Mac Printer",
                "ippEndpoint": "http://10.0.2.2:631/printers/Office%20Printer"
              }
            }
            """.utf8
        ).write(to: printerProofURL)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)],
            ofItemAtPath: olderProofURL.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_700_000_050)],
            ofItemAtPath: calculatorProofURL.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_700_000_075)],
            ofItemAtPath: paintProofURL.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_700_000_100)],
            ofItemAtPath: latestProofURL.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_700_000_125)],
            ofItemAtPath: notificationProofURL.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_700_000_150)],
            ofItemAtPath: printerProofURL.path
        )

        let artifacts = model.proofArtifactStatus(diagnosticsDirectory: diagnosticsDirectory)

        #expect(artifacts.diagnosticsDirectory == diagnosticsDirectory.path)
        #expect(artifacts.recommendedProofDirectory == recommendedDirectory.path)
        #expect(artifacts.notificationProofDirectory == notificationProofDirectory.path)
        #expect(artifacts.printerProofDirectory == printerProofDirectory.path)
        #expect(artifacts.multiAppProofTargetAppIds == ["winapp_notepad", "winapp_calculator", "winapp_paint"])
        #expect(artifacts.multiAppProofCoverageCount == 3)
        #expect(artifacts.multiAppProofCoverageHealth == "complete")
        #expect(artifacts.latestProofsByApp.map(\.appId) == ["winapp_notepad", "winapp_calculator", "winapp_paint"])
        #expect(artifacts.latestProofsByApp[0].latestProofKind == "mvp")
        #expect(artifacts.latestProofsByApp[1].latestProofLatencyHealth == "healthy")
        #expect(artifacts.latestProofsByApp[2].latestProofLatencyHealth == "stale")
        #expect(artifacts.latestProofsByApp[2].latestProofLatencyRecommendedAction == "tune-frame-latency")
        #expect(artifacts.latestProofKind == "mvp")
        #expect(artifacts.latestProofPath?.hasSuffix("/Recommended Proof/mvp-proof-latest.json") == true)
        #expect(artifacts.latestProofFileName == "mvp-proof-latest.json")
        #expect(artifacts.latestProofModifiedAt == Date(timeIntervalSince1970: 1_700_000_100))
        #expect(artifacts.latestProofLatencyHealth == "delayed")
        #expect(artifacts.latestProofSlowestLatencyMeasurement == "post-input-frame")
        #expect(artifacts.latestProofSlowestLatencyMilliseconds == 1_400)
        #expect(artifacts.latestProofLatencyBudgetMilliseconds == 1_000)
        #expect(artifacts.latestProofStaleTimeoutMilliseconds == 5_000)
        #expect(artifacts.latestProofLatencyRecommendedAction == "measure-again")
        #expect(artifacts.latestNotificationProofPath?.hasSuffix("/Notification Proof/notification-proof.json") == true)
        #expect(artifacts.latestNotificationProofFileName == "notification-proof.json")
        #expect(artifacts.latestNotificationProofModifiedAt == Date(timeIntervalSince1970: 1_700_000_125))
        #expect(artifacts.latestNotificationProofStatus == "proved")
        #expect(artifacts.latestNotificationProofId == "toast:winapp_notepad:0001")
        #expect(artifacts.latestNotificationProofTitle == "Notepad")
        #expect(artifacts.latestNotificationProofReceivedAt == ISO8601DateFormatter().date(from: "2026-07-10T12:15:00Z"))
        #expect(artifacts.latestPrinterBridgeProofPath?.hasSuffix("/Printer Proof/printer-bridge-proof.json") == true)
        #expect(artifacts.latestPrinterBridgeProofFileName == "printer-bridge-proof.json")
        #expect(artifacts.latestPrinterBridgeProofModifiedAt == Date(timeIntervalSince1970: 1_700_000_150))
        #expect(artifacts.latestPrinterBridgeProofStatus == "proved")
        #expect(artifacts.latestPrinterBridgeProofEvidencePath == "/tmp/Veil/printer-test-page.pdf")
        #expect(artifacts.latestPrinterBridgeProofEvidenceFileName == "printer-test-page.pdf")
        #expect(artifacts.latestPrinterBridgeProofEvidenceByteCount == 4096)
        #expect(artifacts.latestPrinterBridgeProofEvidenceModifiedAt == ISO8601DateFormatter().date(from: "2026-07-10T12:20:00Z"))
        #expect(artifacts.latestPrinterBridgeProofSharedPrinterName == "Office Printer")
        #expect(artifacts.latestPrinterBridgeProofWindowsPrinterName == "Veil Mac Printer")
        #expect(artifacts.latestPrinterBridgeProofIppEndpoint == "http://10.0.2.2:631/printers/Office%20Printer")
        #expect(artifacts.reason == "Latest app check artifact is available in Veil diagnostics.")
    }

    @Test("reuses the existing app window for repeated default launches")
    @MainActor
    func reusesExistingAppWindowForRepeatedDefaultLaunches() async throws {
        let service = FakeDashboardService()
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        await model.launchNotepad()

        #expect(model.activeWindows.count == 1)
        #expect(model.activeWindows.first?.windowId == "hwnd:0003029A")
        #expect(model.activeWindows.first?.title == "Untitled - Notepad")
        #expect(service.launchCount == 1)
        #expect(service.restoreCount == 1)
    }

    @Test("coalesces concurrent launches for the same Windows app")
    @MainActor
    func coalescesConcurrentSameAppLaunches() async throws {
        let service = FakeDashboardService(launchDelay: .milliseconds(50))
        let model = HostDashboardModel(service: service)

        async let firstLaunch = model.launchNotepad()
        async let secondLaunch = model.launchNotepad()
        let results = await [firstLaunch, secondLaunch]

        #expect(results.compactMap { $0 }.map(\.window.windowId) == [
            "hwnd:0003029A",
            "hwnd:0003029A"
        ])
        #expect(service.launchCount == 1)
        #expect(service.restoreCount == 0)
        #expect(model.mirrorSessions.map(\.id) == ["hwnd:0003029A"])
    }

    @Test("allows a retry after a coalesced app launch fails")
    @MainActor
    func allowsRetryAfterAppLaunchFailure() async throws {
        let service = FakeDashboardService(error: VeilHostError.appMissing("winapp_notepad"))
        let model = HostDashboardModel(service: service)

        let failedLaunch = await model.launchNotepad()
        service.error = nil
        let retriedLaunch = await model.launchNotepad()

        #expect(failedLaunch == nil)
        #expect(retriedLaunch?.window.windowId == "hwnd:0003029A")
        #expect(service.launchCount == 1)
        #expect(model.phase == .connected)
    }

    @Test("stores service failures as user visible errors")
    @MainActor
    func storesServiceFailures() async throws {
        let service = FakeDashboardService(error: VeilHostError.appMissing("winapp_notepad"))
        let model = HostDashboardModel(service: service)

        await model.load()

        #expect(model.phase == .failed)
        #expect(model.errorMessage == "The Windows app winapp_notepad is not available from the Windows agent.")
        #expect(model.canLaunchSelectedApp == false)
    }

    @Test("does not launch when no app is selected")
    @MainActor
    func doesNotLaunchWithoutSelection() async throws {
        let service = FakeDashboardService()
        let model = HostDashboardModel(service: service)

        await model.launchSelectedApp()

        #expect(model.phase == .failed)
        #expect(model.errorMessage == "Select an app before launching.")
        #expect(service.launchCount == 0)
    }

    @Test("launches the selected Windows app")
    @MainActor
    func launchesSelectedWindowsApp() async throws {
        let service = FakeDashboardService(apps: [.calculator])
        let model = HostDashboardModel(service: service)

        await model.load()
        let liveResult = await model.launchSelectedApp()

        #expect(model.selectedAppId == "winapp_calculator")
        #expect(model.canLaunchSelectedApp)
        #expect(model.phase == .connected)
        #expect(model.lastLaunch?.window.appId == "winapp_calculator")
        #expect(model.lastLaunch?.window.title == "Calculator")
        #expect(liveResult?.window.appId == "winapp_calculator")
        #expect(service.launchedAppIds == ["winapp_calculator"])
    }

    @Test("opens a dropped file in the target Windows app")
    @MainActor
    func opensADroppedFileInTheTargetApp() async throws {
        let service = FakeDashboardService(apps: [.notepad])
        let model = HostDashboardModel(service: service)

        let result = await model.openFile(appId: "winapp_notepad", fileName: "notes.txt", contentBase64: "aGVsbG8=")

        #expect(result?.window.appId == "winapp_notepad")
        #expect(model.phase == .connected)
        #expect(model.selectedAppId == "winapp_notepad")
        #expect(service.openedFiles.count == 1)
        #expect(service.openedFiles.first?.fileName == "notes.txt")
        #expect(service.openedFiles.first?.contentBase64 == "aGVsbG8=")
    }

    @Test("opens a shared-folder file through the guest path contract")
    @MainActor
    func opensSharedFolderFileInTheTargetApp() async throws {
        let service = FakeDashboardService(apps: [.notepad])
        let model = HostDashboardModel(service: service)

        let result = await model.openSharedFile(
            appId: "winapp_notepad",
            fileName: "large-report.txt",
            guestPath: #"C:\VeilShared\large-report.txt"#
        )

        #expect(result?.window.appId == "winapp_notepad")
        #expect(model.phase == .connected)
        #expect(service.openedSharedFiles.count == 1)
        #expect(service.openedSharedFiles.first?.guestPath == #"C:\VeilShared\large-report.txt"#)
    }

    @Test("surfaces an error when opening a dropped file fails")
    @MainActor
    func surfacesErrorWhenOpeningADroppedFileFails() async throws {
        let service = FakeDashboardService(error: VeilHostError.appMissing("winapp_notepad"))
        let model = HostDashboardModel(service: service)

        let result = await model.openFile(appId: "winapp_notepad", fileName: "notes.txt", contentBase64: "aGVsbG8=")

        #expect(result == nil)
        #expect(model.phase == .idle)
        #expect(model.errorMessage == nil)
        let refusal = try #require(model.lastFileDropRefusal)
        #expect(refusal.reasonId == "guestRejected")
        #expect(refusal.fileName == "notes.txt")
    }

    @Test("loads demo overview when primary agent is unavailable")
    @MainActor
    func loadsDemoOverviewWhenPrimaryAgentIsUnavailable() async throws {
        let primary = FakeDashboardService(error: URLError(.cannotConnectToHost))
        let service = FallbackHostDashboardService(
            primary: primary,
            fallback: DemoHostDashboardService(),
            primaryEndpointDescription: "ws://127.0.0.1:18444"
        )
        let model = HostDashboardModel(service: service)

        await model.load()

        #expect(model.phase == .connected)
        #expect(model.errorMessage == nil)
        #expect(model.health?.agentVersion == "demo-0.1.0")
        #expect(model.connectionMode == .demo)
        #expect(model.hasLiveAgentConnection == false)
        #expect(model.guestAgentInstallEvidence == nil)
        #expect(model.statusText == "Demo mode: Windows agent unavailable")
        #expect(model.connectionDetail == "No Windows agent reachable at ws://127.0.0.1:18444. Showing built-in demo data.")
        #expect(model.agentDiagnostic?.status == .unavailable)
        #expect(model.agentDiagnostic?.endpoint == "ws://127.0.0.1:18444")
        #expect(model.agentDiagnostic?.nextActions.contains("Inside Windows, run Veil Shared\\Veil Guest Agent\\Install Veil Agent.cmd.") == true)
        #expect(model.agentDiagnostic?.nextActions.contains("If the agent still does not connect, run Veil Shared\\Veil Guest Agent\\Collect Veil Agent Diagnostics.cmd and inspect the desktop ZIP.") == true)
        let report = model.runtimeStatusReport(agentEndpoint: "ws://127.0.0.1:18444")
        #expect(report.connection.agentVersion == nil)
        #expect(report.connection.os == nil)
        #expect(report.connection.capabilities == nil)
        #expect(report.guestAgentDiagnostics.endpoint == "ws://127.0.0.1:18444")
        #expect(report.guestAgentDiagnostics.isConnected == false)
        #expect(report.guestAgentDiagnostics.recommendedAction == "diagnose-agent")
        #expect(report.guestAgentDiagnostics.diagnosticCommand == "veil-host-probe --diagnose-agent")
        #expect(report.guestAgentDiagnostics.waitCommand == "veil-vmctl guest-agent-wait --json --wait-seconds 30")
        let blockedRuntime = WindowsAppRuntimeLocalRuntimeStatus(
            isKnown: true,
            state: .stopped,
            bootReady: false,
            canStart: false,
            isRunning: false,
            windowsInstalled: false,
            recommendedAction: "prepare-local-runtime",
            recommendedInstallStatusCommand: "veil-vmctl qemu-install-status --json",
            recommendedPrepareCommand: "veil-vmctl prepare --installer /path/to/Windows.iso",
            reason: "Installer media must be re-selected before boot."
        )
        let blockedReport = model.runtimeStatusReport(
            agentEndpoint: "ws://127.0.0.1:18444",
            localRuntime: blockedRuntime
        )
        #expect(blockedReport.localRuntime.bootReady == false)
        #expect(blockedReport.launchPlan.recommendedAction == "prepare-local-runtime")
        #expect(blockedReport.launchPlan.willOpenAppAutomatically == false)
        #expect(blockedReport.launchPlan.requiresRuntimeStart)
        #expect(blockedReport.launchPlan.recommendedStartCommand == nil)
        #expect(blockedReport.actions.first { $0.id == "runtime.startWindowsForApp" }?.isAvailable == false)
        #expect(blockedReport.actions.first { $0.id == "runtime.waitAgent" }?.isAvailable == true)
        #expect(model.apps.map(\.id).contains("winapp_notepad"))
        #expect(model.canLaunchSelectedApp == false)
    }

    @Test("local runtime prepare command uses selected installer and drivers")
    @MainActor
    func localRuntimePrepareCommandUsesSelectedMedia() {
        let model = HostDashboardModel(service: FakeDashboardService())
        let snapshot = VMRuntimeSnapshot(
            state: .stopped,
            virtualizationAvailable: true,
            architecture: "arm64",
            minimumOSSupported: true,
            profileName: "Windows 11 Arm",
            installerMediaPath: "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso",
            driverMediaPath: "/Users/test/Downloads/virtio drivers.iso",
            virtualDiskPath: "/Users/test/Virtual Machines/Windows 11 Arm.img",
            preflightChecks: [
                VMPreflightCheck(
                    id: "installer-media",
                    title: "Installer media",
                    detail: "Installer media is in Downloads. Re-select it with the file picker so Veil can store macOS file access before starting Windows.",
                    state: .failed
                )
            ],
            installEvidence: VMInstallEvidenceSummary(
                kind: .setupBlocked,
                isInstalled: false,
                title: "Setup blocked",
                detail: "Installer media is in Downloads."
            ),
            bootReady: false,
            windowsInstalled: false,
            detail: "Installer media requires file picker access."
        )

        let status = model.localRuntimeStatus(snapshot: snapshot)

        #expect(status.recommendedAction == "prepare-local-runtime")
        #expect(status.canStart == false)
        #expect(status.installEvidence?.kind == .setupBlocked)
        #expect(status.installEvidence?.isInstalled == false)
        #expect(status.recommendedPrepareCommand == "veil-vmctl prepare --installer /Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso --drivers '/Users/test/Downloads/virtio drivers.iso'")
    }

    @Test("runtime status upgrades profile install flag to live guest agent evidence")
    @MainActor
    func runtimeStatusUpgradesProfileInstallFlagToLiveGuestAgentEvidence() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)
        await model.load()

        let localRuntime = WindowsAppRuntimeLocalRuntimeStatus(
            isKnown: true,
            state: .running,
            bootReady: true,
            canStart: false,
            isRunning: true,
            windowsInstalled: true,
            installEvidence: VMInstallEvidenceSummary(
                kind: .profileFlag,
                isInstalled: true,
                title: "Windows installed",
                detail: "The local profile is marked installed."
            ),
            recommendedAction: "wait-for-guest-agent",
            recommendedInstallStatusCommand: "veil-vmctl qemu-install-status --json",
            reason: "The local Windows runtime is already running."
        )

        let report = model.runtimeStatusReport(localRuntime: localRuntime)

        #expect(report.connection.hasLiveAgentConnection)
        #expect(report.localRuntime.windowsInstalled)
        #expect(report.localRuntime.installEvidence?.kind == .guestAgent)
        #expect(report.localRuntime.installEvidence?.isInstalled == true)
        #expect(report.localRuntime.installEvidence?.detail.contains("0.1.0") == true)
    }

    @Test("a Windows on disk without the agent is not sent to display recovery for a stale preview")
    @MainActor
    func localRuntimeWaitsForAgentWhenWindowsBootManagerIsRegistered() {
        let model = HostDashboardModel(service: FakeDashboardService())
        let snapshot = VMRuntimeSnapshot(
            state: .running,
            virtualizationAvailable: true,
            architecture: "arm64",
            minimumOSSupported: true,
            profileName: "Windows 11 Arm",
            virtualDiskPath: "/Users/test/Virtual Machines/Windows 11 Arm.img",
            latestConsoleLaunch: VMConsoleLaunchEvidence(
                provider: "QEMU/HVF",
                pid: 94195,
                processLogPath: "/tmp/qemu.log",
                monitorSocketPath: "/tmp/qemu.sock",
                qmpSocketPath: "/tmp/qemu.qmp.sock",
                vncHost: "127.0.0.1",
                vncPort: 5900,
                consoleScreenshotPath: "/tmp/qemu-console.png",
                consoleVisualState: .unknown,
                consoleVisualStateAt: Date(timeIntervalSince1970: 1_000),
                previewStatus: .stale,
                startedAt: Date(timeIntervalSince1970: 1_000)
            ),
            installEvidence: VMInstallEvidenceSummary(
                kind: .windowsBootManager,
                isInstalled: true,
                title: "Windows installed",
                detail: "Windows Setup registered Windows Boot Manager on this disk."
            ),
            bootReady: true,
            detail: "Windows is running."
        )

        let status = model.localRuntimeStatus(snapshot: snapshot)

        #expect(status.consolePreviewStatus == .stale)
        #expect(status.recommendedAction == "wait-for-guest-agent")
        #expect(status.recommendedRecoveryCommand == nil)
    }

    @Test("local runtime reports display recovery when running console preview is stale")
    @MainActor
    func localRuntimeReportsDisplayRecoveryForStalePreview() {
        let model = HostDashboardModel(service: FakeDashboardService())
        let snapshot = VMRuntimeSnapshot(
            state: .running,
            virtualizationAvailable: true,
            architecture: "arm64",
            minimumOSSupported: true,
            profileName: "Windows 11 Arm",
            virtualDiskPath: "/Users/test/Virtual Machines/Windows 11 Arm.img",
            latestConsoleLaunch: VMConsoleLaunchEvidence(
                provider: "QEMU/HVF",
                pid: 94195,
                processLogPath: "/tmp/qemu.log",
                monitorSocketPath: "/tmp/qemu.sock",
                qmpSocketPath: "/tmp/qemu.qmp.sock",
                vncHost: "127.0.0.1",
                vncPort: 5900,
                consoleScreenshotPath: "/tmp/qemu-console.png",
                consoleVisualState: .unknown,
                consoleVisualStateAt: Date(timeIntervalSince1970: 1_000),
                previewStatus: .stale,
                startedAt: Date(timeIntervalSince1970: 1_000)
            ),
            installEvidence: VMInstallEvidenceSummary(
                kind: .guestAgent,
                isInstalled: true,
                title: "Guest agent connected",
                detail: "The guest agent has already been proved for this display recovery check."
            ),
            bootReady: true,
            windowsInstalled: true,
            detail: "Windows is running."
        )

        let status = model.localRuntimeStatus(snapshot: snapshot)

        #expect(status.isRunning)
        #expect(status.installEvidence?.kind == .guestAgent)
        #expect(status.installEvidence?.isInstalled == true)
        #expect(status.consolePreviewStatus == .stale)
        #expect(status.recommendedAction == "recover-runtime-display")
        #expect(status.recommendedDisplayCommand == "veil-vmctl qemu-display-smoke --json")
        #expect(status.recommendedRecoveryCommand == "veil-vmctl qemu-display-smoke --json")
        #expect(status.reason.contains("embedded console preview is stale"))

        let report = model.runtimeStatusReport(localRuntime: status)
        #expect(report.actions.first { $0.id == "runtime.recoverDisplay" }?.isAvailable == true)
        #expect(report.releaseGate.isPassing == false)
        #expect(report.releaseGate.recommendedAction == "windowsSetup")
        #expect(report.releaseGate.steps.first { $0.id == "windowsSetup" }?.isPassing == false)
        #expect(report.releaseGate.steps.first { $0.id == "windowsSetup" }?.nextActionCommand == "veil-vmctl qemu-display-smoke --json")
        #expect(report.primaryNextAction.id == "windowsSetup")
        #expect(report.primaryNextAction.actionId == "runtime.recoverDisplay")
        #expect(report.primaryNextAction.command == "veil-vmctl qemu-display-smoke --json")
    }

    @Test("local runtime waits through a recent blank boot console")
    @MainActor
    func localRuntimeWaitsThroughRecentBlankBootConsole() {
        let model = HostDashboardModel(service: FakeDashboardService())
        let now = Date()
        let snapshot = VMRuntimeSnapshot(
            state: .running,
            virtualizationAvailable: true,
            architecture: "arm64",
            minimumOSSupported: true,
            profileName: "Windows 11 Arm",
            virtualDiskPath: "/Users/test/Virtual Machines/Windows 11 Arm.img",
            latestConsoleLaunch: VMConsoleLaunchEvidence(
                provider: "QEMU/HVF",
                pid: 51258,
                processLogPath: "/tmp/qemu.log",
                monitorSocketPath: "/tmp/qemu.sock",
                qmpSocketPath: "/tmp/qemu.qmp.sock",
                vncHost: "127.0.0.1",
                vncPort: 5900,
                consoleScreenshotPath: "/tmp/qemu-console.png",
                consoleScreenshotRefreshedAt: now,
                consoleVisualState: .blank,
                consoleVisualStateAt: now,
                previewStatus: .stale,
                startedAt: now.addingTimeInterval(-5)
            ),
            installEvidence: VMInstallEvidenceSummary(
                kind: .guestAgent,
                isInstalled: true,
                title: "Guest agent installed",
                detail: "The guest agent is installed; live health is still pending."
            ),
            bootReady: true,
            windowsInstalled: true,
            detail: "Windows is running."
        )

        let status = model.localRuntimeStatus(snapshot: snapshot)

        #expect(status.recommendedAction == "wait-for-guest-agent")
        #expect(status.recommendedDisplayCommand == "veil-vmctl qemu-display-smoke --json --wait-seconds 30")
        #expect(status.recommendedRecoveryCommand == nil)
        #expect(status.reason.contains("still booting"))
    }

    @Test("local runtime waits when a newly started console has no classification yet")
    @MainActor
    func localRuntimeWaitsThroughUnclassifiedBootConsole() {
        let model = HostDashboardModel(service: FakeDashboardService())
        let now = Date()
        let snapshot = VMRuntimeSnapshot(
            state: .running,
            virtualizationAvailable: true,
            architecture: "arm64",
            minimumOSSupported: true,
            profileName: "Windows 11 Arm",
            virtualDiskPath: "/Users/test/Virtual Machines/Windows 11 Arm.img",
            latestConsoleLaunch: VMConsoleLaunchEvidence(
                provider: "QEMU/HVF",
                pid: 51258,
                processLogPath: "/tmp/qemu.log",
                monitorSocketPath: "/tmp/qemu.sock",
                qmpSocketPath: "/tmp/qemu.qmp.sock",
                vncHost: "127.0.0.1",
                vncPort: 5900,
                consoleScreenshotPath: "/tmp/qemu-console.png",
                previewStatus: .fresh,
                startedAt: now.addingTimeInterval(-5)
            ),
            installEvidence: VMInstallEvidenceSummary(
                kind: .guestAgent,
                isInstalled: true,
                title: "Guest agent installed",
                detail: "The guest agent is installed; live health is still pending."
            ),
            bootReady: true,
            windowsInstalled: true,
            detail: "Windows is running."
        )

        let status = model.localRuntimeStatus(snapshot: snapshot)

        #expect(status.recommendedAction == "wait-for-guest-agent")
        #expect(status.recommendedRecoveryCommand == nil)
        #expect(status.reason.contains("not observed a usable embedded console"))
    }

    @Test("local runtime calls out a boot stall after the boot grace")
    @MainActor
    func localRuntimeReportsBootStallAfterGrace() {
        let model = HostDashboardModel(service: FakeDashboardService())
        let now = Date()
        let snapshot = VMRuntimeSnapshot(
            state: .running,
            virtualizationAvailable: true,
            architecture: "arm64",
            minimumOSSupported: true,
            profileName: "Windows 11 Arm",
            virtualDiskPath: "/Users/test/Virtual Machines/Windows 11 Arm.img",
            latestConsoleLaunch: VMConsoleLaunchEvidence(
                provider: "QEMU/HVF",
                pid: 51258,
                processLogPath: "/tmp/qemu.log",
                monitorSocketPath: "/tmp/qemu.sock",
                qmpSocketPath: "/tmp/qemu.qmp.sock",
                vncHost: "127.0.0.1",
                vncPort: 5900,
                consoleScreenshotPath: "/tmp/qemu-console.png",
                consoleScreenshotRefreshedAt: now.addingTimeInterval(-240),
                consoleVisualState: .blank,
                consoleVisualStateAt: now.addingTimeInterval(-240),
                previewStatus: .stale,
                startedAt: now.addingTimeInterval(-240)
            ),
            installEvidence: VMInstallEvidenceSummary(
                kind: .guestAgent,
                isInstalled: true,
                title: "Guest agent installed",
                detail: "The guest agent is installed; live health is still pending."
            ),
            bootReady: true,
            windowsInstalled: true,
            detail: "Windows is running."
        )

        let status = model.localRuntimeStatus(snapshot: snapshot)

        #expect(status.recommendedAction == "recover-runtime-display")
        #expect(status.recommendedRecoveryCommand == "veil-vmctl qemu-capture --json")
        #expect(status.recommendedPowerDownCommand == "veil-vmctl app-runtime-action --json --action stop-runtime")
        #expect(status.reason.contains("more than 180 seconds"))
    }

    @Test("live guest agent bypasses stale console preview but still requires a mirrored host window")
    @MainActor
    func liveGuestAgentBypassesStaleConsolePreviewButStillRequiresMirroredHostWindow() async throws {
        let model = HostDashboardModel(service: FakeDashboardService(health: .clipboardReady))
        await model.load()

        let snapshot = VMRuntimeSnapshot(
            state: .running,
            virtualizationAvailable: true,
            architecture: "arm64",
            minimumOSSupported: true,
            profileName: "Windows 11 Arm",
            virtualDiskPath: "/Users/test/Virtual Machines/Windows 11 Arm.img",
            latestConsoleLaunch: VMConsoleLaunchEvidence(
                provider: "QEMU/HVF",
                pid: 94195,
                processLogPath: "/tmp/qemu.log",
                monitorSocketPath: "/tmp/qemu.sock",
                qmpSocketPath: "/tmp/qemu.qmp.sock",
                vncHost: "127.0.0.1",
                vncPort: 5900,
                consoleScreenshotPath: "/tmp/qemu-console.png",
                previewStatus: .unavailable,
                startedAt: Date(timeIntervalSince1970: 1_000)
            ),
            installEvidence: VMInstallEvidenceSummary(
                kind: .setupReady,
                isInstalled: false,
                title: "Windows setup ready",
                detail: "The local profile has not been refreshed yet."
            ),
            bootReady: true,
            windowsInstalled: false,
            detail: "Windows is running."
        )

        let localRuntime = model.localRuntimeStatus(snapshot: snapshot)
        let report = model.runtimeStatusReport(localRuntime: localRuntime)

        #expect(report.connection.hasLiveAgentConnection)
        #expect(report.localRuntime.windowsInstalled)
        #expect(report.localRuntime.installEvidence?.kind == .guestAgent)
        #expect(report.localRuntime.recommendedAction == "guest-agent-connected")
        #expect(report.localRuntime.recommendedRecoveryCommand == nil)
        #expect(report.releaseGate.steps.first { $0.id == "windowsSetup" }?.isPassing == true)
        #expect(report.releaseGate.steps.first { $0.id == "openWindowsApp" }?.isPassing == false)
        #expect(report.releaseGate.recommendedAction == "openWindowsApp")
        #expect(report.primaryNextAction.id == "openWindowsApp")
    }

    @Test("local runtime blocks guest agent repair when attached guest tools media is stale")
    @MainActor
    func localRuntimeBlocksGuestAgentRepairForStaleMedia() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sharedFolderURL = directory.appendingPathComponent("Veil Shared", isDirectory: true)
        let agentBundleURL = sharedFolderURL.appendingPathComponent("Veil Guest Agent", isDirectory: true)
        try FileManager.default.createDirectory(at: agentBundleURL, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }

        let installerURL = directory.appendingPathComponent("Windows.iso")
        let driverURL = directory.appendingPathComponent("virtio-win.iso")
        let mediaURL = sharedFolderURL.appendingPathComponent("VeilAutoInstall.iso")
        let answerURL = sharedFolderURL.appendingPathComponent("Autounattend.xml")
        let scriptURL = agentBundleURL.appendingPathComponent("V.cmd")
        try Data("installer".utf8).write(to: installerURL)
        try Data("drivers".utf8).write(to: driverURL)
        try Data("old media".utf8).write(to: mediaURL)
        try Data("<unattend />".utf8).write(to: answerURL)
        try Data("new script".utf8).write(to: scriptURL)

        let oldDate = Date(timeIntervalSince1970: 1_782_900_000)
        let newDate = Date(timeIntervalSince1970: 1_782_910_000)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: mediaURL.path)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: answerURL.path)
        try FileManager.default.setAttributes([.modificationDate: newDate], ofItemAtPath: scriptURL.path)
        try FileManager.default.setAttributes([.modificationDate: newDate], ofItemAtPath: agentBundleURL.path)

        let snapshot = VMRuntimeSnapshot(
            state: .running,
            virtualizationAvailable: true,
            architecture: "arm64",
            minimumOSSupported: true,
            profileName: "Windows 11 Arm",
            installerMediaPath: installerURL.path,
            driverMediaPath: driverURL.path,
            automaticInstallAnswerFilePath: answerURL.path,
            automaticInstallMediaPath: mediaURL.path,
            installEvidence: VMInstallEvidenceSummary(
                kind: .profileFlag,
                isInstalled: true,
                title: "Windows installed",
                detail: "The profile is marked installed."
            ),
            bootReady: true,
            windowsInstalled: true,
            detail: "Windows is running."
        )
        let model = HostDashboardModel(service: FakeDashboardService())

        let status = model.localRuntimeStatus(snapshot: snapshot)

        #expect(status.recommendedAction == "rebuild-guest-tools-media")
        #expect(status.requiresGuestToolsMediaRebuild)
        #expect(status.canStart == false)
        #expect(status.automaticInstallMediaStatus?.state == .stale)
        #expect(status.recommendedMediaRebuildCommand == "veil-vmctl prepare --installer \(installerURL.path) --drivers \(driverURL.path)")
        #expect(status.recommendedPowerDownCommand == "veil-vmctl app-runtime-action --json --action stop-runtime")
        #expect(status.recommendedPrepareCommand == nil)
        #expect(status.reason.contains("power down Windows"))

        let primary = FakeDashboardService(error: URLError(.cannotConnectToHost))
        let fallback = DemoHostDashboardService()
        let service = FallbackHostDashboardService(
            primary: primary,
            fallback: fallback,
            primaryEndpointDescription: "ws://127.0.0.1:18444"
        )
        let appModel = HostDashboardModel(service: service)
        await appModel.load()
        await appModel.launchSelectedApp()

        let report = appModel.runtimeStatusReport(localRuntime: status)

        #expect(report.localRuntime.requiresGuestToolsMediaRebuild)
        #expect(report.launchPlan.recommendedAction == "rebuild-guest-tools-media-before-launch")
        #expect(report.launchPlan.recommendedRepairCommand == nil)
        #expect(report.launchPlan.willOpenAppAutomatically == false)
        #expect(report.menuBarIntegration.primaryActionId == "runtime.stopWhenIdle")
        #expect(report.menuBarIntegration.primaryActionTitle == "Stop Windows")
        #expect(report.menuBarIntegration.primaryActionAvailable)
        #expect(report.releaseGate.recommendedAction == "windowsSetup")
        #expect(report.releaseGate.steps.first { $0.id == "windowsSetup" }?.nextActionCommand == "veil-vmctl app-runtime-action --json --action stop-runtime")
        #expect(report.primaryNextAction.id == "windowsSetup")
        #expect(report.primaryNextAction.actionId == "runtime.stopWhenIdle")
        #expect(report.actions.first { $0.id == "runtime.repairGuestAgentForApp" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "runtime.startWindowsForApp" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "runtime.stopWhenIdle" }?.isAvailable == true)
    }

    @Test("refresh live agent retries after demo fallback")
    @MainActor
    func refreshLiveAgentRetriesAfterDemoFallback() async throws {
        let primary = FakeDashboardService(error: URLError(.cannotConnectToHost))
        let service = FallbackHostDashboardService(
            primary: primary,
            fallback: DemoHostDashboardService(),
            primaryEndpointDescription: "ws://127.0.0.1:18444"
        )
        let model = HostDashboardModel(service: service)

        await model.load()
        primary.error = nil
        _ = await model.refreshLiveAgentIfNeeded()

        #expect(model.phase == .connected)
        #expect(model.connectionMode == .agent)
        #expect(model.health?.agentVersion == "0.1.0")
        #expect(model.hasLiveAgentConnection)
        #expect(model.connectionDetail == nil)
        #expect(model.agentDiagnostic?.status == .connected)
        #expect(primary.loadCount == 2)
    }

    @Test("queues Notepad launch until live agent connects")
    @MainActor
    func queuesNotepadLaunchUntilLiveAgentConnects() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let pendingLaunchStore = JSONPendingLaunchIntentStore(directory: directory)
        let primary = FakeDashboardService(error: URLError(.cannotConnectToHost))
        let service = FallbackHostDashboardService(
            primary: primary,
            fallback: DemoHostDashboardService(),
            primaryEndpointDescription: "ws://127.0.0.1:18444"
        )
        let model = HostDashboardModel(service: service, pendingLaunchIntentStore: pendingLaunchStore)

        await model.load()
        let queuedResult = await model.launchSelectedApp()

        #expect(model.phase == .connected)
        #expect(model.errorMessage == nil)
        #expect(model.lastLaunch == nil)
        #expect(queuedResult == nil)
        #expect(model.mirrorSessions.isEmpty)
        #expect(model.pendingLaunchAppId == "winapp_notepad")
        #expect(model.connectionMode == .demo)
        #expect(model.connectionDetail == "No Windows agent reachable at ws://127.0.0.1:18444. Showing built-in demo data.")
        #expect(model.launchPlanStatus().selectedAppId == "winapp_notepad")
        #expect(model.launchPlanStatus().pendingLaunchAppId == "winapp_notepad")
        #expect(model.launchPlanStatus().willOpenAppAutomatically)
        #expect(model.launchPlanStatus().requiresRuntimeStart)
        #expect(model.launchPlanStatus().requiresGuestAgent)
        #expect(model.launchPlanStatus().recommendedAction == "start-runtime-for-pending-launch")
        #expect(model.launchPlanStatus().recommendedStartCommand == "veil-vmctl qemu-start --json --wait-seconds 30")
        #expect(model.launchPlanStatus().recommendedWaitCommand == "veil-vmctl guest-agent-wait --json --wait-seconds 30")
        #expect(model.launchPlanStatus().recommendedLaunchCommand == "veil-vmctl app-runtime-action --json --action fulfill-pending")
        let queuedReport = model.runtimeStatusReport()
        #expect(queuedReport.pendingLaunch.isQueued)
        #expect(queuedReport.pendingLaunch.appId == "winapp_notepad")
        #expect(queuedReport.pendingLaunch.willLaunchOnAgentReconnect)
        #expect(queuedReport.pendingLaunch.recommendedAction == "auto-launch-on-agent-reconnect")
        #expect(queuedReport.pendingLaunch.reason == "Veil will launch the queued Windows app after the app connection returns.")
        #expect(queuedReport.dockIntegration.openWindowCount == 0)
        #expect(queuedReport.dockIntegration.pendingLaunchCount == 1)
        #expect(queuedReport.dockIntegration.restorableAppCount == 0)
        #expect(queuedReport.dockIntegration.badgeLabel == "...")
        #expect(queuedReport.menuBarIntegration.statusTitle == "Notepad Waiting")
        #expect(queuedReport.menuBarIntegration.symbolName == "clock.fill")
        #expect(queuedReport.menuBarIntegration.primaryActionId == "runtime.startWindowsForApp")
        #expect(queuedReport.menuBarIntegration.primaryActionTitle == "Open Windows for Notepad")
        #expect(queuedReport.menuBarIntegration.primaryActionAvailable)
        #expect(model.canFulfillPendingLaunch == false)
        #expect(queuedReport.actions.first { $0.id == "runtime.startWindowsForApp" }?.isAvailable == true)
        #expect(queuedReport.actions.first { $0.id == "runtime.repairGuestAgentForApp" }?.isAvailable == false)
        #expect(queuedReport.actions.first { $0.id == "runtime.fulfillPendingLaunch" }?.isAvailable == false)
        #expect(queuedReport.actions.first { $0.id == "runtime.waitAgent" }?.isAvailable == true)
        #expect(try await pendingLaunchStore.load()?.appId == "winapp_notepad")

        let runningRuntime = WindowsAppRuntimeLocalRuntimeStatus(
            isKnown: true,
            state: .running,
            bootReady: true,
            canStart: false,
            isRunning: true,
            windowsInstalled: true,
            recommendedAction: "wait-for-guest-agent",
            recommendedInstallStatusCommand: "veil-vmctl qemu-install-status --json",
            reason: "The local Windows runtime is already running."
        )
        let runningQueuedReport = model.runtimeStatusReport(localRuntime: runningRuntime)
        #expect(runningQueuedReport.launchPlan.recommendedAction == "repair-guest-agent-for-pending-launch")
        #expect(runningQueuedReport.launchPlan.willOpenAppAutomatically)
        #expect(runningQueuedReport.launchPlan.recommendedStartCommand == nil)
        #expect(runningQueuedReport.launchPlan.recommendedWaitCommand == "veil-vmctl guest-agent-wait --json --wait-seconds 30")
        #expect(runningQueuedReport.launchPlan.recommendedRepairCommand == "veil-vmctl app-runtime-action --json --action repair-agent --wait-seconds 120")
        #expect(runningQueuedReport.launchPlan.recommendedLaunchCommand == "veil-vmctl app-runtime-action --json --action fulfill-pending")
        #expect(runningQueuedReport.launchPlan.reason == "Windows is running and the selected app launch is queued; repair or start the guest agent, then open the app automatically.")
        #expect(runningQueuedReport.actions.first { $0.id == "runtime.startWindowsForApp" }?.isAvailable == false)
        #expect(runningQueuedReport.actions.first { $0.id == "runtime.repairGuestAgentForApp" }?.isAvailable == true)
        #expect(runningQueuedReport.actions.first { $0.id == "runtime.fulfillPendingLaunch" }?.isAvailable == false)
        #expect(runningQueuedReport.actions.first { $0.id == "runtime.waitAgent" }?.isAvailable == true)
        #expect(runningQueuedReport.releaseGate.isPassing == false)
        #expect(runningQueuedReport.releaseGate.recommendedAction == "openWindowsApp")
        #expect(runningQueuedReport.releaseGate.steps.first { $0.id == "openWindowsApp" }?.isPassing == false)
        #expect(runningQueuedReport.releaseGate.steps.first { $0.id == "openWindowsApp" }?.state == "ready")
        #expect(runningQueuedReport.releaseGate.steps.first { $0.id == "openWindowsApp" }?.title == "Continue Notepad")
        #expect(runningQueuedReport.releaseGate.steps.first { $0.id == "openWindowsApp" }?.nextActionCommand == "veil-vmctl app-runtime-action --json --action repair-agent --wait-seconds 120")
        #expect(runningQueuedReport.primaryNextAction.id == "openWindowsApp")
        #expect(runningQueuedReport.primaryNextAction.title == "Continue Notepad")
        #expect(runningQueuedReport.primaryNextAction.actionId == "runtime.repairGuestAgentForApp")
        #expect(runningQueuedReport.primaryNextAction.command == "veil-vmctl app-runtime-action --json --action repair-agent --wait-seconds 120")
        #expect(runningQueuedReport.launchOnboarding.currentStepTitle == "Continue Notepad")
        #expect(runningQueuedReport.launchOnboarding.currentStepDetail == "Reconnect the app connection, then open Notepad automatically.")
        #expect(runningQueuedReport.launchOnboarding.completedStepCount == 2)
        #expect(runningQueuedReport.launchOnboarding.totalStepCount == 5)
        #expect(runningQueuedReport.launchOnboarding.currentStepNumber == 3)
        #expect(runningQueuedReport.launchOnboarding.progressLabel == "Step 3 of 5")

        primary.error = nil
        let fulfilledLaunch = await model.refreshLiveAgentIfNeeded()
        let fulfilledReport = model.runtimeStatusReport()

        #expect(model.connectionMode == .agent)
        #expect(model.pendingLaunchAppId == nil)
        #expect(model.canFulfillPendingLaunch == false)
        #expect(fulfilledReport.dockIntegration.pendingLaunchCount == 0)
        #expect(fulfilledReport.dockIntegration.badgeLabel == "1")
        #expect(fulfilledReport.macWindowIntegration.foregroundableWindowCount == 1)
        #expect(fulfilledReport.macWindowIntegration.foregroundWindowTitle == "Untitled - Notepad")
        #expect(fulfilledReport.pendingLaunch.isQueued == false)
        #expect(fulfilledReport.pendingLaunch.appId == nil)
        #expect(fulfilledReport.pendingLaunch.willLaunchOnAgentReconnect == false)
        #expect(fulfilledReport.pendingLaunch.recommendedAction == "none")
        #expect(fulfilledReport.actions.first { $0.id == "runtime.fulfillPendingLaunch" }?.isAvailable == false)
        #expect(model.lastLaunch?.window.title == "Untitled - Notepad")
        #expect(fulfilledLaunch?.window.title == "Untitled - Notepad")
        #expect(model.mirrorSessions.map(\.id) == ["hwnd:0003029A"])
        #expect(primary.launchCount == 1)
        #expect(try await pendingLaunchStore.load()?.appId == nil)
    }

    @Test("loads persisted pending app launch intent on startup")
    @MainActor
    func loadsPersistedPendingAppLaunchIntentOnStartup() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let pendingLaunchStore = JSONPendingLaunchIntentStore(directory: directory)
        try await pendingLaunchStore.save(PendingLaunchIntent(appId: "winapp_notepad"))
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(
            service: service,
            pendingLaunchIntentStore: pendingLaunchStore
        )

        await model.loadRestoreIntent()
        await model.load()

        #expect(model.pendingLaunchAppId == "winapp_notepad")
        #expect(model.runtimeStatusReport().pendingLaunch.isQueued)
        #expect(model.runtimeStatusReport().pendingLaunch.recommendedAction == "launch-pending-now")
        #expect(model.runtimeStatusReport().launchPlan.recommendedAction == "fulfill-pending-now")
        #expect(model.runtimeStatusReport().launchPlan.willOpenAppAutomatically)
        #expect(model.runtimeStatusReport().launchPlan.recommendedLaunchCommand == "veil-vmctl app-runtime-action --json --action fulfill-pending")
        #expect(model.canFulfillPendingLaunch)
        #expect(model.runtimeStatusReport().actions.first { $0.id == "runtime.fulfillPendingLaunch" }?.isAvailable == true)

        let fulfilledLaunch = await model.fulfillPendingLaunch()

        #expect(fulfilledLaunch?.window.windowId == "hwnd:0003029A")
        #expect(model.pendingLaunchAppId == nil)
        #expect(model.canFulfillPendingLaunch == false)
        #expect(model.runtimeStatusReport().actions.first { $0.id == "runtime.fulfillPendingLaunch" }?.isAvailable == false)
        #expect(try await pendingLaunchStore.load()?.appId == nil)
        #expect(service.launchCount == 1)
    }

    @Test("pending app launch stays the menu primary action over reconnect restore")
    @MainActor
    func pendingAppLaunchStaysMenuPrimaryActionOverReconnectRestore() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let intentStore = JSONWindowRestoreIntentStore(directory: directory)
        let pendingLaunchStore = JSONPendingLaunchIntentStore(directory: directory)
        try await intentStore.save(
            WindowRestoreIntent(
                appIds: ["winapp_notepad"],
                appWindowCounts: ["winapp_notepad": 2]
            )
        )
        try await pendingLaunchStore.save(PendingLaunchIntent(appId: "winapp_notepad"))
        let primary = FakeDashboardService(health: .captureReady)
        primary.error = URLError(.cannotConnectToHost)
        let service = FallbackHostDashboardService(
            primary: primary,
            fallback: DemoHostDashboardService(),
            primaryEndpointDescription: "ws://127.0.0.1:18444"
        )
        let model = HostDashboardModel(
            service: service,
            restoreIntentStore: intentStore,
            pendingLaunchIntentStore: pendingLaunchStore
        )

        await model.loadRestoreIntent()
        await model.load()
        let report = model.runtimeStatusReport()

        #expect(report.pendingLaunch.isQueued)
        #expect(report.dockIntegration.restorableAppCount == 1)
        #expect(report.menuBarIntegration.statusTitle == "Notepad Waiting")
        #expect(report.menuBarIntegration.symbolName == "clock.fill")
        #expect(report.menuBarIntegration.primaryActionId == "runtime.startWindowsForApp")
        #expect(report.menuBarIntegration.primaryActionTitle == "Open Windows for Notepad")
        #expect(report.actions.first { $0.id == "windowsApps.reconnectRestore" }?.isAvailable == true)
    }

    @Test("does not hide live launch failures behind demo fallback")
    @MainActor
    func doesNotHideLiveLaunchFailuresBehindDemoFallback() async throws {
        let primary = FakeDashboardService()
        let service = FallbackHostDashboardService(
            primary: primary,
            fallback: DemoHostDashboardService(),
            primaryEndpointDescription: "ws://127.0.0.1:18444"
        )
        let model = HostDashboardModel(service: service)

        await model.load()
        primary.error = URLError(.cannotConnectToHost)
        await model.launchSelectedApp()

        #expect(model.phase == .failed)
        #expect(model.connectionMode == .agent)
        #expect(model.lastLaunch == nil)
        #expect(model.mirrorSessions.isEmpty)
        #expect(model.errorMessage != nil)
        #expect(primary.launchCount == 0)
    }

    @Test("restores mapped app windows after the live agent reconnects")
    @MainActor
    func restoresMappedAppWindowsAfterReconnect() async throws {
        let primary = FakeDashboardService(health: .captureReady)
        let service = FallbackHostDashboardService(
            primary: primary,
            fallback: DemoHostDashboardService(),
            primaryEndpointDescription: "ws://127.0.0.1:18444"
        )
        let model = HostDashboardModel(service: service)

        await model.load()
        await model.launchSelectedApp()

        #expect(model.restorableAppIds == ["winapp_notepad"])
        #expect(primary.launchCount == 1)
        #expect(primary.frameSubscriptions == ["hwnd:0003029A"])

        primary.error = URLError(.cannotConnectToHost)
        await model.load()

        #expect(model.connectionMode == .demo)
        #expect(model.hasLiveAgentConnection == false)

        primary.error = nil
        let restored = await model.restoreMirroredWindowsAfterReconnect()

        #expect(restored.map(\.window.windowId) == ["hwnd:0003029A"])
        #expect(model.connectionMode == .agent)
        #expect(model.mirrorSessions.map(\.id) == ["hwnd:0003029A"])
        #expect(model.restorableAppIds == ["winapp_notepad"])
        #expect(primary.launchCount == 1)
        #expect(primary.restoreCount == 1)
        #expect(primary.frameSubscriptions == ["hwnd:0003029A", "hwnd:0003029A"])
    }

    @Test("reconnect restores one existing HWND per app even when a prior count is persisted")
    @MainActor
    func reconnectRestoresOneStableSameAppWindow() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let intentStore = JSONWindowRestoreIntentStore(directory: directory)
        try await intentStore.save(
            WindowRestoreIntent(
                appIds: ["winapp_notepad"],
                appWindowCounts: ["winapp_notepad": 2]
            )
        )
        let service = FakeDashboardService(health: .captureReady)
        service.launchWindows = [.notepad, .secondNotepad]
        let model = HostDashboardModel(service: service, restoreIntentStore: intentStore)

        await model.loadRestoreIntent()
        await model.load()
        let restored = await model.restoreMirroredWindowsAfterReconnect()

        #expect(restored.map(\.window.windowId) == ["hwnd:0003029A"])
        #expect(model.mirrorSessions.map(\.id) == ["hwnd:0003029A"])
        #expect(model.restorableAppIds == ["winapp_notepad"])
        #expect(model.restorableAppWindowCounts == ["winapp_notepad": 1])
        #expect(try await intentStore.load()?.appWindowCounts == ["winapp_notepad": 1])
        #expect(service.launchedAppIds == ["winapp_notepad"])
        #expect(service.frameSubscriptions == ["hwnd:0003029A"])

        let report = model.runtimeStatusReport()
        #expect(report.dockIntegration.restorableAppCount == 1)
        #expect(report.dockIntegration.restorableWindowCount == 1)
    }

    @Test("clears a stale error message when there is nothing to restore")
    @MainActor
    func clearsStaleErrorMessageWhenThereIsNothingToRestore() async throws {
        // Regression test: restoreMirroredWindowsAfterReconnect() used to leave an unrelated,
        // already-stale errorMessage untouched on its early-return "nothing to restore" path, so a
        // caller reading errorMessage right after an empty restore result could misreport an old,
        // unrelated failure as if it were this call's own failure.
        let primary = FakeDashboardService()
        let service = FallbackHostDashboardService(
            primary: primary,
            fallback: DemoHostDashboardService(),
            primaryEndpointDescription: "ws://127.0.0.1:18444"
        )
        let model = HostDashboardModel(service: service)

        await model.load()
        primary.error = URLError(.cannotConnectToHost)
        await model.launchSelectedApp()
        #expect(model.errorMessage != nil)
        #expect(model.restorableAppIds.isEmpty)

        let restored = await model.restoreMirroredWindowsAfterReconnect()

        #expect(restored.isEmpty)
        #expect(model.errorMessage == nil)
    }

    @Test("removes restored app intent when a mapped window closes")
    @MainActor
    func removesRestoredAppIntentWhenMappedWindowCloses() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let intentStore = JSONWindowRestoreIntentStore(directory: directory)
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service, restoreIntentStore: intentStore)

        await model.launchNotepad()
        #expect(try await intentStore.load()?.appIds == ["winapp_notepad"])

        _ = await model.closeMirrorSession(windowId: "hwnd:0003029A")

        #expect(model.restorableAppIds.isEmpty)
        #expect(try await intentStore.load()?.appIds == [])
    }

    @Test("tracks extra same-app discovery windows in the default app-first mode")
    @MainActor
    func tracksExtraSameAppDiscoveryWindowsInDefaultAppFirstMode() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let intentStore = JSONWindowRestoreIntentStore(directory: directory)
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service, restoreIntentStore: intentStore)

        await model.launchNotepad()
        let discoveryResult = try await model.receiveProtocolMessage(Data(WindowCreatedEvent.secondNotepadCreatedJSON.utf8))

        #expect(discoveryResult == .handledWindowCreated(windowId: "hwnd:00010500"))
        #expect(model.mirrorSessions.map(\.id) == ["hwnd:0003029A", "hwnd:00010500"])
        #expect(model.restorableAppIds == ["winapp_notepad"])
        #expect(model.restorableAppWindowCounts == ["winapp_notepad": 2])
        #expect(try await intentStore.load()?.appIds == ["winapp_notepad"])
        #expect(try await intentStore.load()?.appWindowCounts == ["winapp_notepad": 2])

        _ = await model.closeMirrorSession(windowId: "hwnd:0003029A")

        #expect(model.mirrorSessions.map(\.id) == ["hwnd:00010500"])
        #expect(model.restorableAppIds == ["winapp_notepad"])
        #expect(model.restorableAppWindowCounts == ["winapp_notepad": 1])
        #expect(try await intentStore.load()?.appIds == ["winapp_notepad"])
        #expect(try await intentStore.load()?.appWindowCounts == ["winapp_notepad": 1])
    }

    @Test("loads persisted mapped app intent on startup")
    @MainActor
    func loadsPersistedMappedAppIntentOnStartup() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let intentStore = JSONWindowRestoreIntentStore(directory: directory)
        try await intentStore.save(
            WindowRestoreIntent(
                appIds: ["winapp_notepad"],
                appWindowCounts: ["winapp_notepad": 2]
            )
        )
        let model = HostDashboardModel(
            service: FakeDashboardService(health: .captureReady),
            restoreIntentStore: intentStore
        )

        await model.loadRestoreIntent()
        await model.load()

        #expect(model.restorableAppIds == ["winapp_notepad"])
        #expect(model.restorableAppWindowCounts == ["winapp_notepad": 1])
        #expect(try await intentStore.load()?.appWindowCounts == ["winapp_notepad": 1])
        #expect(model.canRestoreMirrorSessions)
        #expect(model.canReconnectRestoreMirrorSessions)
        #expect(model.runtimeStatusReport().actions.first { $0.id == "windowsApps.reconnectRestore" }?.isAvailable == true)
    }

    @Test("reports reconnect restore availability before the live agent reconnects")
    @MainActor
    func reportsReconnectRestoreAvailabilityBeforeLiveAgentReconnects() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let intentStore = JSONWindowRestoreIntentStore(directory: directory)
        let pendingLaunchStore = JSONPendingLaunchIntentStore(directory: directory)
        try await intentStore.save(
            WindowRestoreIntent(
                appIds: ["winapp_notepad"],
                appWindowCounts: ["winapp_notepad": 2]
            )
        )
        let primary = FakeDashboardService(health: .captureReady)
        primary.error = URLError(.cannotConnectToHost)
        let service = FallbackHostDashboardService(
            primary: primary,
            fallback: DemoHostDashboardService(),
            primaryEndpointDescription: "ws://127.0.0.1:18444"
        )
        let model = HostDashboardModel(
            service: service,
            restoreIntentStore: intentStore,
            pendingLaunchIntentStore: pendingLaunchStore
        )

        await model.loadRestoreIntent()
        await model.load()
        let report = model.runtimeStatusReport()

        #expect(model.hasLiveAgentConnection == false)
        #expect(model.canRestoreMirrorSessions == false)
        #expect(model.canReconnectRestoreMirrorSessions)
        #expect(model.restorableAppWindowCounts == ["winapp_notepad": 1])
        #expect(report.dockIntegration.openWindowCount == 0)
        #expect(report.dockIntegration.pendingLaunchCount == 0)
        #expect(report.dockIntegration.restorableAppCount == 1)
        #expect(report.dockIntegration.restorableWindowCount == 1)
        #expect(report.dockIntegration.badgeLabel == "R")
        #expect(report.menuBarIntegration.statusTitle == "Notepad Can Reconnect")
        #expect(report.menuBarIntegration.primaryActionTitle == "Reconnect Notepad")
        #expect(report.dockIntegration.canRestorePreviousApps == false)
        #expect(report.dockIntegration.canReconnectPreviousApps)
        #expect(report.menuBarIntegration.symbolName == "arrow.counterclockwise.circle.fill")
        #expect(report.menuBarIntegration.primaryActionId == "windowsApps.reconnectRestore")
        #expect(report.menuBarIntegration.primaryActionAvailable)
        #expect(report.menuBarIntegration.canReconnectPreviousApps)
        #expect(report.actions.first { $0.id == "windowsApps.restorePrevious" }?.isAvailable == false)
        #expect(report.actions.first { $0.id == "windowsApps.reconnectRestore" }?.isAvailable == true)
    }

    @Test("does not hide primary agent protocol failures behind demo fallback")
    @MainActor
    func doesNotHidePrimaryAgentProtocolFailuresBehindDemoFallback() async throws {
        let service = FallbackHostDashboardService(
            primary: FakeDashboardService(error: VeilHostError.appMissing("winapp_notepad")),
            fallback: DemoHostDashboardService(),
            primaryEndpointDescription: "ws://127.0.0.1:18444"
        )
        let model = HostDashboardModel(service: service)

        await model.load()

        #expect(model.phase == .failed)
        #expect(model.errorMessage == "The Windows app winapp_notepad is not available from the Windows agent.")
        #expect(model.agentDiagnostic?.status == .unavailable)
        #expect(model.agentDiagnostic?.errorMessage == "The Windows app winapp_notepad is not available from the Windows agent.")
        #expect(model.health == nil)
        #expect(model.apps.isEmpty)
    }

    @Test("does not hide close failures behind demo fallback")
    @MainActor
    func doesNotHideCloseFailuresBehindDemoFallback() async throws {
        let primary = FakeDashboardService(health: .captureReady)
        let service = FallbackHostDashboardService(
            primary: primary,
            fallback: DemoHostDashboardService(),
            primaryEndpointDescription: "ws://127.0.0.1:18444"
        )
        let model = HostDashboardModel(service: service)

        await model.launchNotepad()
        primary.error = URLError(.cannotConnectToHost)
        let response = await model.closeMirrorSession(windowId: "hwnd:0003029A")

        #expect(response == nil)
        #expect(model.phase == .failed)
        #expect(model.activeWindows.map(\.windowId) == ["hwnd:0003029A"])
        #expect(model.mirrorSessions.map(\.id) == ["hwnd:0003029A"])
    }
}

/// Which windows Veil did not launch should still become macOS windows.
///
/// The guest enumerates every tracked process after a reconnect, so this rule is the only thing between
/// discovery and windows nobody asked for. It has to admit a second document of an app the user opened
/// while refusing a leftover window of an app they never opened.
@Suite("Multi-document window adoption")
@MainActor
struct MultiDocumentWindowAdoptionTests {
    private static func window(
        windowId: String,
        appId: String,
        title: String = "Document - Notepad",
        width: Int = 960,
        height: Int = 640
    ) -> WindowCreatedEvent {
        WindowCreatedEvent(
            windowId: windowId,
            processId: 4912,
            appId: appId,
            title: title,
            bounds: WindowBounds(x: 0, y: 0, width: width, height: height),
            state: "normal",
            focused: true
        )
    }

    private static func modelWithNotepadOpen() async -> HostDashboardModel {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))
        await model.launchNotepad()
        return model
    }

    @Test("adopts a second window of an app the user already opened")
    func adoptsSecondWindowOfOpenApp() async {
        let model = await Self.modelWithNotepadOpen()

        // The user opened Notepad; Notepad opening another document window is the app doing what they
        // asked, so it should appear.
        #expect(
            model.shouldAdoptAdditionalWindow(
                Self.window(windowId: "hwnd:0002", appId: "winapp_notepad")
            )
        )
    }

    @Test("refuses a window of an app never opened in this session")
    func refusesWindowOfUnopenedApp() async {
        let model = await Self.modelWithNotepadOpen()

        // A leftover process, or something Windows started on its own. An unrequested window appearing on
        // screen is worse than a missing one.
        #expect(
            !model.shouldAdoptAdditionalWindow(
                Self.window(windowId: "hwnd:0009", appId: "winapp_calculator", title: "Calculator")
            )
        )
    }

    @Test("refuses adoption before any app window is open")
    func refusesAdoptionBeforeAnyWindowIsOpen() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))
        await model.load()

        #expect(
            !model.shouldAdoptAdditionalWindow(
                Self.window(windowId: "hwnd:0002", appId: "winapp_notepad")
            )
        )
    }

    @Test("refuses untitled and zero-sized windows")
    func refusesUntitledAndZeroSizedWindows() async {
        let model = await Self.modelWithNotepadOpen()

        // Far more likely a tooltip, splash, or transient shell window than a document.
        #expect(
            !model.shouldAdoptAdditionalWindow(
                Self.window(windowId: "hwnd:0002", appId: "winapp_notepad", title: "")
            )
        )
        #expect(
            !model.shouldAdoptAdditionalWindow(
                Self.window(windowId: "hwnd:0003", appId: "winapp_notepad", title: "   ")
            )
        )
        #expect(
            !model.shouldAdoptAdditionalWindow(
                Self.window(windowId: "hwnd:0004", appId: "winapp_notepad", width: 0)
            )
        )
        #expect(
            !model.shouldAdoptAdditionalWindow(
                Self.window(windowId: "hwnd:0005", appId: "winapp_notepad", height: 0)
            )
        )
    }

    @Test("adopts up to the per-app bound and then stops")
    func stopsAdoptingAtPerAppBound() {
        let bound = HostDashboardModel.maximumAdoptedWindowsPerApp
        let event = Self.window(windowId: "hwnd:00ff", appId: "winapp_notepad")

        for openCount in 1..<bound {
            #expect(
                HostDashboardModel.shouldAdoptAdditionalWindow(event, openWindowCountForApp: openCount),
                "openCount=\(openCount)"
            )
        }

        // Bounds guest-driven creation. A runaway enumeration loop must not open macOS windows without
        // limit, even though every window so far looked legitimate.
        #expect(!HostDashboardModel.shouldAdoptAdditionalWindow(event, openWindowCountForApp: bound))
        #expect(!HostDashboardModel.shouldAdoptAdditionalWindow(event, openWindowCountForApp: bound + 1))
    }

    @Test("the bound never applies to an app with no window open")
    func boundNeverAppliesToUnopenedApp() {
        let event = Self.window(windowId: "hwnd:00ff", appId: "winapp_notepad")

        // Zero is refused for a different reason than the bound: the app was never opened here, so no
        // count makes the window wanted.
        #expect(!HostDashboardModel.shouldAdoptAdditionalWindow(event, openWindowCountForApp: 0))
    }

    @Test("adopts a window of an unopened app from a guest that reports the whole desktop")
    func adoptsDesktopWindowOfUnopenedApp() {
        let event = Self.window(windowId: "hwnd:00ff", appId: "proc_0123456789abcdef", title: "문서")

        // The guest reports only windows with a taskbar button. An app opened from inside Windows gets its
        // Mac window instead of being left on a desktop the Mac never shows.
        #expect(HostDashboardModel.shouldAdoptAdditionalWindow(
            event,
            openWindowCountForApp: 0,
            guestReportsDesktopWindows: true
        ))
        // The per-app bound and the title and size checks still hold.
        #expect(!HostDashboardModel.shouldAdoptAdditionalWindow(
            event,
            openWindowCountForApp: HostDashboardModel.maximumAdoptedWindowsPerApp,
            guestReportsDesktopWindows: true
        ))
        #expect(!HostDashboardModel.shouldAdoptAdditionalWindow(
            Self.window(windowId: "hwnd:00fe", appId: "proc_0123456789abcdef", title: " "),
            openWindowCountForApp: 0,
            guestReportsDesktopWindows: true
        ))
    }

    @Test("a popup still needs its app's window, even from a guest that reports the whole desktop")
    func refusesPopupOfUnopenedApp() {
        var popup = Self.window(windowId: "hwnd:00ff", appId: "winapp_paint", title: "Popup Host")
        popup.popup = true

        #expect(!HostDashboardModel.shouldAdoptAdditionalWindow(
            popup,
            openWindowCountForApp: 0,
            guestReportsDesktopWindows: true
        ))
        #expect(HostDashboardModel.shouldAdoptAdditionalWindow(
            popup,
            openWindowCountForApp: 1,
            guestReportsDesktopWindows: true
        ))
    }

    @Test("a window that cannot be resized decodes, and an event without the field is resizable")
    func decodesResizableFlag() throws {
        let fixed = try JSONDecoder().decode(WindowCreatedEvent.self, from: Data("""
        {"type":"window.created","windowId":"hwnd:1","processId":7,"appId":"start_a","title":"문자표",
         "bounds":{"x":0,"y":0,"width":477,"height":430},"state":"normal","focused":true,"resizable":false}
        """.utf8))
        let ordinary = try JSONDecoder().decode(WindowCreatedEvent.self, from: Data("""
        {"type":"window.created","windowId":"hwnd:2","processId":7,"appId":"start_a","title":"메모장",
         "bounds":{"x":0,"y":0,"width":800,"height":600},"state":"normal","focused":true}
        """.utf8))

        #expect(!fixed.isResizable)
        #expect(ordinary.isResizable)
    }

    @Test("counts windows per app rather than in total")
    func countsWindowsPerAppRatherThanInTotal() async {
        let model = await Self.modelWithNotepadOpen()

        #expect(model.openWindowCount(forAppId: "winapp_notepad") == 1)
        #expect(model.openWindowCount(forAppId: "winapp_calculator") == 0)
    }
}

/// Whether going idle suspends Windows or shuts it down.
///
/// This is the difference between reopening an app to find your unsaved work still there and finding
/// Windows cold booted with everything gone. The resolution is tested directly because the two
/// outcomes are indistinguishable to the type system and very different to a user.
@Suite("Idle quiet policy")
@MainActor
struct IdleQuietPolicyTests {
    private static func localRuntime(
        state: VMRuntimeState?,
        canSuspendSession: Bool,
        isKnown: Bool = true
    ) -> WindowsAppRuntimeLocalRuntimeStatus {
        WindowsAppRuntimeLocalRuntimeStatus(
            isKnown: isKnown,
            state: state,
            bootReady: true,
            canStart: false,
            isRunning: state == .running || state == .starting,
            canSuspendSession: canSuspendSession,
            windowsInstalled: true,
            recommendedAction: "wait-for-guest-agent",
            recommendedInstallStatusCommand: "veil-vmctl qemu-install-status --json",
            reason: "test"
        )
    }

    private static func idleModel() async -> HostDashboardModel {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))
        await model.launchNotepad()
        _ = await model.closeMirrorSession(windowId: "hwnd:0003029A")
        return model
    }

    @Test("suspends a running session that can be persisted")
    func suspendsRunningPersistableSession() async {
        let model = await Self.idleModel()

        let quietRuntime = model.quietRuntimeStatus(
            localRuntime: Self.localRuntime(state: .running, canSuspendSession: true)
        )

        #expect(quietRuntime.canQuietRuntime)
        #expect(quietRuntime.quietMode == WindowsAppRuntimeQuietPolicyStatus.suspendMode)
        #expect(quietRuntime.canSuspendSession)
        #expect(quietRuntime.recommendedAction == "suspend-runtime")
        #expect(quietRuntime.recommendedSuspendCommand == "veil-vmctl app-runtime-action --json --action suspend-runtime")
        // Stop stays offered as the fallback, because a suspend that fails partway needs somewhere to go.
        #expect(quietRuntime.recommendedStopCommand == "veil-vmctl app-runtime-action --json --action stop-runtime")
        #expect(quietRuntime.reason.contains("survive"))
    }

    @Test("stops when the session cannot be persisted, and says so")
    func stopsWhenSessionCannotBePersisted() async {
        let model = await Self.idleModel()

        let quietRuntime = model.quietRuntimeStatus(
            localRuntime: Self.localRuntime(state: .running, canSuspendSession: false)
        )

        #expect(quietRuntime.quietMode == WindowsAppRuntimeQuietPolicyStatus.stopMode)
        #expect(quietRuntime.canSuspendSession == false)
        #expect(quietRuntime.recommendedAction == "stop-runtime")
        #expect(quietRuntime.recommendedSuspendCommand == nil)
        // The user is told their apps are about to be lost rather than left to discover it.
        #expect(quietRuntime.reason.contains("will not survive"))
    }

    @Test("never suspends a machine that is not running")
    func neverSuspendsNonRunningMachine() async {
        let model = await Self.idleModel()

        // A `.suspended` VM is already quiet and a `.starting` one has no consistent guest state to
        // stream, so neither is a suspend candidate even though persistence is supported.
        for state in [VMRuntimeState.suspended, .starting] {
            let quietRuntime = model.quietRuntimeStatus(
                localRuntime: Self.localRuntime(state: state, canSuspendSession: true)
            )

            #expect(quietRuntime.canSuspendSession == false, "\(state.rawValue)")
            #expect(quietRuntime.quietMode != WindowsAppRuntimeQuietPolicyStatus.suspendMode, "\(state.rawValue)")
        }
    }

    @Test("resolves to stop when no snapshot was supplied")
    func resolvesToStopWithoutASnapshot() async {
        let model = await Self.idleModel()

        // Callers that pass no local runtime cannot know whether persistence works. Defaulting to
        // suspend would advertise a session Veil might not be able to keep.
        let quietRuntime = model.quietRuntimeStatus()

        #expect(quietRuntime.canQuietRuntime)
        #expect(quietRuntime.quietMode == WindowsAppRuntimeQuietPolicyStatus.stopMode)
        #expect(quietRuntime.canSuspendSession == false)
    }

    @Test("reports no quiet mode while app windows are still open")
    func reportsNoModeWhileWindowsAreOpen() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))
        await model.launchNotepad()

        let quietRuntime = model.quietRuntimeStatus(
            localRuntime: Self.localRuntime(state: .running, canSuspendSession: true)
        )

        #expect(quietRuntime.canQuietRuntime == false)
        #expect(quietRuntime.quietMode == WindowsAppRuntimeQuietPolicyStatus.noneMode)
        #expect(quietRuntime.recommendedAction == "keep-running")
        #expect(quietRuntime.recommendedSuspendCommand == nil)
        #expect(quietRuntime.recommendedStopCommand == nil)
    }

    @Test("reports no quiet mode before any app window has opened")
    func reportsNoModeBeforeFirstWindow() {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))

        let quietRuntime = model.quietRuntimeStatus(
            localRuntime: Self.localRuntime(state: .running, canSuspendSession: true)
        )

        #expect(quietRuntime.quietMode == WindowsAppRuntimeQuietPolicyStatus.noneMode)
        #expect(quietRuntime.recommendedAction == "none")
    }

    @Test("the recommendation always names exactly the mode that will run")
    func recommendationNamesTheResolvedMode() async {
        let model = await Self.idleModel()

        for canSuspendSession in [true, false] {
            let quietRuntime = model.quietRuntimeStatus(
                localRuntime: Self.localRuntime(state: .running, canSuspendSession: canSuspendSession)
            )

            // The previous contract said "stop-or-suspend-runtime", which named both and committed to
            // neither. A reader could not tell whether their open apps were about to be closed.
            #expect(
                quietRuntime.recommendedAction == "\(quietRuntime.quietMode)-runtime",
                "canSuspendSession=\(canSuspendSession)"
            )
            #expect(quietRuntime.recommendedAction != "stop-or-suspend-runtime")
        }
    }

    @Test("a suspend command is offered only alongside a suspend mode")
    func suspendCommandOnlyWithSuspendMode() async {
        let model = await Self.idleModel()

        for canSuspendSession in [true, false] {
            let quietRuntime = model.quietRuntimeStatus(
                localRuntime: Self.localRuntime(state: .running, canSuspendSession: canSuspendSession)
            )

            #expect(
                (quietRuntime.recommendedSuspendCommand != nil)
                    == (quietRuntime.quietMode == WindowsAppRuntimeQuietPolicyStatus.suspendMode),
                "canSuspendSession=\(canSuspendSession)"
            )
        }
    }
}

@Suite("Frame recovery ordering")
@MainActor
struct FrameRecoveryOrderingTests {
    private static let windowId = "hwnd:0003029A"
    private static let recoveredAt = Date(timeIntervalSince1970: 2_000)

    @Test("heartbeats and later deltas cannot hide a rejected frame", arguments: [false, true])
    func rejectedFrameRequiresActualRecovery(mismatchedSize: Bool) async throws {
        let (model, _) = try await preparedModel(action: "restart")
        #expect(model.receiveWindowFrameTile(Self.tile(isKeyFrame: true), receivedAt: Self.recoveredAt))
        let previousTiming = try #require(model.mirrorSessions.first?.frameTiming)
        var broken = Self.tile(isKeyFrame: false)
        if mismatchedSize {
            broken.surfaceWidth = 2
            broken.rect.width = 2
        } else {
            broken.payload = Data("broken PNG".utf8)
        }
        #expect(!model.receiveWindowFrameTile(broken, receivedAt: Self.recoveredAt.addingTimeInterval(1)))
        #expect(!model.receiveWindowFrameTile(Self.tile(isKeyFrame: false), receivedAt: Self.recoveredAt.addingTimeInterval(2)))
        #expect(!model.receiveWindowFrameUnchanged(
            WindowFrameUnchangedEvent(windowId: Self.windowId, sequence: 3, capturedAt: "2026-09-08T00:00:00Z"),
            receivedAt: Self.recoveredAt.addingTimeInterval(60)
        ))
        let stalled = try #require(model.mirrorSessions.first)
        #expect(stalled.frameTiming == previousTiming)
        #expect(stalled.awaitingKeyFrameReason != nil)
        #expect(model.compositedFrameImage(for: Self.windowId) == nil)
        #expect(WindowFrameStreamAssessment.assess(
            session: stalled, generatedAt: Self.recoveredAt.addingTimeInterval(60)
        ).status == .stale)

        #expect(model.receiveWindowFrameTile(Self.tile(isKeyFrame: true), receivedAt: Self.recoveredAt.addingTimeInterval(61)))
        #expect(model.mirrorSessions.first?.awaitingKeyFrameReason == nil)
        #expect(model.receiveWindowFrameUnchanged(
            WindowFrameUnchangedEvent(windowId: Self.windowId, sequence: 4, capturedAt: "2026-09-08T00:00:00Z"),
            receivedAt: Self.recoveredAt.addingTimeInterval(62)
        ))
        #expect(WindowFrameStreamAssessment.assess(
            session: try #require(model.mirrorSessions.first), generatedAt: Self.recoveredAt.addingTimeInterval(62)
        ).status == .fresh)
    }

    @Test("restarts a stream after a sequence gap instead of waiting for a large change")
    func sequenceGapRequestsScopedStreamRestart() async throws {
        let (model, service) = try await preparedModel(action: "restart")
        #expect(model.receiveWindowFrameTile(Self.tile(isKeyFrame: true), receivedAt: Self.recoveredAt))

        var skipped = Self.tile(isKeyFrame: false)
        skipped.sequence = 3
        #expect(!model.receiveWindowFrameTile(skipped, receivedAt: Self.recoveredAt.addingTimeInterval(1)))
        #expect(model.requiresFrameStreamRestartAfterTileDrop(windowId: Self.windowId))

        #expect(await model.restartFrameSubscription(windowId: Self.windowId, restartedAt: Self.recoveredAt.addingTimeInterval(2)))
        #expect(!model.requiresFrameStreamRestartAfterTileDrop(windowId: Self.windowId))
        #expect(service.frameSubscriptions == [Self.windowId, Self.windowId])
    }

    @Test("coalesces concurrent frame restarts for one window")
    func coalescesConcurrentFrameRestarts() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)
        _ = try #require(await model.launchNotepad())

        var delayedFirstUnsubscribe = true
        var firstUnsubscribeEntered = false
        var releaseFirstUnsubscribe: CheckedContinuation<Void, Never>?
        service.beforeFrameUnsubscription = {
            if delayedFirstUnsubscribe {
                delayedFirstUnsubscribe = false
                firstUnsubscribeEntered = true
                await withCheckedContinuation { continuation in
                    releaseFirstUnsubscribe = continuation
                }
            }
        }

        let first = Task { @MainActor in
            await model.restartFrameSubscription(windowId: Self.windowId)
        }
        while !firstUnsubscribeEntered {
            await Task.yield()
        }

        let second = await model.restartFrameSubscription(windowId: Self.windowId)
        releaseFirstUnsubscribe?.resume()
        let firstResult = await first.value

        #expect(firstResult)
        #expect(!second)
        #expect(service.frameUnsubscriptions == [Self.windowId])
        #expect(service.frameSubscriptions == [Self.windowId, Self.windowId])
    }

    @Test("a frame delivered before the subscription reply remains usable", arguments: ["restart", "recover", "resume"], ["json", "binary"])
    func retainsEarlyFrame(action: String, delivery: String) async throws {
        let (model, service) = try await preparedModel(action: action)
        service.beforeFrameSubscription = { [weak model] in
            guard let model else { return }
            if delivery == "json" {
                model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Self.recoveredAt)
            } else {
                #expect(model.receiveWindowFrameTile(Self.tile(isKeyFrame: true), receivedAt: Self.recoveredAt))
            }
        }

        #expect(await perform(action, model: model))

        let session = try #require(model.mirrorSessions.first)
        #expect(session.captureState == .streaming)
        #expect(session.latestFrame?.sequence == 1)
        #expect(session.frameTiming?.receivedFrameCount == 1)
        #expect(session.frameTiming?.latestFrameReceivedAt == Self.recoveredAt)
        if delivery == "binary" { #expect(model.compositedFrameImage(for: Self.windowId) != nil) }
        #expect(model.receiveWindowFrameUnchanged(
            WindowFrameUnchangedEvent(windowId: Self.windowId, sequence: 2, capturedAt: "2026-09-08T00:00:00Z"),
            receivedAt: Self.recoveredAt.addingTimeInterval(20)
        ))
        let assessment = WindowFrameStreamAssessment.assess(
            session: try #require(model.mirrorSessions.first),
            generatedAt: Self.recoveredAt.addingTimeInterval(20.25)
        )
        #expect(assessment.status == .fresh)
        #expect(assessment.recommendedAction == "none")
    }

    @Test("a new subscription cannot composite deltas onto the previous stream", arguments: ["restart", "recover", "resume"])
    func invalidatesPreviousSurface(action: String) async throws {
        let (model, service) = try await preparedModel(action: action)
        #expect(model.receiveWindowFrameTile(Self.tile(isKeyFrame: true)))
        service.beforeFrameSubscription = { [weak model] in
            guard let model else { return }
            #expect(model.compositedFrameImage(for: Self.windowId) == nil)
            #expect(!model.receiveWindowFrameTile(Self.tile(isKeyFrame: false)))
        }

        #expect(await perform(action, model: model))
        let session = try #require(model.mirrorSessions.first)
        #expect(session.latestFrame == nil)
        #expect(session.compositedFrameGeneration == 0)
        #expect(session.awaitingKeyFrameReason == "noSurface")
        #expect(model.compositedFrameImage(for: Self.windowId) == nil)
    }

    @Test("closing a window while unsubscribe waits prevents resubscription", arguments: ["restart", "recover"])
    func doesNotResubscribeClosedWindow(action: String) async throws {
        let (model, service) = try await preparedModel(action: action)
        service.beforeFrameUnsubscription = { [weak model] in
            _ = try await model?.receiveProtocolMessage(Data(WindowClosedEvent.notepadClosedJSON.utf8))
        }
        #expect(!(await perform(action, model: model)))
        #expect(service.frameSubscriptions == [Self.windowId])
        #expect(model.mirrorSessions.isEmpty)
    }

    @Test("cancellation while unsubscribe waits prevents resubscription", arguments: ["restart", "recover"])
    func stopsCancelledRecovery(action: String) async throws {
        let (model, service) = try await preparedModel(action: action)
        service.beforeFrameUnsubscription = { withUnsafeCurrentTask { $0?.cancel() } }
        let recovery = Task { await perform(action, model: model) }
        #expect(!(await recovery.value))
        #expect(service.frameSubscriptions == [Self.windowId])
    }

    @Test("an untracked window reported during capture recovery is removed")
    func removesUntrackedRecoveryWindow() async throws {
        let (model, service) = try await preparedModel(action: "recover")
        service.frameSubscriptionError = VeilHostError.agentError(code: "window_not_tracked", message: "Window closed.")
        #expect(!(await perform("recover", model: model)))
        #expect(model.mirrorSessions.isEmpty)
        #expect(model.activeWindows.isEmpty)
        #expect(model.errorMessage == nil)
        #expect(model.phase == .connected)
    }

    private func preparedModel(action: String) async throws -> (HostDashboardModel, FakeDashboardService) {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(
            service: service,
            restoreIntentStore: FrameRecoveryIntentStore(),
            pendingLaunchIntentStore: FrameRecoveryPendingStore()
        )
        _ = try #require(await model.launchNotepad())
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_000))
        if action == "resume" { #expect(await model.pauseFrameStream(windowId: Self.windowId)) }
        return (model, service)
    }

    private func perform(_ action: String, model: HostDashboardModel) async -> Bool {
        switch action {
        case "restart": await model.restartFrameSubscription(windowId: Self.windowId, restartedAt: Self.recoveredAt)
        case "recover": await model.recoverFrameCapture(windowId: Self.windowId, recoveredAt: Self.recoveredAt)
        default: await model.resumeFrameStream(windowId: Self.windowId, resumedAt: Self.recoveredAt)
        }
    }

    private static func tile(isKeyFrame: Bool) -> WindowFrameTile {
        WindowFrameTile(
            windowId: windowId, sequence: 1, surfaceWidth: 1, surfaceHeight: 1, scale: 1,
            isKeyFrame: isKeyFrame, rect: WindowFrameTileRect(x: 0, y: 0, width: 1, height: 1),
            payload: Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p9sAAAAASUVORK5CYII=")!
        )
    }
}

private actor FrameRecoveryIntentStore: WindowRestoreIntentStore {
    var value: WindowRestoreIntent?
    func load() -> WindowRestoreIntent? { value }
    func save(_ intent: WindowRestoreIntent) { value = intent }
}

private actor FrameRecoveryPendingStore: PendingLaunchIntentStore {
    var value: PendingLaunchIntent?
    func load() -> PendingLaunchIntent? { value }
    func save(_ intent: PendingLaunchIntent) { value = intent }
}

@MainActor
private final class FakeDashboardService: HostDashboardService {
    /// What each `tools.update.request` gets, in order. An empty list refuses, as an agent with no disc does.
    var toolsUpdateResults: [Result<ToolsUpdateResponse, any Error>] = []
    private(set) var toolsUpdateRequests = 0

    func startToolsUpdate(_ request: ToolsUpdateRequest) async throws -> ToolsUpdateResponse {
        toolsUpdateRequests += 1
        guard !toolsUpdateResults.isEmpty else {
            throw VeilHostError.agentError(code: "tools_media_missing", message: "No disc.")
        }
        return try toolsUpdateResults.removeFirst().get()
    }

    var error: (any Error)?
    var inputError: (any Error)?
    var frameSubscriptionError: (any Error)?
    var health: AgentHealthResponse
    var apps: [WindowsApp]
    var closeAccepted: Bool
    var agentWaitReport: AgentConnectionWaitReport?
    var launchWindows: [WindowCreatedEvent] = []
    var launchDelay: Duration?
    var beforeFrameSubscription: (() async throws -> Void)?
    var beforeFrameUnsubscription: (() async throws -> Void)?
    private(set) var shutdownRequests = 0
    private(set) var loadCount = 0
    private(set) var launchCount = 0
    private(set) var restoreCount = 0
    private(set) var launchedAppIds: [String] = []
    private(set) var openedFiles: [(appId: String, fileName: String, contentBase64: String)] = []
    private(set) var openedSharedFiles: [(appId: String, fileName: String, guestPath: String)] = []
    private(set) var focusedWindowIds: [String] = []
    private(set) var closedWindowIds: [String] = []
    private(set) var resizedWindowRequests: [(windowId: String, width: Int, height: Int)] = []
    private(set) var resizedDisplayRequests: [(width: Int, height: Int)] = []
    private(set) var mouseInputs: [InputMouseEvent] = []
    var reportedPointer: GuestPointerPosition?
    private(set) var keyInputs: [InputKeyEvent] = []
    private(set) var textInputs: [InputTextEvent] = []
    private(set) var clipboardTexts: [ClipboardTextSet] = []
    private(set) var clipboardImages: [ClipboardImageSet] = []
    private(set) var clipboardFiles: [ClipboardFilesSet] = []
    private(set) var frameSubscriptions: [String] = []
    private(set) var frameUnsubscriptions: [String] = []

    init(
        error: (any Error)? = nil,
        inputError: (any Error)? = nil,
        frameSubscriptionError: (any Error)? = nil,
        health: AgentHealthResponse = .fixture,
        apps: [WindowsApp] = [.notepad],
        closeAccepted: Bool = true,
        agentWaitReport: AgentConnectionWaitReport? = nil,
        launchDelay: Duration? = nil
    ) {
        self.error = error
        self.inputError = inputError
        self.frameSubscriptionError = frameSubscriptionError
        self.health = health
        self.apps = apps
        self.closeAccepted = closeAccepted
        self.agentWaitReport = agentWaitReport
        self.launchDelay = launchDelay
    }

    func requestSystemShutdown() async throws -> SystemShutdownResponse {
        shutdownRequests += 1
        return SystemShutdownResponse(requestId: "req_system_shutdown_1", accepted: true)
    }

    func loadOverview() async throws -> HostOverview {
        loadCount += 1
        if let error {
            throw error
        }

        return HostOverview(
            health: health,
            apps: apps
        )
    }

    func launchApp(appId: String) async throws -> WindowsAppLaunchResult {
        if let error {
            throw error
        }

        launchCount += 1
        launchedAppIds.append(appId)
        if let launchDelay {
            try await Task.sleep(for: launchDelay)
        }
        let window = launchWindows.isEmpty ? .fixture(appId: appId) : launchWindows.removeFirst()
        return WindowsAppLaunchResult(
            health: health,
            apps: apps,
            launch: .fixture,
            window: window
        )
    }

    func restoreApp(appId: String) async throws -> WindowsAppLaunchResult {
        if let error {
            throw error
        }

        restoreCount += 1
        launchedAppIds.append(appId)
        let window = launchWindows.isEmpty ? .fixture(appId: appId) : launchWindows.removeFirst()
        return WindowsAppLaunchResult(
            health: health,
            apps: apps,
            launch: .fixture,
            window: window
        )
    }

    func launchNotepad() async throws -> NotepadLaunchResult {
        try await launchApp(appId: "winapp_notepad")
    }

    func openFile(appId: String, fileName: String, contentBase64: String) async throws -> WindowsAppLaunchResult {
        if let error {
            throw error
        }

        openedFiles.append((appId, fileName, contentBase64))
        return WindowsAppLaunchResult(
            health: health,
            apps: apps,
            launch: .fixture,
            window: .fixture(appId: appId)
        )
    }

    func openSharedFile(appId: String, fileName: String, guestPath: String) async throws -> WindowsAppLaunchResult {
        if let error {
            throw error
        }

        openedSharedFiles.append((appId, fileName, guestPath))
        return WindowsAppLaunchResult(
            health: health,
            apps: apps,
            launch: .fixture,
            window: .fixture(appId: appId)
        )
    }

    func focusWindow(windowId: String) async throws -> WindowFocusResponse {
        if let error {
            throw error
        }

        focusedWindowIds.append(windowId)
        return WindowFocusResponse(
            type: .windowFocusResponse,
            requestId: "req_focus_window",
            windowId: windowId,
            accepted: true
        )
    }

    func closeWindow(windowId: String) async throws -> WindowCloseResponse {
        if let error {
            throw error
        }

        closedWindowIds.append(windowId)
        return WindowCloseResponse(
            type: .windowCloseResponse,
            requestId: "req_close_notepad",
            windowId: windowId,
            accepted: closeAccepted
        )
    }

    func resizeDisplay(width: Int, height: Int) async throws -> DisplayResizeResponse {
        resizedDisplayRequests.append((width, height))
        return DisplayResizeResponse(requestId: "req_resize_display", accepted: true, width: width, height: height)
    }

    func resizeWindow(windowId: String, width: Int, height: Int) async throws -> WindowResizeResponse {
        if let error {
            throw error
        }

        resizedWindowRequests.append((windowId, width, height))
        return WindowResizeResponse(
            requestId: "req_resize_notepad",
            windowId: windowId,
            accepted: true,
            bounds: WindowBounds(x: 10, y: 10, width: width, height: height)
        )
    }

    func sendMouseInput(_ input: InputMouseEvent) async throws {
        if let inputError {
            throw inputError
        }
        if let error {
            throw error
        }

        mouseInputs.append(input)
    }

    func sendMouseInputReportingPointer(_ input: InputMouseEvent) async throws -> GuestPointerPosition? {
        try await sendMouseInput(input)
        return reportedPointer
    }

    func sendKeyInput(_ input: InputKeyEvent) async throws {
        if let inputError {
            throw inputError
        }
        if let error {
            throw error
        }

        keyInputs.append(input)
    }

    func sendTextInput(_ input: InputTextEvent) async throws {
        if let inputError {
            throw inputError
        }
        if let error {
            throw error
        }

        textInputs.append(input)
    }

    func sendClipboardText(_ clipboard: ClipboardTextSet) async throws {
        if let error {
            throw error
        }

        clipboardTexts.append(clipboard)
    }

    func sendClipboardImage(_ clipboard: ClipboardImageSet) async throws {
        if let error {
            throw error
        }

        clipboardImages.append(clipboard)
    }

    func sendClipboardFiles(_ clipboard: ClipboardFilesSet) async throws {
        if let error {
            throw error
        }

        clipboardFiles.append(clipboard)
    }

    func subscribeWindowFrames(windowId: String) async throws {
        try await beforeFrameSubscription?()
        if let frameSubscriptionError {
            throw frameSubscriptionError
        }
        if let error {
            throw error
        }

        frameSubscriptions.append(windowId)
    }

    func unsubscribeWindowFrames(windowId: String) async throws {
        try await beforeFrameUnsubscription?()
        if let error {
            throw error
        }

        frameUnsubscriptions.append(windowId)
    }

    func waitForAgentConnection(endpoint: String, timeoutSeconds: Int) async -> AgentConnectionWaitReport {
        if let agentWaitReport {
            return agentWaitReport
        }

        let diagnostic = AgentConnectionDiagnostic.unavailable(
            endpoint: endpoint,
            errorMessage: "FakeDashboardService does not simulate a live guest agent connection."
        )
        return AgentConnectionWaitReport(
            endpoint: endpoint,
            status: .unavailable,
            waitedSeconds: min(max(timeoutSeconds, 0), 300),
            attempts: 1,
            diagnostic: diagnostic,
            nextActions: diagnostic.nextActions
        )
    }
}

private struct StaticHostEventSource: HostEventSource {
    var messages: [Data]
    var failure: (any Error)?

    init(messages: [Data], failure: (any Error)? = nil) {
        self.messages = messages
        self.failure = failure
    }

    func eventMessages() -> AsyncThrowingStream<Data, any Error> {
        AsyncThrowingStream { continuation in
            for message in messages {
                continuation.yield(message)
            }
            continuation.finish(throwing: failure)
        }
    }
}

private extension AgentHealthResponse {
    static var fixture: AgentHealthResponse {
        AgentHealthResponse(
            type: .agentHealthResponse,
            requestId: "req_health",
            protocolVersion: 1,
            agentVersion: "0.1.0",
            os: "windows-arm64",
            session: AgentSession(interactive: true, user: "veil-user"),
            capabilities: AgentCapabilities(
                appList: true,
                appLaunch: true,
                windowTracking: true,
                windowCapture: false,
                input: false,
                clipboardText: false
            )
        )
    }

    static var captureReady: AgentHealthResponse {
        AgentHealthResponse(
            type: .agentHealthResponse,
            requestId: "req_health",
            protocolVersion: 1,
            agentVersion: "0.1.0",
            os: "windows-arm64",
            session: AgentSession(interactive: true, user: "veil-user"),
            capabilities: AgentCapabilities(
                appList: true,
                appLaunch: true,
                windowTracking: true,
                windowCapture: true,
                input: false,
                clipboardText: false
            )
        )
    }

    static var inputReady: AgentHealthResponse {
        AgentHealthResponse(
            type: .agentHealthResponse,
            requestId: "req_health",
            protocolVersion: 1,
            agentVersion: "0.1.0",
            os: "windows-arm64",
            session: AgentSession(interactive: true, user: "veil-user"),
            capabilities: AgentCapabilities(
                appList: true,
                appLaunch: true,
                windowTracking: true,
                windowCapture: true,
                input: true,
                clipboardText: false
            )
        )
    }

    static var clipboardReady: AgentHealthResponse {
        AgentHealthResponse(
            type: .agentHealthResponse,
            requestId: "req_health",
            protocolVersion: 1,
            agentVersion: "0.1.0",
            os: "windows-arm64",
            session: AgentSession(interactive: true, user: "veil-user"),
            capabilities: AgentCapabilities(
                appList: true,
                appLaunch: true,
                windowTracking: true,
                windowCapture: true,
                input: true,
                clipboardText: true
            )
        )
    }

    static var imageClipboardReady: AgentHealthResponse {
        var response = clipboardReady
        response.capabilities.clipboardImage = true
        response.capabilities.clipboardFiles = true
        return response
    }

    static var clipboardReadyWithSparsePackageStatus: AgentHealthResponse {
        var response = clipboardReady
        response.packageIdentityStatus = PackageIdentityStatus(
            statusPath: #"C:\Users\veil\AppData\Local\Veil\Agent\package\sparse-package-status.json"#,
            stage: "packageSigned",
            succeeded: false,
            message: "SignTool signed the sparse identity package.",
            updatedAt: "2026-07-10T05:40:00.0000000+09:00",
            packagePath: #"C:\Users\veil\AppData\Local\Veil\Agent\package\VeilAgent.Identity.msix"#,
            certificatePath: #"C:\Users\veil\AppData\Local\Veil\Agent\package\VeilAgent.Identity.cer"#
        )
        return response
    }

    static var dailyUseReady: AgentHealthResponse {
        var response = clipboardReadyWithSparsePackageStatus
        response.capabilities.packageIdentity = true
        response.packageIdentityStatus?.stage = "registered"
        response.packageIdentityStatus?.succeeded = true
        response.packageIdentityStatus?.message = "Sparse package registered and agent restarted with package identity."
        return response
    }

    static var notificationConsentDenied: AgentHealthResponse {
        var response = dailyUseReady
        response.notificationListener = WindowsNotificationListenerStatus(
            isSupported: true,
            canListen: false,
            accessStatus: "denied",
            recommendedAction: "enable-notification-listener-settings",
            requiresPackageIdentity: true
        )
        return response
    }

    static var notificationConsentAllowed: AgentHealthResponse {
        var response = dailyUseReady
        response.notificationListener = WindowsNotificationListenerStatus(
            isSupported: true,
            canListen: true,
            accessStatus: "allowed",
            recommendedAction: "run-notification-proof",
            requiresPackageIdentity: true
        )
        return response
    }

    static var packageIdentityWithoutWindowCapture: AgentHealthResponse {
        var response = dailyUseReady
        response.capabilities.windowCapture = false
        return response
    }
}

private extension WindowsApp {
    static var notepad: WindowsApp {
        WindowsApp(
            id: "winapp_notepad",
            name: "Notepad",
            exePath: "C:\\Windows\\System32\\notepad.exe",
            publisher: "Microsoft",
            iconId: "icon_notepad",
            iconPngBase64: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        )
    }

    static var calculator: WindowsApp {
        WindowsApp(
            id: "winapp_calculator",
            name: "Calculator",
            exePath: "C:\\Windows\\System32\\calc.exe",
            publisher: "Microsoft",
            iconId: "icon_calculator"
        )
    }

    static var paint: WindowsApp {
        WindowsApp(
            id: "winapp_paint",
            name: "Paint",
            exePath: "C:\\Windows\\System32\\mspaint.exe",
            publisher: "Microsoft",
            iconId: "icon_paint"
        )
    }
}

private extension AppLaunchResponse {
    static var fixture: AppLaunchResponse {
        AppLaunchResponse(
            type: .appLaunchResponse,
            requestId: "req_launch_notepad",
            accepted: true,
            processId: 4912
        )
    }
}

private extension WindowCreatedEvent {
    static func fixture(appId: String) -> WindowCreatedEvent {
        if appId == "winapp_calculator" {
            return WindowCreatedEvent(
                type: .windowCreated,
                windowId: "hwnd:0003030B",
                processId: 4912,
                appId: "winapp_calculator",
                title: "Calculator",
                bounds: WindowBounds(x: 10, y: 10, width: 520, height: 720),
                state: "normal",
                focused: true
            )
        }

        return .notepad
    }

    static var notepad: WindowCreatedEvent {
        WindowCreatedEvent(
            type: .windowCreated,
            windowId: "hwnd:0003029A",
            processId: 4912,
            appId: "winapp_notepad",
            title: "Untitled - Notepad",
            bounds: WindowBounds(x: 10, y: 10, width: 1280, height: 800),
            state: "normal",
            focused: true
        )
    }

    static var secondNotepad: WindowCreatedEvent {
        WindowCreatedEvent(
            type: .windowCreated,
            windowId: "hwnd:00010500",
            processId: 4931,
            appId: "winapp_notepad",
            title: "Notes.txt - Notepad",
            bounds: WindowBounds(x: 20, y: 20, width: 1360, height: 820),
            state: "normal",
            focused: true
        )
    }

    static var paintCreatedJSON: String {
        #"{"type":"window.created","windowId":"hwnd:0005029C","processId":4948,"appId":"winapp_paint","title":"Untitled - Paint","bounds":{"x":40,"y":40,"width":1280,"height":800},"state":"normal","focused":true}"#
    }

    static var secondNotepadCreatedJSON: String {
        #"{"type":"window.created","windowId":"hwnd:00010500","processId":4931,"appId":"winapp_notepad","title":"Notes.txt - Notepad","bounds":{"x":20,"y":20,"width":1360,"height":820},"state":"normal","focused":true}"#
    }
}

private extension WindowFrameEvent {
    static var notepadFirstFrameJSON: String {
        #"{"type":"window.frame","windowId":"hwnd:0003029A","frameId":"frame_000001","sequence":1,"format":"png","width":1,"height":1,"scale":1,"encodedData":"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p9sAAAAASUVORK5CYII="}"#
    }

    static var notepadFirstFrame: WindowFrameEvent {
        WindowFrameEvent(
            type: .windowFrame,
            windowId: "hwnd:0003029A",
            frameId: "frame_000001",
            sequence: 1,
            format: "png",
            width: 1,
            height: 1,
            scale: 1,
            encodedData: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p9sAAAAASUVORK5CYII="
        )
    }

    static var notepadSecondFrame: WindowFrameEvent {
        WindowFrameEvent(
            type: .windowFrame,
            windowId: "hwnd:0003029A",
            frameId: "frame_000002",
            sequence: 2,
            format: "png",
            width: 1,
            height: 1,
            scale: 1,
            encodedData: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p9sAAAAASUVORK5CYII="
        )
    }

    static var orphanFrame: WindowFrameEvent {
        WindowFrameEvent(
            type: .windowFrame,
            windowId: "hwnd:DEADBEEF",
            frameId: "frame_orphan",
            sequence: 1,
            format: "png",
            width: 1,
            height: 1,
            scale: 1,
            encodedData: "iVBORw0KGgo="
        )
    }
}

private extension WindowClosedEvent {
    static var notepadClosedJSON: String {
        #"{"type":"window.closed","windowId":"hwnd:0003029A"}"#
    }
}

private extension WindowUpdatedEvent {
    static var notepadUpdatedJSON: String {
        #"{"type":"window.updated","windowId":"hwnd:0003029A","processId":4912,"appId":"winapp_notepad","title":"Notes.txt - Notepad","bounds":{"x":20,"y":24,"width":1360,"height":860},"state":"normal","focused":true}"#
    }
}

private extension ClipboardTextSet {
    static var guestEventJSON: String {
        #"{"type":"clipboard.text.set","requestId":"evt_clipboard_43","origin":"guest","sequence":43,"text":"hello from Windows"}"#
    }
}

private extension WindowsNotificationReceivedEvent {
    static var notepadEventJSON: String {
        #"{"type":"notification.received","notificationId":"toast:winapp_notepad:0001","appId":"winapp_notepad","appName":"Notepad","title":"Notepad","body":"Autosaved Notes.txt","receivedAt":"2026-07-10T12:15:00Z","sourceAumid":"Microsoft.WindowsNotepad_8wekyb3d8bbwe!App"}"#
    }
}

private extension WindowFrameUnchangedEvent {
    static func heartbeat(windowId: String, sequence: Int) -> WindowFrameUnchangedEvent {
        WindowFrameUnchangedEvent(
            windowId: windowId,
            sequence: sequence,
            capturedAt: "2026-07-31T09:14:02Z"
        )
    }

    static func notepadHeartbeat(sequence: Int) -> WindowFrameUnchangedEvent {
        heartbeat(windowId: "hwnd:0003029A", sequence: sequence)
    }

    static var notepadHeartbeatJSON: String {
        #"{"type":"window.frame.unchanged","windowId":"hwnd:0003029A","sequence":2,"capturedAt":"2026-07-31T09:14:02Z"}"#
    }
}

private extension WindowFrameEvent {
    /// A frame whose only interesting property is the DPI scale the guest rendered it at.
    static func notepadFrame(scale: Double, sequence: Int = 1) -> WindowFrameEvent {
        WindowFrameEvent(
            type: .windowFrame,
            windowId: "hwnd:0003029A",
            frameId: "frame_scale_\(sequence)",
            sequence: sequence,
            format: "png",
            width: 1,
            height: 1,
            scale: scale,
            encodedData: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p9sAAAAASUVORK5CYII="
        )
    }
}

/// Veil cannot set Windows' display scaling from outside the guest, so the most it can do is notice that
/// the guest is not rendering at the resolution this Mac shows and name the percentage that would fix it.
///
/// Both directions matter and they fail differently. A guest below the host starves the display of pixels
/// that do not exist, so macOS enlarges what it got and text goes soft. A guest above the host manufactures
/// pixels the display cannot show, and every one of them is encoded, transferred, and composited before
/// being discarded. The first is a visible quality bug, the second is an invisible cost on every frame.
@Suite("Guest display scaling match")
@MainActor
struct GuestDisplayScalingTests {
    private func modelWithNotepadFrame(guestScale: Double?) async -> HostDashboardModel {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))
        await model.launchNotepad()
        if let guestScale {
            model.receiveWindowFrame(.notepadFrame(scale: guestScale))
        }
        return model
    }

    @Test("reports the scale as unknown when the host never supplied one")
    func reportsUnknownWithoutHostScale() async throws {
        let model = await modelWithNotepadFrame(guestScale: 1)

        let status = model.displayScalingStatus(hostBackingScale: nil)

        #expect(status.recommendedAction == "inspect-host-display-scale")
        #expect(status.hostBackingScale == nil)
        // The guest side was measured, so it is still reported. Only the comparison is missing.
        #expect(status.guestRenderScale == 1)
        #expect(status.scaleRatio == nil)
        #expect(status.recommendedGuestScalePercent == nil)
        // The whole point of the nil host scale: claiming neither problem beats guessing 1 and telling
        // every Retina user to change a setting that was already correct.
        #expect(status.isUpscaling == false)
        #expect(status.isOverRendering == false)
    }

    @Test("treats a nonsense host scale as unknown rather than dividing by it")
    func treatsZeroHostScaleAsUnknown() async throws {
        let model = await modelWithNotepadFrame(guestScale: 1)

        let status = model.displayScalingStatus(hostBackingScale: 0)

        #expect(status.recommendedAction == "inspect-host-display-scale")
        #expect(status.scaleRatio == nil)
    }

    @Test("asks for an app before comparing anything")
    func asksForAnAppWhenNothingIsMirrored() async throws {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))

        let status = model.displayScalingStatus(hostBackingScale: 2)

        #expect(status.recommendedAction == "open-windows-app")
        #expect(status.guestRenderScale == nil)
        #expect(status.hostBackingScale == 2)
    }

    @Test("waits for a frame when a window is open but has not drawn yet")
    func waitsForFirstFrame() async throws {
        let model = await modelWithNotepadFrame(guestScale: nil)

        #expect(model.mirrorSessions.isEmpty == false)

        let status = model.displayScalingStatus(hostBackingScale: 2)

        #expect(status.recommendedAction == "wait-for-first-frame")
        #expect(status.guestRenderScale == nil)
    }

    @Test("reports nothing to do when the guest already matches the display")
    func reportsMatchedScale() async throws {
        let model = await modelWithNotepadFrame(guestScale: 2)

        let status = model.displayScalingStatus(hostBackingScale: 2)

        #expect(status.recommendedAction == "none")
        #expect(status.scaleRatio == 1)
        #expect(status.isUpscaling == false)
        #expect(status.isOverRendering == false)
        #expect(status.recommendedGuestScalePercent == 200)
    }

    @Test("asks the guest to scale up when it renders fewer pixels than the display shows")
    func detectsUpscaling() async throws {
        // The default case: a stock 100% Windows install mirrored onto a Retina Mac.
        let model = await modelWithNotepadFrame(guestScale: 1)

        let status = model.displayScalingStatus(hostBackingScale: 2)

        #expect(status.recommendedAction == "raise-guest-display-scaling")
        #expect(status.isUpscaling == true)
        #expect(status.isOverRendering == false)
        #expect(status.scaleRatio == 2)
        #expect(status.recommendedGuestScalePercent == 200)
        // The percentage has to appear in the text, because the fix is a Windows setting the user types in
        // and a report that only says "mismatch" leaves them guessing between 125, 150, and 200.
        #expect(status.reason.contains("200%") == true)
    }

    @Test("asks the guest to scale down when it renders pixels the display cannot show")
    func detectsOverRendering() async throws {
        let model = await modelWithNotepadFrame(guestScale: 2)

        let status = model.displayScalingStatus(hostBackingScale: 1)

        #expect(status.recommendedAction == "lower-guest-display-scaling")
        #expect(status.isOverRendering == true)
        #expect(status.isUpscaling == false)
        #expect(status.scaleRatio == 0.5)
        #expect(status.recommendedGuestScalePercent == 100)
        #expect(status.reason.contains("100%") == true)
    }

    @Test("ignores a difference too small to see")
    func toleratesTinyDifference() async throws {
        let model = await modelWithNotepadFrame(guestScale: 1.04)

        let status = model.displayScalingStatus(hostBackingScale: 1)

        #expect(status.recommendedAction == "none")
    }

    @Test("still flags the 125 percent Windows step on a non-Retina display")
    func flagsWindowsQuarterStep() async throws {
        // 125% is a real Windows option, so the tolerance must not be wide enough to swallow it.
        let model = await modelWithNotepadFrame(guestScale: 1.25)

        let status = model.displayScalingStatus(hostBackingScale: 1)

        #expect(status.recommendedAction == "lower-guest-display-scaling")
        #expect(status.isOverRendering == true)
    }

    @Test("carries the comparison into the harness status report")
    func includesSectionInStatusReport() async throws {
        let model = await modelWithNotepadFrame(guestScale: 1)

        let report = model.runtimeStatusReport(
            generatedAt: Date(timeIntervalSince1970: 1_000),
            hostBackingScale: 2
        )

        let displayScaling = try #require(report.displayScaling)
        #expect(displayScaling.isEnabled == true)
        #expect(displayScaling.recommendedAction == "raise-guest-display-scaling")
        #expect(displayScaling.recommendedGuestScalePercent == 200)
    }

    @Test("omits the comparison when the report was built without a host scale")
    func reportStillBuildsWithoutHostScale() async throws {
        let model = await modelWithNotepadFrame(guestScale: 1)

        let report = model.runtimeStatusReport(generatedAt: Date(timeIntervalSince1970: 1_000))

        // Present but honest, rather than absent. Callers that cannot read a screen still get the guest
        // half of the measurement and an action that says where the missing half comes from.
        let displayScaling = try #require(report.displayScaling)
        #expect(displayScaling.recommendedAction == "inspect-host-display-scale")
    }
}

/// A refused drag-and-drop is not a runtime failure, and the two negative properties below are the whole
/// point of the method. They look like omissions, so they are pinned: `errorMessage` renders as an
/// "Agent Unavailable" panel in the Agent tab, and `phase = .failed` would claim the Windows runtime broke
/// because one file was the wrong size.
@Suite("File drop refusal recording")
@MainActor
struct FileDropRefusalRecordingTests {
    @Test("records the refusal without reporting an agent problem or a failed runtime")
    func recordsWithoutFailingTheRuntime() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))
        await model.load()
        let phaseBeforeDrop = model.phase

        model.recordFileDropRefusal(.fileTooLarge(fileName: "huge.iso", byteCount: 99_999_999))

        #expect(model.lastFileDropRefusal == .fileTooLarge(fileName: "huge.iso", byteCount: 99_999_999))
        // The app the user dropped onto is still running. Nothing about the connection changed.
        #expect(model.errorMessage == nil)
        #expect(model.phase == phaseBeforeDrop)
    }

    @Test("keeps only the most recent refusal")
    func keepsMostRecentRefusal() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))

        model.recordFileDropRefusal(.emptyFile(fileName: "first.txt"))
        model.recordFileDropRefusal(.unreadableItem)

        #expect(model.lastFileDropRefusal == .unreadableItem)
    }

    @Test("clears a stale refusal once a drop is accepted")
    func clearsRefusalOnAcceptedDrop() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))
        await model.load()
        model.recordFileDropRefusal(.emptyFile(fileName: "first.txt"))

        // A drop that reaches openFile passed every host-side check, so the previous refusal is history and
        // must not keep showing up in diagnostics as the current state of drag-and-drop.
        await model.openFile(appId: "winapp_notepad", fileName: "second.txt", contentBase64: "aGk=")

        #expect(model.lastFileDropRefusal == nil)
    }
}

/// Windows returns structured reasons a drop failed — `invalid_file_name`, `file_too_large`,
/// `file_write_failed`, `file_open_failed` — and the host used to turn every one of them into
/// `phase = .failed` plus a message in `errorMessage`. That claimed the entire Windows runtime broke because
/// one file did not open, and `errorMessage` has no display surface in the one-screen launcher, so the
/// explanation was lost too.
@Suite("Windows-side drop failure")
@MainActor
struct GuestDropFailureTests {
    private enum DropTestError: Error, LocalizedError {
        case appMissing

        var errorDescription: String? { "The app is no longer installed." }
    }

    @Test("records a Windows refusal as a drop refusal, not a broken runtime")
    func recordsGuestRejection() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)
        await model.load()
        let phaseBeforeDrop = model.phase

        service.error = DropTestError.appMissing
        let result = await model.openFile(appId: "winapp_notepad", fileName: "report.txt", contentBase64: "aGk=")

        #expect(result == nil)
        let refusal = try #require(model.lastFileDropRefusal)
        #expect(refusal.reasonId == "guestRejected")
        #expect(refusal.fileName == "report.txt")
        // The guest's own explanation has to survive, since it is the only thing that says why.
        #expect(refusal.message.contains("The app is no longer installed."))

        // The app the user dropped onto is still running, and the phase must not be left in `.launching`
        // either.
        #expect(model.phase == phaseBeforeDrop)
        #expect(model.phase != .failed)
        #expect(model.phase != .launching)
        // Routing this to errorMessage would render it as an "Agent Unavailable" panel: wrong place, wrong
        // diagnosis, and in the current launcher not rendered at all.
        #expect(model.errorMessage == nil)
    }

    @Test("replaces a host-side refusal when Windows refuses the next drop")
    func replacesHostRefusalWithGuestRefusal() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(service: service)
        await model.load()
        model.recordFileDropRefusal(.emptyFile(fileName: "empty.txt"))

        service.error = DropTestError.appMissing
        await model.openFile(appId: "winapp_notepad", fileName: "report.txt", contentBase64: "aGk=")

        // The stale host-side refusal is cleared on the way in, so what remains describes this drop.
        let refusal = try #require(model.lastFileDropRefusal)
        #expect(refusal.reasonId == "guestRejected")
    }
}

/// ⌘V in a mirrored window is two messages: write the Mac clipboard into Windows, then post Ctrl+V. The
/// second one cannot fail in a way anybody notices — Ctrl+V always "works", it just pastes whatever Windows
/// had before. So if the first message does not land and the second is sent anyway, stale text goes into the
/// user's document with nothing to indicate it.
///
/// The transport makes this worse than a rare race. Every host-to-guest message opens its own WebSocket
/// (`URLSessionWebSocketTransport.send`), so the two travel on separate connections with no ordering
/// guarantee, and the guest's clipboard write retries for up to 250 ms while a posted key message is
/// immediate. When the clipboard is contended, the race is systematically lost.
@Suite("Host clipboard send outcome")
@MainActor
struct HostClipboardSendOutcomeTests {
    private enum ClipboardTestError: Error, LocalizedError {
        case unreachable

        var errorDescription: String? { "The Windows app connection dropped." }
    }

    @Test("reports a delivered clipboard write and advances the loop-prevention sequence")
    func reportsSent() async {
        let service = FakeDashboardService(health: .clipboardReady)
        let model = HostDashboardModel(service: service)
        await model.load()

        let outcome = await model.sendHostClipboardText("hello")

        #expect(outcome == .sent)
        #expect(service.clipboardTexts.map(\.text) == ["hello"])
    }

    @Test("reports a failed clipboard write without claiming the connection failed")
    func reportsFailureWithoutFailingTheRuntime() async {
        let service = FakeDashboardService(health: .clipboardReady)
        let model = HostDashboardModel(service: service)
        await model.load()
        let phaseBeforePaste = model.phase

        service.error = ClipboardTestError.unreachable
        let outcome = await model.sendHostClipboardText("hello")

        #expect(outcome == .failed(reason: "The Windows app connection dropped."))
        // `.failed` renders as "Connection failed" in the runtime status line and the menu bar title, so one
        // undelivered paste would have reported Windows as disconnected while everything else worked.
        #expect(model.phase == phaseBeforePaste)
        #expect(model.phase != .failed)
    }

    @Test("does not advance the sequence for a write the guest never received")
    func doesNotAdvanceSequenceOnFailure() async {
        let service = FakeDashboardService(health: .clipboardReady)
        let model = HostDashboardModel(service: service)
        await model.load()

        service.error = ClipboardTestError.unreachable
        let failed = await model.sendHostClipboardText("dropped")
        #expect(failed == .failed(reason: "The Windows app connection dropped."))
        // Loop prevention keys off `(origin, sequence)`. Advancing here would record a host update the guest
        // never took, so the next genuine guest clipboard change could be discarded as an echo of it.
        #expect(model.clipboardSequence == 0)

        service.error = nil
        let sent = await model.sendHostClipboardText("delivered")
        #expect(sent == .sent)
        // The failed attempt did not consume a sequence number.
        #expect(model.clipboardSequence == 1)
    }

    @Test("separates having no clipboard capability from failing to use it")
    func separatesSkippedFromFailed() async {
        // A connection with no clipboard capability sends nothing, and that is not a failure: the guest's own
        // clipboard is untouched and may hold exactly what the user copied inside Windows, so the caller is
        // still allowed to paste. Collapsing this into `.failed` would break Windows-internal copy-paste.
        let service = FakeDashboardService(health: .inputReady)
        let model = HostDashboardModel(service: service)
        await model.load()

        let outcome = await model.sendHostClipboardText("hello")

        #expect(outcome == .skipped)
        #expect(service.clipboardTexts.isEmpty)
        #expect(model.clipboardSequence == 0)
    }
}

/// A minimized mirrored window shows nothing, yet the guest kept capturing, comparing, PNG-encoding, and
/// sending its pixels while the host decoded and composited every frame. With three apps open and two
/// minimized, most of the frame pipeline's cost was going to windows nobody could see.
///
/// The unsubscribe is the easy half. The hard half is not tripping the staleness ladder: a stream with no
/// frames arriving normally escalates `restart-frame-subscription` → `recover-window-capture` →
/// `reopen-windows-app`, so a naive pause would offer to relaunch the user's app seconds after they minimized
/// it.
@Suite("Frame streaming for hidden windows")
@MainActor
struct HiddenWindowFrameStreamTests {
    private func modelWithStreamingNotepad() async -> HostDashboardModel {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))
        // `load()` first so the connection is live: pausing and resuming both require it, since both send a
        // message to the guest.
        await model.load()
        await model.launchNotepad()
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_000))
        return model
    }

    @Test("stops streaming a minimized window")
    func pausesStreamWhenMinimized() async throws {
        let model = await modelWithStreamingNotepad()

        let pausedAt = Date(timeIntervalSince1970: 1_100)
        let paused = await model.pauseFrameStream(windowId: "hwnd:0003029A", pausedAt: pausedAt)
        #expect(paused)

        #expect(model.isFrameStreamPaused(windowId: "hwnd:0003029A"))
        let session = try #require(model.mirrorSessions.first)
        #expect(session.latestFrame == nil)
        #expect(session.frameTiming == nil)
        // Kept, not cleared: `harness/app-runtime-status` requires `frameStreamRequestedAt` on any capture
        // session with no received frames, so clearing it would make every paused window fail the report
        // contract.
        #expect(session.frameStreamRequestedAt == pausedAt)
    }

    @Test("never climbs the escalation ladder while paused")
    func pausedStreamDoesNotEscalate() async throws {
        let model = await modelWithStreamingNotepad()
        await model.pauseFrameStream(windowId: "hwnd:0003029A", pausedAt: Date(timeIntervalSince1970: 1_100))

        // Ten minutes minimized. The ladder is climbed by `frameStreamRestartCount`, and only the automatic
        // sweeps raise it — so the sweeps have to decline to touch a window that is quiet on purpose.
        let tenMinutesLater = Date(timeIntervalSince1970: 1_700)
        let restarted = await model.restartStaleFrameSubscriptions(generatedAt: tenMinutesLater)
        let recovered = await model.recoverEscalatedFrameCaptures(generatedAt: tenMinutesLater)

        #expect(restarted.isEmpty)
        #expect(recovered.isEmpty)

        let session = try #require(model.mirrorSessions.first)
        let assessment = WindowFrameStreamAssessment.assess(session: session, generatedAt: tenMinutesLater)
        // Without the sweeps, the count stays at zero, so the report can never reach "reopen this app" for a
        // window the user merely put in the Dock.
        #expect(session.frameStreamRestartCount == 0)
        #expect(assessment.recoveryEscalated == false)
        #expect(assessment.reopenEscalated == false)
        #expect(assessment.recommendedAction != "reopen-windows-app")
        #expect(assessment.recommendedAction != "recover-window-capture")
    }

    @Test("still sweeps a window that is stale for a real reason")
    func sweepsUnpausedStaleWindow() async {
        let model = await modelWithStreamingNotepad()

        // The exclusion must be scoped to paused windows only, or pausing anything would disable recovery for
        // everything.
        let restarted = await model.restartStaleFrameSubscriptions(
            generatedAt: Date(timeIntervalSince1970: 1_700)
        )

        #expect(restarted == ["hwnd:0003029A"])
    }

    @Test("does not count a pause as a restart attempt")
    func pauseIsNotARestart() async throws {
        let model = await modelWithStreamingNotepad()
        let restartsBefore = try #require(model.mirrorSessions.first).frameStreamRestartCount

        await model.pauseFrameStream(windowId: "hwnd:0003029A")
        await model.resumeFrameStream(windowId: "hwnd:0003029A")

        // Minimizing is not a recovery attempt, and restoring is not evidence that a capture problem went
        // away. Either would corrupt the escalation ladder's history.
        let session = try #require(model.mirrorSessions.first)
        #expect(session.frameStreamRestartCount == restartsBefore)
    }

    @Test("resumes streaming and restarts the first-frame timeout")
    func resumesStreamWhenRestored() async throws {
        let model = await modelWithStreamingNotepad()
        await model.pauseFrameStream(windowId: "hwnd:0003029A")

        let resumedAt = Date(timeIntervalSince1970: 2_000)
        let resumed = await model.resumeFrameStream(windowId: "hwnd:0003029A", resumedAt: resumedAt)
        #expect(resumed)

        #expect(model.isFrameStreamPaused(windowId: "hwnd:0003029A") == false)
        // Set on resume so a window that comes back and then genuinely fails to draw is still caught.
        let session = try #require(model.mirrorSessions.first)
        #expect(session.frameStreamRequestedAt == resumedAt)
    }

    @Test("catches a restored window that never draws again")
    func restoredWindowStillTimesOut() async throws {
        let model = await modelWithStreamingNotepad()
        await model.pauseFrameStream(windowId: "hwnd:0003029A")
        await model.resumeFrameStream(windowId: "hwnd:0003029A", resumedAt: Date(timeIntervalSince1970: 2_000))

        let session = try #require(model.mirrorSessions.first)
        let assessment = WindowFrameStreamAssessment.assess(
            session: session,
            generatedAt: Date(timeIntervalSince1970: 2_020)
        )

        // Pausing must not make a window permanently exempt from the health checks.
        #expect(assessment.status == .stale)
    }

    @Test("refuses to pause twice")
    func doesNotPauseTwice() async {
        let model = await modelWithStreamingNotepad()

        let first = await model.pauseFrameStream(windowId: "hwnd:0003029A")
        #expect(first)
        // A second unsubscribe would be a message the guest answers with window_not_tracked, which the host
        // cannot even read on this path.
        let second = await model.pauseFrameStream(windowId: "hwnd:0003029A")
        #expect(second == false)
    }

    @Test("serializes a rapid minimize and restore so the visible window is not left paused")
    func serializesRapidMinimizeAndRestore() async throws {
        let service = FakeDashboardService(health: .captureReady)
        let model = HostDashboardModel(
            service: service,
            restoreIntentStore: FrameRecoveryIntentStore(),
            pendingLaunchIntentStore: FrameRecoveryPendingStore()
        )
        await model.load()
        await model.launchNotepad()
        model.receiveWindowFrame(.notepadFirstFrame, receivedAt: Date(timeIntervalSince1970: 1_000))
        let windowID = "hwnd:0003029A"
        service.beforeFrameUnsubscription = {
            try await Task.sleep(nanoseconds: 50_000_000)
        }

        let pause = Task { @MainActor in
            await model.pauseFrameStream(windowId: windowID)
        }
        try await Task.sleep(nanoseconds: 10_000_000)
        let resume = Task { @MainActor in
            await model.resumeFrameStream(windowId: windowID)
        }

        #expect(await pause.value)
        #expect(await resume.value)
        #expect(model.isFrameStreamPaused(windowId: windowID) == false)
        #expect(service.frameUnsubscriptions == [windowID])
        #expect(service.frameSubscriptions == [windowID, windowID])
    }

    @Test("refuses to resume a window that was never paused")
    func doesNotResumeUnpausedWindow() async {
        let model = await modelWithStreamingNotepad()

        let resumed = await model.resumeFrameStream(windowId: "hwnd:0003029A")
        #expect(resumed == false)
    }

    @Test("ignores an unknown window")
    func ignoresUnknownWindow() async {
        let model = await modelWithStreamingNotepad()

        let paused = await model.pauseFrameStream(windowId: "hwnd:DEADBEEF")
        let resumed = await model.resumeFrameStream(windowId: "hwnd:DEADBEEF")
        #expect(paused == false)
        #expect(resumed == false)
    }

    @Test("forgets a paused window once it closes")
    func forgetsPausedWindowOnClose() async throws {
        let model = await modelWithStreamingNotepad()
        await model.pauseFrameStream(windowId: "hwnd:0003029A")

        _ = try await model.receiveProtocolMessage(Data(WindowClosedEvent.notepadClosedJSON.utf8))

        // A window minimized and then closed must not stay in the paused set: a later window reusing the same
        // HWND would be treated as already paused and never resubscribed.
        #expect(model.isFrameStreamPaused(windowId: "hwnd:0003029A") == false)
    }
}

/// The control event pump had its only `do/catch` outside the `for try await`, so **one** undecodable message
/// ended the connection: phase dropped to `.reconnecting` and the caller backed off. Sent repeatedly, the host
/// never held a stable event connection, and window updates, clipboard, and notifications stopped for as long
/// as it continued. The binary frame channel already tolerated 8 consecutive failures; the JSON pump had no
/// equivalent.
@Suite("Control pump resilience")
@MainActor
struct ControlPumpResilienceTests {
    private static let malformed = Data("{ not json".utf8)
    private static var goodFrame: Data { Data(WindowFrameEvent.notepadFirstFrameJSON.utf8) }

    @Test("keeps processing after one undecodable message")
    func survivesOneMalformedMessage() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))
        await model.launchNotepad()
        let source = StaticHostEventSource(messages: [Self.malformed, Self.goodFrame])

        var handled: [HostProtocolMessageResult] = []
        await model.consumeProtocolMessages(from: source) { handled.append($0) }

        // Before the fix this was empty: the malformed message threw out of the loop and the frame behind it
        // was never read.
        #expect(handled == [.handledWindowFrame(windowId: "hwnd:0003029A")])
    }

    @Test("gives up after the tolerance of consecutive undecodable messages")
    func stopsAfterTolerance() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))
        await model.launchNotepad()
        var messages = Array(
            repeating: Self.malformed,
            count: HostDashboardModel.undecodableControlMessageTolerance
        )
        messages.append(Self.goodFrame)
        let source = StaticHostEventSource(messages: messages)

        var handled: [HostProtocolMessageResult] = []
        await model.consumeProtocolMessages(from: source) { handled.append($0) }

        // A persistent framing disagreement still has to surface rather than looping on garbage forever, so
        // the frame after the tolerance is deliberately never reached.
        #expect(handled.isEmpty)
        #expect(model.phase == .reconnecting)
    }

    @Test("counts consecutively, so interleaved garbage never accumulates")
    func toleranceCountsConsecutively() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))
        await model.launchNotepad()
        let goodMessageCount = HostDashboardModel.undecodableControlMessageTolerance * 2
        var messages: [Data] = []
        for _ in 0..<goodMessageCount {
            messages.append(Self.malformed)
            messages.append(Self.goodFrame)
        }
        let source = StaticHostEventSource(messages: messages)

        var handled: [HostProtocolMessageResult] = []
        await model.consumeProtocolMessages(from: source) { handled.append($0) }

        // A guest that is merely lossy rather than broken must not be disconnected. Counting totals instead of
        // consecutive failures would have ended this connection a third of the way through.
        #expect(handled.count == goodMessageCount)
    }

    @Test("still ends the connection when the stream itself fails")
    func streamFailureStillEndsConnection() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))
        await model.load()
        let source = StaticHostEventSource(messages: [], failure: URLError(.networkConnectionLost))

        await model.consumeProtocolMessages(from: source) { _ in }

        // Per-message tolerance must not swallow a dropped connection: that one has to reach the retry loop.
        #expect(model.phase == .reconnecting)
    }
}

/// Guest window bounds and titles reached AppKit unclamped. `initialFrame` was correctly clamped, but the
/// clamping was never extended to `contentMinSize` and `contentAspectRatio`, which are re-applied from the raw
/// values on every `window.updated` — so that is the path a guest would use to keep handing AppKit absurd
/// numbers.
@Suite("Guest window sanitizing")
struct GuestWindowSanitizingTests {
    private static func window(title: String, width: Int, height: Int) -> WindowCreatedEvent {
        WindowCreatedEvent(
            windowId: "hwnd:0003029A",
            processId: 4912,
            appId: "winapp_notepad",
            title: title,
            bounds: WindowBounds(x: 0, y: 0, width: width, height: height),
            state: "normal",
            focused: true
        )
    }

    @Test("leaves an ordinary window untouched")
    func leavesOrdinaryWindowAlone() {
        let event = Self.window(title: "Untitled - Notepad", width: 1_280, height: 800)

        #expect(HostDashboardModel.sanitizedGuestWindow(event) == event)
    }

    @Test("clamps an absurd extent")
    func clampsAbsurdExtent() {
        // Bounds of 1 x 2000000000 handed AppKit a two-billion-point content minimum and a degenerate resize
        // ratio, because `minimumContentSize` scales by `min(1, max(320/w, 320/h))` and that does not bound the
        // larger dimension.
        let sanitized = HostDashboardModel.sanitizedGuestWindow(
            Self.window(title: "x", width: 1, height: 2_000_000_000)
        )

        #expect(sanitized.bounds.width == 1)
        #expect(sanitized.bounds.height == VeilFrameChannelCodec.maximumSurfaceDimension)
    }

    @Test("shares the frame channel's ceiling so one number describes the largest window")
    func extentSharesCodecCeiling() {
        let ceiling = VeilFrameChannelCodec.maximumSurfaceDimension

        #expect(HostDashboardModel.clampedWindowExtent(ceiling) == ceiling)
        #expect(HostDashboardModel.clampedWindowExtent(ceiling + 1) == ceiling)
        #expect(HostDashboardModel.clampedWindowExtent(Int.max) == ceiling)
    }

    @Test("floors a negative extent at zero rather than inverting it")
    func floorsNegativeExtent() {
        // Zero is already handled downstream — `contentAspectRatio` returns nil and the window stays freely
        // resizable — but a negative extent would flow into arithmetic that assumes it is not.
        #expect(HostDashboardModel.clampedWindowExtent(-1) == 0)
        #expect(HostDashboardModel.clampedWindowExtent(0) == 0)
    }

    @Test("truncates a title long enough to be a layout problem")
    func truncatesLongTitle() {
        let sanitized = HostDashboardModel.sanitizedGuestWindow(
            Self.window(title: String(repeating: "a", count: 100_000), width: 800, height: 600)
        )

        #expect(sanitized.title.count == HostDashboardModel.maximumWindowTitleLength)
    }

    @Test("replaces newlines and control characters in a title")
    func flattensTitle() {
        // A title is drawn on one line in a titlebar and in a menu item, so an embedded newline is a rendering
        // defect rather than content.
        #expect(HostDashboardModel.sanitizedWindowTitle("Report\nDraft\tv2") == "Report Draft v2")
        #expect(HostDashboardModel.sanitizedWindowTitle("plain title") == "plain title")
    }

    @Test("keeps a title that is long but not absurd")
    func keepsReasonableTitle() {
        let title = String(repeating: "b", count: HostDashboardModel.maximumWindowTitleLength)

        #expect(HostDashboardModel.sanitizedWindowTitle(title) == title)
    }

    @Test("does not split a grapheme cluster when truncating")
    func truncatesOnCharacterBoundaries() {
        let title = String(repeating: "🇰🇷", count: 500)

        let sanitized = HostDashboardModel.sanitizedWindowTitle(title)

        #expect(sanitized.count == HostDashboardModel.maximumWindowTitleLength)
        #expect(sanitized.allSatisfy { $0 == "🇰🇷" })
        #expect(sanitized.contains("\u{FFFD}") == false)
    }
}

/// The host bounded its own outbound committed text at 4096 UTF-16 units and rejected control characters, then
/// accepted inbound guest clipboard text with no bound of any kind — and that text is both retained and written
/// straight to `NSPasteboard`.
@Suite("Guest clipboard bounds")
@MainActor
struct GuestClipboardBoundsTests {
    private func clipboard(sequence: Int, text: String) -> ClipboardTextSet {
        ClipboardTextSet(
            requestId: "req_guest_\(sequence)",
            origin: "guest",
            sequence: sequence,
            text: text
        )
    }

    @Test("accepts a clipboard the size of a real document")
    func acceptsRealisticClipboard() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .clipboardReady))
        await model.load()

        // Nothing a person actually copies should be refused, so the bound sits far above committed-text size.
        #expect(model.receiveClipboardText(clipboard(sequence: 1, text: String(repeating: "a", count: 200_000))))
        #expect(model.latestGuestClipboardText?.count == 200_000)
    }

    @Test("accepts Windows copies again after the agent reconnects and counts from 1")
    @MainActor
    func acceptsClipboardAfterAgentRestart() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .clipboardReady))
        await model.load()

        #expect(model.receiveClipboardText(clipboard(sequence: 120, text: "before restart")))
        // An older sequence on the same connection is still a stale update.
        #expect(model.receiveClipboardText(clipboard(sequence: 1, text: "stale")) == false)

        // A restarted agent opens a new event connection and starts its own count over.
        await model.consumeProtocolMessages(
            from: StaticHostEventSource(messages: [], failure: URLError(.networkConnectionLost))
        ) { _ in }

        #expect(model.receiveClipboardText(clipboard(sequence: 1, text: "after restart")))
        #expect(model.latestGuestClipboardText == "after restart")
    }

    @Test("refuses an unbounded clipboard rather than truncating it")
    func refusesOversizedClipboard() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .clipboardReady))
        await model.load()
        let oversized = String(
            repeating: "a",
            count: HostDashboardModel.maximumGuestClipboardUTF16Length + 1
        )

        #expect(model.receiveClipboardText(clipboard(sequence: 1, text: oversized)) == false)
        // Truncating would be worse than refusing: the user pastes half a document into something and has no
        // way to notice.
        #expect(model.latestGuestClipboardText == nil)
    }

    @Test("does not consume a sequence number for a refused clipboard")
    func refusedClipboardDoesNotConsumeSequence() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .clipboardReady))
        await model.load()
        let oversized = String(
            repeating: "a",
            count: HostDashboardModel.maximumGuestClipboardUTF16Length + 1
        )

        #expect(model.receiveClipboardText(clipboard(sequence: 5, text: oversized)) == false)
        // The rejection must not advance loop-prevention state, or a legitimate update at a lower sequence
        // would be discarded as stale afterwards.
        #expect(model.receiveClipboardText(clipboard(sequence: 1, text: "hello")))
        #expect(model.latestGuestClipboardText == "hello")
    }

    @Test("counts UTF-16 code units, because that is what the payload costs")
    func countsCodeUnits() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .clipboardReady))
        await model.load()
        // Each emoji is one Character and two UTF-16 code units, so this is just over the bound in units while
        // being well under it in characters.
        let emoji = String(
            repeating: "🎉",
            count: HostDashboardModel.maximumGuestClipboardUTF16Length / 2 + 1
        )

        #expect(model.receiveClipboardText(clipboard(sequence: 1, text: emoji)) == false)
    }
}

/// Bounding one message does nothing about a megabyte every ten milliseconds. Guest clipboard updates own the
/// user's pasteboard, and notifications post under Veil's identity with guest-chosen text — so the flood case is
/// a phishing surface rather than only a nuisance.
@Suite("Guest event rate limiting")
@MainActor
struct GuestEventRateLimitingTests {
    private static let origin = Date(timeIntervalSince1970: 1_000)

    private func clipboard(sequence: Int) -> ClipboardTextSet {
        ClipboardTextSet(
            requestId: "req_guest_\(sequence)",
            origin: "guest",
            sequence: sequence,
            text: "copied \(sequence)"
        )
    }

    private func notification(id: String) -> WindowsNotificationReceivedEvent {
        WindowsNotificationReceivedEvent(
            notificationId: id,
            appId: "winapp_notepad",
            appName: "Notepad",
            title: "Message",
            body: "body",
            receivedAt: "2026-08-16T00:00:00Z"
        )
    }

    @Test("drops a clipboard flood down to the intended rate")
    func dropsClipboardFlood() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .clipboardReady))
        await model.load()

        var accepted = 0
        for sequence in 1...500 {
            // All inside one second: the shape of the attack, and the reason a size bound alone was not enough.
            let at = Self.origin.addingTimeInterval(Double(sequence) * 0.002)
            if model.receiveClipboardText(clipboard(sequence: sequence), receivedAt: at) {
                accepted += 1
            }
        }

        #expect(accepted == GuestEventRateLimiter.guestClipboard.maximumEvents)
    }

    @Test("leaves ordinary copying alone")
    func allowsOrdinaryCopying() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .clipboardReady))
        await model.load()

        // Two copies a second for a minute. A limiter that interfered here would be worse than none: it would
        // silently discard the user's real work.
        var accepted = 0
        for sequence in 1...120 {
            let at = Self.origin.addingTimeInterval(Double(sequence) * 0.5)
            if model.receiveClipboardText(clipboard(sequence: sequence), receivedAt: at) {
                accepted += 1
            }
        }

        #expect(accepted == 120)
    }

    @Test("a rate-limited clipboard update does not consume its sequence")
    func rateLimitedClipboardKeepsSequenceUsable() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .clipboardReady))
        await model.load()
        let limit = GuestEventRateLimiter.guestClipboard.maximumEvents

        for sequence in 1...limit {
            _ = model.receiveClipboardText(clipboard(sequence: sequence), receivedAt: Self.origin)
        }
        // Refused for rate, so it must not advance loop-prevention state.
        #expect(model.receiveClipboardText(clipboard(sequence: limit + 1), receivedAt: Self.origin) == false)
        #expect(model.latestGuestClipboardText == "copied \(limit)")

        // Once the window passes, the next update still works even though its sequence is only one higher.
        let later = Self.origin.addingTimeInterval(GuestEventRateLimiter.guestClipboard.window + 1)
        #expect(model.receiveClipboardText(clipboard(sequence: limit + 1), receivedAt: later))
        #expect(model.latestGuestClipboardText == "copied \(limit + 1)")
    }

    @Test("a malformed clipboard update does not spend the allowance")
    func rejectedClipboardDoesNotSpendBudget() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .clipboardReady))
        await model.load()

        // Wrong origin: rejected before the limiter. Otherwise a guest could deny the user their own clipboard
        // by sending messages that were never going to be accepted anyway.
        for sequence in 1...500 {
            let hostOrigin = ClipboardTextSet(
                requestId: "req_host_\(sequence)",
                origin: "host",
                sequence: sequence,
                text: "ignored"
            )
            #expect(model.receiveClipboardText(hostOrigin, receivedAt: Self.origin) == false)
        }

        #expect(model.receiveClipboardText(clipboard(sequence: 1_000), receivedAt: Self.origin))
    }

    @Test("drops a notification flood that rotates ids to defeat the dedupe window")
    func dropsNotificationFlood() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))
        await model.load()

        var accepted = 0
        for index in 1...500 {
            let at = Self.origin.addingTimeInterval(Double(index) * 0.01)
            if model.receiveWindowsNotification(notification(id: "notif_\(index)"), receivedAt: at) {
                accepted += 1
            }
        }

        // The five-entry dedupe history stops repeats, not floods: rotating six ids defeats it completely, which
        // is why this needed a rate limit and not a wider dedupe window.
        #expect(accepted == GuestEventRateLimiter.guestNotifications.maximumEvents)
    }

    @Test("leaves a busy but real notification stream alone")
    func allowsRealNotificationStream() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .captureReady))
        await model.load()

        // One every ten seconds for an hour: a busy mail client, not an attack.
        var accepted = 0
        for index in 1...360 {
            let at = Self.origin.addingTimeInterval(Double(index) * 10)
            if model.receiveWindowsNotification(notification(id: "notif_\(index)"), receivedAt: at) {
                accepted += 1
            }
        }

        #expect(accepted == 360)
    }
}

@Suite("Clipboard images and files")
@MainActor
struct ClipboardImageAndFilesModelTests {
    /// The 2×2 PNG in `harness/protocol-fixtures/clipboard.image.set.*.json`.
    private static let png = Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAEUlEQVR4nGP4z8DwH4QZYAwAR8oH+WdZbrcAAAAASUVORK5CYII="
    )!

    private func guestImage(sequence: Int) throws -> ClipboardImageSet {
        try ClipboardImagePayload(png: Self.png).message(
            requestId: "evt_clipboard_\(sequence)",
            origin: "guest",
            sequence: sequence
        )
    }

    @Test("sends a host image with the shared clipboard sequence")
    func sendsHostImage() async throws {
        let service = FakeDashboardService(health: .imageClipboardReady)
        let model = HostDashboardModel(service: service)
        await model.load()

        #expect(await model.sendHostClipboardText("first") == .sent)
        #expect(await model.sendHostClipboardImage(png: Self.png) == .sent)

        let image = try #require(service.clipboardImages.first)
        #expect(image.sequence == 2)
        #expect(image.origin == "host")
        #expect(image.width == 2 && image.height == 2)
        #expect(try ClipboardImagePayload(message: image).png == Self.png)
    }

    @Test("refuses to paste an image an older agent cannot receive")
    func refusesImageWithoutCapability() async {
        let service = FakeDashboardService(health: .clipboardReady)
        let model = HostDashboardModel(service: service)
        await model.load()

        // `.skipped` would let the paste shortcut through and paste Windows' own stale clipboard.
        guard case .failed = await model.sendHostClipboardImage(png: Self.png) else {
            Issue.record("Expected an image paste without the capability to fail.")
            return
        }
        #expect(service.clipboardImages.isEmpty)
    }

    @Test("refuses an image above the byte bound without sending it")
    func refusesOversizedImage() async {
        let service = FakeDashboardService(health: .imageClipboardReady)
        let model = HostDashboardModel(service: service)
        await model.load()

        var oversized = Self.png
        oversized.append(Data(count: ClipboardImagePayload.maximumByteCount))
        guard case .failed = await model.sendHostClipboardImage(png: oversized) else {
            Issue.record("Expected an oversized image to fail.")
            return
        }
        #expect(service.clipboardImages.isEmpty)
        #expect(model.clipboardSequence == 0)
    }

    @Test("text and image share one guest sequence space")
    func sharesGuestSequence() async throws {
        let model = HostDashboardModel(service: FakeDashboardService(health: .imageClipboardReady))
        await model.load()

        #expect(model.receiveClipboardImage(try guestImage(sequence: 9)))
        #expect(model.latestGuestClipboardImage?.png == Self.png)
        #expect(!model.receiveClipboardText(
            ClipboardTextSet(requestId: "evt_clipboard_8", origin: "guest", sequence: 8, text: "older")
        ))
        #expect(!model.receiveClipboardImage(try guestImage(sequence: 9)))
    }

    @Test("rejects a guest image whose hash does not match its bytes")
    func rejectsTamperedImage() async throws {
        let model = HostDashboardModel(service: FakeDashboardService(health: .imageClipboardReady))
        await model.load()

        var image = try guestImage(sequence: 1)
        image.sha256 = String(repeating: "0", count: 64)
        #expect(!model.receiveClipboardImage(image))
        #expect(model.latestGuestClipboardImage == nil)
        // A rejected message must not advance the sequence, or a guest could block later real updates.
        #expect(model.lastGuestClipboardSequence == 0)
    }

    @Test("consumes a guest image event from the event stream")
    func consumesGuestImageEvent() async throws {
        let model = HostDashboardModel(service: FakeDashboardService(health: .imageClipboardReady))
        await model.load()
        let message = try JSONEncoder.veilProtocol.encode(guestImage(sequence: 3))
        var results: [HostProtocolMessageResult] = []

        await model.consumeProtocolMessages(from: StaticHostEventSource(messages: [message, message])) { result in
            results.append(result)
        }

        #expect(results == [.handledClipboardImage(sequence: 3), .ignored])
    }

    @Test("names shared-folder files to an agent that can place them")
    func sendsClipboardFiles() async throws {
        let service = FakeDashboardService(health: .imageClipboardReady)
        let model = HostDashboardModel(service: service)
        await model.load()

        let outcome = await model.sendHostClipboardFiles(
            shareName: "VeilShared",
            relativePaths: [#"Veil Clipboard\20261105-140102-1A2B3C\report.pdf"#]
        )

        #expect(outcome == .sent)
        let files = try #require(service.clipboardFiles.first)
        #expect(files.origin == "host")
        #expect(files.relativePaths == [#"Veil Clipboard\20261105-140102-1A2B3C\report.pdf"#])
    }
}

@Suite("Clipboard files from Windows in the model")
@MainActor
struct ClipboardGuestFilesModelTests {
    private func guestFiles(sequence: Int, name: String = "budget.xlsx") -> ClipboardFilesSet {
        ClipboardFilesSet(
            requestId: "evt_clipboard_\(sequence)",
            origin: "guest",
            sequence: sequence,
            shareName: "VeilShared",
            relativePaths: ["Veil Clipboard from Windows\\20261111-050102-4D5E6F\\\(name)"]
        )
    }

    @Test("consumes a guest file copy from the event stream once")
    func consumesGuestFiles() async throws {
        let model = HostDashboardModel(service: FakeDashboardService(health: .imageClipboardReady))
        await model.load()
        let message = try JSONEncoder.veilProtocol.encode(guestFiles(sequence: 4))
        var results: [HostProtocolMessageResult] = []

        await model.consumeProtocolMessages(from: StaticHostEventSource(messages: [message, message])) { result in
            results.append(result)
        }

        #expect(results == [.handledClipboardFiles(sequence: 4), .ignored])
        #expect(model.latestGuestClipboardFiles?.fileNames == ["budget.xlsx"])
    }

    @Test("shares the guest sequence space with text and does not advance on a rejected copy")
    func sharesSequence() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .imageClipboardReady))
        await model.load()

        #expect(!model.receiveClipboardFiles(guestFiles(sequence: 2, name: "a\u{202E}txt.exe")))
        #expect(model.lastGuestClipboardSequence == 0)
        #expect(model.receiveClipboardText(ClipboardTextSet(requestId: "evt_clipboard_5", origin: "guest", sequence: 5, text: "x")))
        #expect(!model.receiveClipboardFiles(guestFiles(sequence: 4)))
        #expect(model.latestGuestClipboardFiles == nil)
        #expect(model.receiveClipboardFiles(guestFiles(sequence: 6)))
        #expect(model.lastGuestClipboardSequence == 6)
    }

    @Test("ignores a host-origin file copy arriving from the guest")
    func ignoresHostOrigin() async {
        let model = HostDashboardModel(service: FakeDashboardService(health: .imageClipboardReady))
        await model.load()
        var message = guestFiles(sequence: 3)
        message.origin = "host"

        #expect(!model.receiveClipboardFiles(message))
    }
}
