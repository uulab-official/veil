// Generated from packages/protocol/catalog.json by packages/protocol/scripts/generate.mjs. Do not edit;
// change the catalog and run `npm --prefix packages/protocol run generate`.

namespace Veil.Agent;

/// <summary>Every message type of the host/guest protocol; see <c>docs/protocol.md</c>.</summary>
public static class MessageTypes
{
    /// <summary>Asks the agent for its version, session, and capabilities.</summary>
    public const string AgentHealthRequest = "agent.health.request";
    /// <summary>The agent's protocol version, build, session, and capabilities.</summary>
    public const string AgentHealthResponse = "agent.health.response";
    /// <summary>The host's proof that it holds the machine's agent key: the first message on a connection opened with the challenge handshake.</summary>
    public const string AuthProof = "auth.proof";
    /// <summary>Asks for the Windows apps the host may launch.</summary>
    public const string AppListRequest = "app.list.request";
    /// <summary>The launchable Windows apps.</summary>
    public const string AppListResponse = "app.list.response";
    /// <summary>Starts a Windows app, or reuses its open window.</summary>
    public const string AppLaunchRequest = "app.launch.request";
    /// <summary>Whether the launch was accepted, followed by the window's window.created.</summary>
    public const string AppLaunchResponse = "app.launch.response";
    /// <summary>Writes a file sent inline into Windows and opens it in an app.</summary>
    public const string FileOpenRequest = "file.open.request";
    /// <summary>Opens a file from the shared folder in an app.</summary>
    public const string SharedFileOpenRequest = "file.open.shared.request";
    /// <summary>Whether the open was accepted, followed by the window's window.created.</summary>
    public const string FileOpenResponse = "file.open.response";
    /// <summary>A top-level window to mirror.</summary>
    public const string WindowCreated = "window.created";
    /// <summary>Asks for the windows already open.</summary>
    public const string WindowListRequest = "window.list.request";
    /// <summary>The open windows' IDs, each followed by its window.created.</summary>
    public const string WindowListResponse = "window.list.response";
    /// <summary>A mirrored window's title, bounds, or state changed.</summary>
    public const string WindowUpdated = "window.updated";
    /// <summary>A mirrored window closed.</summary>
    public const string WindowClosed = "window.closed";
    /// <summary>A JSON-encoded image of a window.</summary>
    public const string WindowFrame = "window.frame";
    /// <summary>A window's pixels did not change since the last frame.</summary>
    public const string WindowFrameUnchanged = "window.frame.unchanged";
    /// <summary>Starts streaming a window's frames.</summary>
    public const string WindowFrameSubscribe = "window.frame.subscribe";
    /// <summary>Stops streaming a window's frames.</summary>
    public const string WindowFrameUnsubscribe = "window.frame.unsubscribe";
    /// <summary>Brings a window to the front in Windows.</summary>
    public const string WindowFocusRequest = "window.focus.request";
    /// <summary>Whether the window came to the front.</summary>
    public const string WindowFocusResponse = "window.focus.response";
    /// <summary>Asks a window to close.</summary>
    public const string WindowCloseRequest = "window.close.request";
    /// <summary>Whether the close was sent.</summary>
    public const string WindowCloseResponse = "window.close.response";
    /// <summary>Resizes a window.</summary>
    public const string WindowResizeRequest = "window.resize.request";
    /// <summary>The window's bounds after the resize.</summary>
    public const string WindowResizeResponse = "window.resize.response";
    /// <summary>Changes the Windows display resolution.</summary>
    public const string DisplayResizeRequest = "display.resize.request";
    /// <summary>The display mode after the change.</summary>
    public const string DisplayResizeResponse = "display.resize.response";
    /// <summary>Changes or restores the Windows display scale.</summary>
    public const string DisplayScaleRequest = "display.scale.request";
    /// <summary>The display scale after the change.</summary>
    public const string DisplayScaleResponse = "display.scale.response";
    /// <summary>Shuts Windows down.</summary>
    public const string SystemShutdownRequest = "system.shutdown.request";
    /// <summary>Chooses how the agent captures window pixels.</summary>
    public const string FrameCaptureStrategySet = "frame.capture.strategy.set";
    /// <summary>Whether Windows began to shut down.</summary>
    public const string SystemShutdownResponse = "system.shutdown.response";
    /// <summary>Every mirrored window's position and stacking order.</summary>
    public const string WindowLayout = "window.layout";
    /// <summary>Which standard pointer Windows shows, so the Mac pointer takes that shape over mirrored windows.</summary>
    public const string CursorShape = "cursor.shape";
    /// <summary>Which windows the virtual display shows, and whether it hides the desktop.</summary>
    public const string WindowCropSet = "window.crop.set";
    /// <summary>Moves a window.</summary>
    public const string WindowMoveRequest = "window.move.request";
    /// <summary>A mouse button, move, or scroll at a point in a window.</summary>
    public const string InputMouse = "input.mouse";
    /// <summary>A key press or release.</summary>
    public const string InputKey = "input.key";
    /// <summary>Text typed into a window, including composition.</summary>
    public const string InputText = "input.text";
    /// <summary>Turns the Windows input method on or off.</summary>
    public const string InputImeSet = "input.ime.set";
    /// <summary>Clipboard text copied on one side.</summary>
    public const string ClipboardTextSet = "clipboard.text.set";
    /// <summary>A clipboard image copied on one side.</summary>
    public const string ClipboardImageSet = "clipboard.image.set";
    /// <summary>Clipboard files copied on one side, by path in a shared folder.</summary>
    public const string ClipboardFilesSet = "clipboard.files.set";
    /// <summary>Confirms a command when the agent advertises operationAcks.</summary>
    public const string OperationAck = "operation.ack";
    /// <summary>Asks Windows for permission to read notifications.</summary>
    public const string NotificationListenerRequest = "notification.listener.request";
    /// <summary>The notification listener's access state.</summary>
    public const string NotificationListenerResponse = "notification.listener.response";
    /// <summary>A Windows notification to show on the Mac.</summary>
    public const string NotificationReceived = "notification.received";
    /// <summary>Prepares the shared folder in Windows.</summary>
    public const string SharedFolderRequest = "shared.folder.request";
    /// <summary>The shared folder's state.</summary>
    public const string SharedFolderResponse = "shared.folder.response";
    /// <summary>Sets the Windows clock from the Mac's.</summary>
    public const string TimeSyncRequest = "time.sync.request";
    /// <summary>Repairs Windows time synchronization.</summary>
    public const string TimeSyncRepairRequest = "time.sync.repair.request";
    /// <summary>The result of the time sync repair.</summary>
    public const string TimeSyncRepairResponse = "time.sync.repair.response";
    /// <summary>The Windows clock after the sync.</summary>
    public const string TimeSyncResponse = "time.sync.response";
    /// <summary>Sets Windows light or dark mode and accent color.</summary>
    public const string AppearanceSetRequest = "appearance.set.request";
    /// <summary>The appearance after the change.</summary>
    public const string AppearanceSetResponse = "appearance.set.response";
    /// <summary>Turns Windows visual effects down or back.</summary>
    public const string VisualEffectsSetRequest = "visual.effects.set.request";
    /// <summary>The visual effects after the change.</summary>
    public const string VisualEffectsSetResponse = "visual.effects.set.response";
    /// <summary>Installs the Veil Tools update from the tools media.</summary>
    public const string ToolsUpdateRequest = "tools.update.request";
    /// <summary>Installs the GPU driver from the tools media.</summary>
    public const string GpuDriverInstallRequest = "gpu.driver.install.request";
    /// <summary>Whether the driver install began.</summary>
    public const string GpuDriverInstallResponse = "gpu.driver.install.response";
    /// <summary>Whether the update began.</summary>
    public const string ToolsUpdateResponse = "tools.update.response";
    /// <summary>Maps a Mac folder shared over WebDAV to a drive letter.</summary>
    public const string HostFolderMountRequest = "host.folder.mount.request";
    /// <summary>The mapped drive.</summary>
    public const string HostFolderMountResponse = "host.folder.mount.response";
    /// <summary>Removes a mapped Mac folder.</summary>
    public const string HostFolderUnmountRequest = "host.folder.unmount.request";
    /// <summary>Whether the drive was removed.</summary>
    public const string HostFolderUnmountResponse = "host.folder.unmount.response";
    /// <summary>A request or message failed; carries a code and message.</summary>
    public const string Error = "error";

