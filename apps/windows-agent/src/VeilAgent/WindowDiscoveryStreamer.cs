using System.Text.Json.Nodes;

namespace Veil.Agent;

/// <summary>
/// Periodically scans for windows belonging to already-launched apps that the launch flow didn't
/// see (a second document window, a Save-As dialog, a second instance of the same app), and
/// broadcasts <c>window.created</c> for each newly discovered one. Also prunes windows the host was
/// never told closed (the user closed them directly on the guest rather than through
/// <c>window.close.request</c>), broadcasting <c>window.closed</c> for each -- this also prevents a
/// stale tracked id from masking a genuinely new window if Win32 reuses its HWND. The host already
/// tracks mirrored windows by <c>windowId</c>, not <c>appId</c>, so no host-side change is needed to
/// display newly discovered windows.
/// </summary>
public sealed class WindowDiscoveryStreamer
{
    private readonly AgentSession session;
    private readonly IWindowsDesktop desktop;
    private readonly TimeSpan interval;
    private readonly Func<CancellationToken, Task>? windowChanged;
    private readonly TimeSpan minimumWakeInterval;

    /// <summary>
    /// The shortest time between two scans that a window change started. A new window shows within this
    /// rather than within <c>interval</c>, and a drag that raises a change per frame scans at most this often.
    /// </summary>
    public static readonly TimeSpan DefaultMinimumWakeInterval = TimeSpan.FromMilliseconds(250);

    /// <param name="interval">How often to scan when no window change wakes the scan sooner.</param>
    /// <param name="windowChanged">Completes at the next window change, such as <see cref="WindowChangeSignal.WaitAsync"/>.</param>
    public WindowDiscoveryStreamer(
        AgentSession session,
        IWindowsDesktop desktop,
        TimeSpan? interval = null,
        Func<CancellationToken, Task>? windowChanged = null,
        TimeSpan? minimumWakeInterval = null)
    {
        this.session = session;
        this.desktop = desktop;
        this.interval = interval ?? TimeSpan.FromSeconds(2);
        this.windowChanged = windowChanged;
        this.minimumWakeInterval = minimumWakeInterval ?? DefaultMinimumWakeInterval;
    }

    public async Task StreamAsync(
        Func<JsonObject, CancellationToken, Task> onEvent,
        CancellationToken cancellationToken
    )
    {
        var sinceScan = System.Diagnostics.Stopwatch.StartNew();
        while (true)
        {
            await WaitForNextScanAsync(sinceScan.Elapsed, cancellationToken);
            await PruneClosedWindowsAsync(onEvent, cancellationToken);
            await DiscoverDesktopWindowsAsync(onEvent, cancellationToken);
            await DiscoverNewWindowsAsync(onEvent, cancellationToken);
            sinceScan.Restart();
        }
    }

    /// <summary>
    /// Waits for <c>interval</c>, or for a window change, which Windows raises as a window shows or hides.
    /// A window opening or closing used to wait for the next two-second scan before the Mac saw it.
    /// </summary>
    private async Task WaitForNextScanAsync(TimeSpan sinceScan, CancellationToken cancellationToken)
    {
        if (windowChanged is null)
        {
            await Task.Delay(interval, cancellationToken);
            return;
        }

        using var wait = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        var timer = Task.Delay(interval, wait.Token);
        var change = windowChanged(wait.Token);
        var first = await Task.WhenAny(timer, change);
        wait.Cancel();
        cancellationToken.ThrowIfCancellationRequested();
        if (first == change)
        {
            var remaining = minimumWakeInterval - sinceScan;
            if (remaining > TimeSpan.Zero)
            {
                await Task.Delay(remaining, cancellationToken);
            }
        }
        // Observed so a cancelled loser does not surface as an unobserved task exception.
        _ = timer.ContinueWith(static task => _ = task.Exception, TaskScheduler.Default);
        _ = change.ContinueWith(static task => _ = task.Exception, TaskScheduler.Default);
    }

