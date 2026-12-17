using Veil.Agent;

ProcessDpiAwareness.EnablePerMonitorV2();

var endpoint = AgentEndpoint.FromEnvironment();
using var instanceGuard = SingleInstanceGuard.TryAcquire(endpoint);
if (!instanceGuard.HasOwnership)
{
    Console.WriteLine($"Veil Windows Agent is already running for {endpoint.WebSocketUrl} ({instanceGuard.MutexName}).");
    return;
}

var desktop = new WindowsDesktop();
var capture = new GdiWindowFrameCapture();
var streamer = new WindowFrameStreamer(capture, keepAwake: DisplayKeepAwake.CreateForWindows());
var clipboardStreamer = new ClipboardTextStreamer(
    desktop,
    fileExport: new ClipboardFileExport(SharedFolderProbe.DefaultGuestDirectoryPath)
);
var packageIdentityProbe = new WindowsPackageIdentityProbe();
// Discovery takes seconds; starting it now means the host's first app.list usually finds the Start menu ready.
var startMenu = new StartMenuCatalog();
_ = startMenu.StartRefresh();
var session = new AgentSession(desktop, capture, packageIdentityProbe, startMenu: startMenu);
session.WindowActivity = streamer.Wake;
// Wakes the layout scan when Windows moves a window by itself, and window discovery when one shows or
// hides; see WindowChangeSignal.
using var windowChanges = WindowChangeSignal.Start();
var windowDiscoveryStreamer = new WindowDiscoveryStreamer(session, desktop, windowChanged: windowChanges.WaitAsync);
var notificationStreamer = new WindowsNotificationStreamer(WindowsNotificationListenerFactory.Create(packageIdentityProbe));
var windowLayoutStreamer = new WindowLayoutStreamer(session, changes: windowChanges);
var cursorShapeStreamer = new CursorShapeStreamer();
var server = new WebSocketAgentServer(endpoint, session, streamer, clipboardStreamer, windowDiscoveryStreamer, notificationStreamer, windowLayoutStreamer, cursorShapeStreamer);

Console.WriteLine($"Veil Windows Agent listening on {endpoint.WebSocketUrl}");
await server.RunAsync();
