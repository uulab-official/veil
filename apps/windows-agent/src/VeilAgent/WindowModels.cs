namespace Veil.Agent;

public sealed record WindowRect(int X, int Y, int Width, int Height);

public sealed record WindowsAppDescriptor(
    string Id,
    string Name,
    string Executable,
    string Publisher,
    string IconId,
    string[]? AlternateExecutables = null,
    TimeSpan? WindowDiscoveryTimeoutOverride = null,
    // Packaged inbox apps launch through an execution alias stub whose own icon is a generic window; the
    // AppUserModelID lets the icon come from the package instead.
    string? AppUserModelId = null,
    // Start menu entries (see StartMenuCatalog). A shortcut carries its own command-line arguments and start
    // folder, which launching only the target executable would lose.
    string? ShortcutArguments = null,
    string? WorkingDirectory = null,
    // Set for a packaged Start menu app: it is activated by AppUserModelID instead of started from an
    // executable, and its windows are matched by that id because they can belong to ApplicationFrameHost.exe.
    string? LaunchAumid = null,
    // The Start menu folder the entry sits in, relative to Programs, for grouping on the Mac.
    string? Folder = null
)
{
    /// <summary>
    /// How long <see cref="WindowsDesktop.LaunchAppAsync"/> polls for a top-level window before
    /// giving up. Packaged (MSIX/UWP) apps like Windows 11's Calculator can take noticeably longer
    /// to cold-activate their window than native Win32 apps, so this is overridable per app rather
    /// than a single global constant.
    /// </summary>
    public TimeSpan WindowDiscoveryTimeout => WindowDiscoveryTimeoutOverride ?? TimeSpan.FromSeconds(5);
}

public sealed record LaunchedWindow(
    string WindowId,
    nint Hwnd,
    int ProcessId,
    string Title,
    WindowRect Bounds,
    string State,
    bool Focused,
    // A window without a title bar, such as Paint's text formatting bar, a menu, or a tooltip. The host
    // shows it as a borderless overlay on its owner instead of as a Mac window of its own.
    bool IsPopup = false,
    // The window Windows says owns this one, when there is one.
    string? OwnerWindowId = null,
    // False for a window Windows does not let the user resize, such as a dialog or Character Map.
    bool Resizable = true
);

public sealed record WindowFrame(
    string WindowId,
    string FrameId,
    int Sequence,
    string Format,
    int Width,
    int Height,
    double Scale,
    string EncodedData
);

public sealed record WindowMouseInput(
    string WindowId,
    string Event,
    int X,
    int Y,
    IReadOnlyList<string> Modifiers,
    // Scroll amounts in wheel units, 120 per notch, positive up and right as Windows counts them. A scroll
    // with neither set is one notch up, the original behavior.
    int DeltaX = 0,
    int DeltaY = 0
);

/// <summary>
/// A cursor position in the 0...32767 absolute range QEMU's USB tablet reports on both axes.
/// </summary>
public sealed record GuestPointerPosition(int X, int Y)
{
    public const int MaximumAbsolute = 32_767;
}

public sealed record WindowKeyInput(
    string WindowId,
    string Event,
    string Key,
    int WindowsVirtualKey,
    IReadOnlyList<string> Modifiers
);

/// <summary>
/// Committed Unicode text for a tracked window.
/// </summary>
/// <remarks>
/// <see cref="WindowKeyInput"/> carries a Windows virtual key, which cannot express characters
/// outside the virtual key map -- every Hangul syllable, kana, and Han character. The macOS host owns
/// the IME and sends only finished text, so this record never carries in-progress composition.
/// </remarks>
/// <param name="ReplaceLength">
/// Characters to delete, one Backspace each, before typing <paramref name="Text"/>: the part of an open
/// host IME composition that changed (<c>input.text</c> with <c>replaceLength</c>).
/// </param>
public sealed record WindowTextInput(
    string WindowId,
    string Text,
    int ReplaceLength = 0
);

public sealed record WindowResizeInput(
    string WindowId,
    int Width,
    int Height
);

public sealed record DisplayResizeInput(int Width, int Height);

public sealed record DisplayResizeResult(int Width, int Height);

/// <summary>
/// Outcome of one capture tick: either a frame to send, or proof that nothing changed.
/// </summary>
/// <remarks>
/// The "unchanged" case is what lets the agent stop paying for a full-window PNG encode plus a base64
/// expansion several times a second on a window nobody is touching. The host distinguishes it from
/// broken capture through the <c>window.frame.unchanged</c> heartbeat, so backing off does not trip
/// stream recovery.
/// </remarks>
public sealed record WindowFrameCaptureResult(
    WindowFrame? Frame,
    int Sequence,
    WindowFrameTile? Tile = null
)
{
    public bool IsUnchanged => Frame is null && Tile is null;

    public static WindowFrameCaptureResult Changed(WindowFrame frame) =>
        new(frame, frame.Sequence);

    public static WindowFrameCaptureResult Changed(WindowFrame? frame, WindowFrameTile tile) =>
        new(frame, tile.Sequence, tile);

    public static WindowFrameCaptureResult Unchanged(int sequence) =>
        new(null, sequence);
}

/// <summary>
/// Region of a window surface, in guest pixels, with a top-left origin.
/// </summary>
public sealed record WindowFrameTileRect(
    int X,
    int Y,
    int Width,
    int Height
)
{
    public bool Covers(int surfaceWidth, int surfaceHeight) =>
        X == 0 && Y == 0 && Width == surfaceWidth && Height == surfaceHeight;
}

/// <summary>
/// One frame update: a key frame carrying the whole surface, or a tile carrying only the region that
/// changed since the previous capture.
/// </summary>
/// <remarks>
/// Sending only the changed region is the point. Typing one character in a 1920x1080 window used to
/// re-encode 2 million pixels to deliver a caret and a glyph.
///
/// A key frame's rectangle always covers the whole surface: the host has nothing to composite onto until
/// one arrives, so a partial key frame would leave undefined pixels with no way to detect it.
/// </remarks>
public sealed record WindowFrameTile(
    string WindowId,
    int Sequence,
    int SurfaceWidth,
    int SurfaceHeight,
    double Scale,
    bool IsKeyFrame,
    WindowFrameTileRect Rect,
    string EncodedData,
    // How the payload is encoded; see FrameChannelCodec.PngFormat and BgraDeflateFormat.
    byte PayloadFormat = FrameChannelCodec.PngFormat,
    // The payload as bytes, for tiles that only ever travel on the binary channel. When set, EncodedData
    // is empty: turning the bytes into base64 only for the codec to turn them back cost both ways.
    byte[]? Payload = null
);