    private async Task PruneClosedWindowsAsync(
        Func<JsonObject, CancellationToken, Task> onEvent,
        CancellationToken cancellationToken
    )
    {
        var trackedApps = SnapshotTrackedApps();
        foreach (var (_, knownWindowIds) in trackedApps)
        {
            foreach (var windowId in knownWindowIds)
            {
                bool stillOpen;
                try
                {
                    stillOpen = desktop.IsWindowStillOpen(windowId);
                }
                catch (Exception error) when (error is not OperationCanceledException)
                {
                    // A transient per-window check failure must not permanently kill discovery for
                    // the rest of the agent's process lifetime, matching the fallback pattern used
                    // throughout this streamer and ClipboardTextStreamer/WindowFrameStreamer.
                    Console.Error.WriteLine(
                        $"WindowDiscoveryStreamer: transient open-check failure for {windowId}. {error.GetType().Name}: {error.Message}"
                    );
                    continue;
                }

                if (stillOpen)
                {
                    continue;
                }

                var closedEvent = session.TryUntrackClosedWindow(windowId);
                if (closedEvent is not null)
                {
                    await onEvent(closedEvent, cancellationToken);
                }
            }
        }
    }

    /// <summary>
    /// Finds app windows of apps with no tracked window yet: an app opened from inside Windows or by another
    /// app, or one that was already open when the agent started. Once one window of an app is tracked,
    /// <see cref="DiscoverNewWindowsAsync"/> finds its dialogs and popups.
    /// </summary>
    private async Task DiscoverDesktopWindowsAsync(
        Func<JsonObject, CancellationToken, Task> onEvent,
        CancellationToken cancellationToken
    )
    {
        // A launch reports its own window. Announcing it from here first would show it twice.
        if (session.IsLaunching)
        {
            return;
        }

        try
        {
            foreach (var found in desktop.DiscoverAppWindows(session.SnapshotTrackedWindowIds()))
            {
                if (session.IsLaunching)
                {
                    return;
                }

                var app = await session.AppForDiscoveredWindowAsync(found, cancellationToken);
                var createdEvent = session.TryTrackDiscoveredWindow(app, found.Window);
                if (createdEvent is not null)
                {
                    await onEvent(createdEvent, cancellationToken);
                }
            }
        }
        catch (Exception error) when (error is not OperationCanceledException)
        {
            Console.Error.WriteLine(
                $"WindowDiscoveryStreamer: transient desktop discovery failure. {error.GetType().Name}: {error.Message}"
            );
        }
    }

    private async Task DiscoverNewWindowsAsync(
        Func<JsonObject, CancellationToken, Task> onEvent,
        CancellationToken cancellationToken
    )
    {
        var trackedApps = SnapshotTrackedApps();
        foreach (var (app, knownWindowIds) in trackedApps)
        {
            IReadOnlyList<LaunchedWindow> discovered;
            try
            {
                discovered = desktop.DiscoverAdditionalWindows(app, knownWindowIds);
            }
            catch (Exception error) when (error is not OperationCanceledException)
            {
                // A transient EnumWindows/process-inspection failure must not permanently kill
                // discovery for the rest of the agent's process lifetime -- matches the fallback
                // pattern ClipboardTextStreamer and WindowFrameStreamer already use for their own
                // per-tick failures.
                Console.Error.WriteLine(
                    $"WindowDiscoveryStreamer: transient discovery failure for {app.Id}. {error.GetType().Name}: {error.Message}"
                );
                continue;
            }

            foreach (var window in discovered)
            {
                var createdEvent = session.TryTrackDiscoveredWindow(app, window);
                if (createdEvent is not null)
                {
                    await onEvent(createdEvent, cancellationToken);
                }
            }
        }
    }

    private IReadOnlyList<(WindowsAppDescriptor App, IReadOnlySet<string> KnownWindowIds)> SnapshotTrackedApps()
    {
        try
        {
            return session.SnapshotTrackedAppsForDiscovery();
        }
        catch (Exception error) when (error is not OperationCanceledException)
        {
            Console.Error.WriteLine(
                $"WindowDiscoveryStreamer: failed to snapshot tracked apps. {error.GetType().Name}: {error.Message}"
            );
            return Array.Empty<(WindowsAppDescriptor, IReadOnlySet<string>)>();
        }
    }
}
