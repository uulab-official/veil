using System.Runtime.InteropServices;
using System.Text.Json.Nodes;

namespace Veil.Agent;

/// <summary>
/// Tells the host which standard pointer Windows shows, so the Mac pointer can take the same shape over a
/// mirrored window (<c>cursor.shape</c>).
/// </summary>
/// <remarks>
/// The Windows pointer is hidden while a host is connected (<see cref="GuestCursorVisibility"/>), and the
/// Mac pointer stayed an arrow everywhere: over text it was not an I-beam, over a window edge it did not
/// show the resize arrows, and over a link it was not a hand. The pointer Windows would draw is read with
/// <c>GetCursorInfo</c> and compared with the shared system cursors <c>LoadCursor</c> returns, which are the
/// handles an app gets when it asks for a standard cursor:
/// <see href="https://learn.microsoft.com/windows/win32/api/winuser/nf-winuser-getcursorinfo"/>,
/// <see href="https://learn.microsoft.com/windows/win32/api/winuser/nf-winuser-loadcursorw"/>.
/// An app's own cursor, such as Paint's brush, is reported as <c>other</c>, and the host shows an arrow.
///
/// Whether the pointer is showing is not reported: hiding it for the host may clear that flag too, and
/// the Mac pointer must not disappear with it.
/// </remarks>
public sealed class CursorShapeStreamer
{
    /// How often the pointer is read. A shape change shows within this on the Mac.
    public static readonly TimeSpan DefaultInterval = TimeSpan.FromMilliseconds(33);

    public static readonly IReadOnlyList<string> Shapes =
    [
        "arrow", "ibeam", "wait", "appStarting", "crosshair", "hand", "resizeNS", "resizeEW",
        "resizeNWSE", "resizeNESW", "resizeAll", "notAllowed", "help", "upArrow", "other"
    ];

    private readonly Func<nint?> readCursor;
    private readonly Func<nint, string> classify;
    private readonly Func<TimeSpan, CancellationToken, Task> delay;
    private readonly TimeSpan interval;
    private readonly object gate = new();
    private string? current;

    public CursorShapeStreamer(
        Func<nint?>? readCursor = null,
        Func<nint, string>? classify = null,
        Func<TimeSpan, CancellationToken, Task>? delay = null,
        TimeSpan? interval = null)
    {
        this.readCursor = readCursor ?? CurrentCursorHandle;
        this.classify = classify ?? SystemCursors.Classify;
        this.delay = delay ?? Task.Delay;
        this.interval = interval ?? DefaultInterval;
    }

    /// <summary>The last shape sent, for a host that connects later.</summary>
    public JsonObject? CurrentEvent()
    {
        lock (gate)
        {
            return current is null ? null : Event(current);
        }
    }

    public async Task StreamAsync(Func<JsonObject, CancellationToken, Task> onEvent, CancellationToken cancellationToken)
    {
        while (true)
        {
            cancellationToken.ThrowIfCancellationRequested();
            string? changed = null;
            try
            {
                if (readCursor() is { } handle && handle != 0)
                {
                    var shape = classify(handle);
                    lock (gate)
                    {
                        if (shape != current)
                        {
                            current = shape;
                            changed = shape;
                        }
                    }
                }
            }
            catch (Exception error) when (error is not OperationCanceledException)
            {
                // A failed read only costs this sample, as in the other streamers.
                Console.Error.WriteLine($"CursorShapeStreamer: read failed. {error.GetType().Name}: {error.Message}");
            }

            if (changed is not null)
            {
                await onEvent(Event(changed), cancellationToken);
            }
            await delay(interval, cancellationToken);
        }
    }

    public static JsonObject Event(string shape) => new()
    {
        ["type"] = MessageTypes.CursorShape,
        ["shape"] = shape
    };

    private static nint? CurrentCursorHandle()
    {
        if (!OperatingSystem.IsWindows())
        {
            return null;
        }
        var info = new CursorInfo { Size = (uint)Marshal.SizeOf<CursorInfo>() };
        return GetCursorInfo(ref info) ? info.Cursor : null;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct CursorInfo
    {
        public uint Size;
        public uint Flags;
        public nint Cursor;
        public int X;
        public int Y;
    }

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetCursorInfo(ref CursorInfo info);
}

/// <summary>The shared system cursors, by handle.</summary>
public static class SystemCursors
{
    /// <summary>The <c>IDC_</c> resource ids and the shape each one is.</summary>
    public static readonly IReadOnlyDictionary<int, string> ShapesByResourceId = new Dictionary<int, string>
    {
        [32512] = "arrow",       // IDC_ARROW
        [32513] = "ibeam",       // IDC_IBEAM
        [32514] = "wait",        // IDC_WAIT
        [32515] = "crosshair",   // IDC_CROSS
        [32516] = "upArrow",     // IDC_UPARROW
        [32642] = "resizeNWSE",  // IDC_SIZENWSE
        [32643] = "resizeNESW",  // IDC_SIZENESW
        [32644] = "resizeEW",    // IDC_SIZEWE
        [32645] = "resizeNS",    // IDC_SIZENS
        [32646] = "resizeAll",   // IDC_SIZEALL
        [32648] = "notAllowed",  // IDC_NO
        [32649] = "hand",        // IDC_HAND
        [32650] = "appStarting", // IDC_APPSTARTING
        [32651] = "help"         // IDC_HELP
    };

    private static readonly Lazy<IReadOnlyDictionary<nint, string>> ByHandle = new(() =>
        Build(id => OperatingSystem.IsWindows() ? LoadCursorW(0, id) : 0));

    public static string Classify(nint handle) => Classify(handle, ByHandle.Value);

    public static string Classify(nint handle, IReadOnlyDictionary<nint, string> byHandle) =>
        byHandle.TryGetValue(handle, out var shape) ? shape : "other";

    /// <summary>Loads each system cursor; one that does not load is left out.</summary>
    public static IReadOnlyDictionary<nint, string> Build(Func<int, nint> load)
    {
        var map = new Dictionary<nint, string>();
        foreach (var (id, shape) in ShapesByResourceId)
        {
            var handle = load(id);
            if (handle != 0)
            {
                map.TryAdd(handle, shape);
            }
        }
        return map;
    }

    [DllImport("user32.dll", EntryPoint = "LoadCursorW")]
    private static extern nint LoadCursorW(nint instance, nint cursorName);
}
