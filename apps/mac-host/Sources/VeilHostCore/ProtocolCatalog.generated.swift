// Generated from packages/protocol/catalog.json by packages/protocol/scripts/generate.mjs. Do not edit;
// change the catalog and run `npm --prefix packages/protocol run generate`.

/// Every message type of the host/guest protocol; see `docs/protocol.md`.
public enum MessageType: String, Codable, Sendable, CaseIterable {
    /// Asks the agent for its version, session, and capabilities.
    case agentHealthRequest = "agent.health.request"
    /// The agent's protocol version, build, session, and capabilities.
    case agentHealthResponse = "agent.health.response"
    /// The host's proof that it holds the machine's agent key: the first message on a connection opened with the challenge handshake.
    case authProof = "auth.proof"
    /// Asks for the Windows apps the host may launch.
    case appListRequest = "app.list.request"
    /// The launchable Windows apps.
    case appListResponse = "app.list.response"
    /// Starts a Windows app, or reuses its open window.
    case appLaunchRequest = "app.launch.request"
    /// Whether the launch was accepted, followed by the window's window.created.
    case appLaunchResponse = "app.launch.response"
    /// Writes a file sent inline into Windows and opens it in an app.
    case fileOpenRequest = "file.open.request"
    /// Opens a file from the shared folder in an app.
    case sharedFileOpenRequest = "file.open.shared.request"
    /// Whether the open was accepted, followed by the window's window.created.
    case fileOpenResponse = "file.open.response"
    /// A top-level window to mirror.
    case windowCreated = "window.created"
    /// Asks for the windows already open.
    case windowListRequest = "window.list.request"
    /// The open windows' IDs, each followed by its window.created.
    case windowListResponse = "window.list.response"
    /// A mirrored window's title, bounds, or state changed.
    case windowUpdated = "window.updated"
    /// A mirrored window closed.
    case windowClosed = "window.closed"
    /// A JSON-encoded image of a window.
    case windowFrame = "window.frame"
    /// A window's pixels did not change since the last frame.
    case windowFrameUnchanged = "window.frame.unchanged"
    /// Starts streaming a window's frames.
    case windowFrameSubscribe = "window.frame.subscribe"
    /// Stops streaming a window's frames.
    case windowFrameUnsubscribe = "window.frame.unsubscribe"
    /// Brings a window to the front in Windows.
    case windowFocusRequest = "window.focus.request"
    /// Whether the window came to the front.
    case windowFocusResponse = "window.focus.response"
    /// Asks a window to close.
    case windowCloseRequest = "window.close.request"
    /// Whether the close was sent.
    case windowCloseResponse = "window.close.response"
    /// Resizes a window.
    case windowResizeRequest = "window.resize.request"
    /// The window's bounds after the resize.
    case windowResizeResponse = "window.resize.response"
    /// Changes the Windows display resolution.
    case displayResizeRequest = "display.resize.request"
    /// The display mode after the change.
    case displayResizeResponse = "display.resize.response"
    /// Changes or restores the Windows display scale.
    case displayScaleRequest = "display.scale.request"
    /// The display scale after the change.
    case displayScaleResponse = "display.scale.response"
    /// Shuts Windows down.
    case systemShutdownRequest = "system.shutdown.request"
    /// Chooses how the agent captures window pixels.
    case frameCaptureStrategySet = "frame.capture.strategy.set"
    /// Whether Windows began to shut down.
    case systemShutdownResponse = "system.shutdown.response"
    /// Every mirrored window's position and stacking order.
    case windowLayout = "window.layout"
    /// Which standard pointer Windows shows, so the Mac pointer takes that shape over mirrored windows.
    case cursorShape = "cursor.shape"
    /// Which windows the virtual display shows, and whether it hides the desktop.
    case windowCropSet = "window.crop.set"
    /// Moves a window.
    case windowMoveRequest = "window.move.request"
    /// A mouse button, move, or scroll at a point in a window.
    case inputMouse = "input.mouse"
    /// A key press or release.
    case inputKey = "input.key"
    /// Text typed into a window, including composition.
    case inputText = "input.text"
    /// Turns the Windows input method on or off.
    case inputImeSet = "input.ime.set"
    /// Clipboard text copied on one side.
    case clipboardTextSet = "clipboard.text.set"
    /// A clipboard image copied on one side.
    case clipboardImageSet = "clipboard.image.set"
    /// Clipboard files copied on one side, by path in a shared folder.
    case clipboardFilesSet = "clipboard.files.set"
    /// Confirms a command when the agent advertises operationAcks.
    case operationAck = "operation.ack"
    /// Asks Windows for permission to read notifications.
    case notificationListenerRequest = "notification.listener.request"
    /// The notification listener's access state.
    case notificationListenerResponse = "notification.listener.response"
    /// A Windows notification to show on the Mac.
    case notificationReceived = "notification.received"
    /// Prepares the shared folder in Windows.
    case sharedFolderRequest = "shared.folder.request"
    /// The shared folder's state.
    case sharedFolderResponse = "shared.folder.response"
    /// Sets the Windows clock from the Mac's.
    case timeSyncRequest = "time.sync.request"
    /// Repairs Windows time synchronization.
    case timeSyncRepairRequest = "time.sync.repair.request"
    /// The result of the time sync repair.
    case timeSyncRepairResponse = "time.sync.repair.response"
    /// The Windows clock after the sync.
    case timeSyncResponse = "time.sync.response"
    /// Sets Windows light or dark mode and accent color.
    case appearanceSetRequest = "appearance.set.request"
    /// The appearance after the change.
    case appearanceSetResponse = "appearance.set.response"
    /// Turns Windows visual effects down or back.
    case visualEffectsSetRequest = "visual.effects.set.request"
    /// The visual effects after the change.
    case visualEffectsSetResponse = "visual.effects.set.response"
    /// Installs the Veil Tools update from the tools media.
    case toolsUpdateRequest = "tools.update.request"
    /// Installs the GPU driver from the tools media.
    case gpuDriverInstallRequest = "gpu.driver.install.request"
    /// Whether the driver install began.
    case gpuDriverInstallResponse = "gpu.driver.install.response"
    /// Whether the update began.
    case toolsUpdateResponse = "tools.update.response"
    /// Maps a Mac folder shared over WebDAV to a drive letter.
    case hostFolderMountRequest = "host.folder.mount.request"
    /// The mapped drive.
    case hostFolderMountResponse = "host.folder.mount.response"
    /// Removes a mapped Mac folder.
    case hostFolderUnmountRequest = "host.folder.unmount.request"
    /// Whether the drive was removed.
    case hostFolderUnmountResponse = "host.folder.unmount.response"
    /// A request or message failed; carries a code and message.
    case error = "error"
}

public extension MessageType {
    /// A message the guest sends on its own, never as the reply to a request. A connection waiting for a
    /// reply skips it.
    var isUnsolicited: Bool {
        switch self {
        case .windowUpdated, .windowClosed, .windowFrame, .windowFrameUnchanged, .windowLayout, .cursorShape, .clipboardTextSet, .clipboardImageSet, .clipboardFilesSet, .notificationReceived:
            true
        default:
            false
        }
    }
}

/// The protocol versions this build speaks.
public enum VeilProtocol {
    /// The version this build sends.
    public static let version = 1
    /// The oldest version this build still understands.
    public static let minimumVersion = 1

    /// Whether a peer that reports `version` can be served. Each side turns away a peer older than its own
    /// minimum; the newer side of a pair speaks the older side's version.
    public static func acceptsPeer(_ version: Int) -> Bool {
        version >= minimumVersion
    }
}