    public static readonly IReadOnlyList<string> All =
    [
        AgentHealthRequest,
        AgentHealthResponse,
        AuthProof,
        AppListRequest,
        AppListResponse,
        AppLaunchRequest,
        AppLaunchResponse,
        FileOpenRequest,
        SharedFileOpenRequest,
        FileOpenResponse,
        WindowCreated,
        WindowListRequest,
        WindowListResponse,
        WindowUpdated,
        WindowClosed,
        WindowFrame,
        WindowFrameUnchanged,
        WindowFrameSubscribe,
        WindowFrameUnsubscribe,
        WindowFocusRequest,
        WindowFocusResponse,
        WindowCloseRequest,
        WindowCloseResponse,
        WindowResizeRequest,
        WindowResizeResponse,
        DisplayResizeRequest,
        DisplayResizeResponse,
        DisplayScaleRequest,
        DisplayScaleResponse,
        SystemShutdownRequest,
        FrameCaptureStrategySet,
        SystemShutdownResponse,
        WindowLayout,
        CursorShape,
        WindowCropSet,
        WindowMoveRequest,
        InputMouse,
        InputKey,
        InputText,
        InputImeSet,
        ClipboardTextSet,
        ClipboardImageSet,
        ClipboardFilesSet,
        OperationAck,
        NotificationListenerRequest,
        NotificationListenerResponse,
        NotificationReceived,
        SharedFolderRequest,
        SharedFolderResponse,
        TimeSyncRequest,
        TimeSyncRepairRequest,
        TimeSyncRepairResponse,
        TimeSyncResponse,
        AppearanceSetRequest,
        AppearanceSetResponse,
        VisualEffectsSetRequest,
        VisualEffectsSetResponse,
        ToolsUpdateRequest,
        GpuDriverInstallRequest,
        GpuDriverInstallResponse,
        ToolsUpdateResponse,
        HostFolderMountRequest,
        HostFolderMountResponse,
        HostFolderUnmountRequest,
        HostFolderUnmountResponse,
        Error,
    ];
}

/// <summary>The protocol versions this build speaks.</summary>
public static class ProtocolVersions
{
    /// <summary>The version this build sends.</summary>
    public const int Current = 1;

    /// <summary>The oldest version this build still understands.</summary>
    public const int Minimum = 1;

    /// <summary>
    /// Whether a peer that reports <paramref name="version"/> can be served. Each side turns away a peer older
    /// than its own minimum; the newer side of a pair speaks the older side's version.
    /// </summary>
    public static bool AcceptsPeer(int version) => version >= Minimum;
}
