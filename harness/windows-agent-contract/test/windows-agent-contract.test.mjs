import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { resolve } from "node:path";
import test from "node:test";

import {
  MessageType,
  validateNotepadAcceptance,
  validateWindowFrame
} from "../../../packages/protocol/src/messages.mjs";

const repoRoot = resolve(import.meta.dirname, "../../..");
const agentRoot = resolve(repoRoot, "apps/windows-agent");

test("windows agent is scaffolded as a .NET 8 project", async () => {
  const project = await readFile(resolve(agentRoot, "src/VeilAgent/VeilAgent.csproj"), "utf8");

  assert.match(project, /<TargetFramework>net8\.0-windows10\.0\.19041\.0<\/TargetFramework>/);
  assert.match(project, /<EnableWindowsTargeting>true<\/EnableWindowsTargeting>/);
  assert.doesNotMatch(project, /<UseWindowsForms>true<\/UseWindowsForms>/);
  assert.match(project, /<RootNamespace>Veil\.Agent<\/RootNamespace>/);
});

test("windows agent enforces one process per forwarded port", async () => {
  const program = await readFile(resolve(agentRoot, "src/VeilAgent/Program.cs"), "utf8");
  const guard = await readFile(resolve(agentRoot, "src/VeilAgent/SingleInstanceGuard.cs"), "utf8");

  assert.match(program, /SingleInstanceGuard\.TryAcquire\(endpoint\)/);
  assert.match(program, /if\s*\(!instanceGuard\.HasOwnership\)/);
  assert.match(program, /already running for/);
  assert.match(guard, /new Mutex\(initiallyOwned:\s*false,\s*name:\s*mutexName\)/);
  assert.match(guard, /Local\\VeilAgent-\{endpoint\.Port\}/);
  assert.match(guard, /mutex\.WaitOne\(TimeSpan\.Zero\)/);
  assert.match(guard, /AbandonedMutexException/);
  assert.match(guard, /ReleaseMutex\(\)/);
});

test("windows agent is wired to real HWND capture by default", async () => {
  const program = await readFile(resolve(agentRoot, "src/VeilAgent/Program.cs"), "utf8");
  const capture = await readFile(resolve(agentRoot, "src/VeilAgent/GdiWindowFrameCapture.cs"), "utf8");

  assert.match(program, /new GdiWindowFrameCapture\(\)/);
  assert.match(program, /new WindowFrameStreamer\(/);
  assert.doesNotMatch(program, /new BootstrapPngFrameCapture\(\)/);
  assert.match(capture, /Task\.Run/);
  assert.match(capture, /PrintWindow/);
  // Window rectangles come from WindowGeometry: the visible frame inside GetWindowRect's invisible borders.
  const geometry = await readFile(resolve(agentRoot, "src/VeilAgent/WindowGeometry.cs"), "utf8");
  assert.match(capture, /WindowGeometry\.Read/);
  assert.match(geometry, /GetWindowRect/);
  assert.match(geometry, /DWMWA_EXTENDED_FRAME_BOUNDS/);
  assert.match(capture, /ImageFormat\.Png/);
});

test("windows agent streams continuing window frames after launch", async () => {
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");
  const server = await readFile(resolve(agentRoot, "src/VeilAgent/WebSocketAgentServer.cs"), "utf8");
  const streamer = await readFile(resolve(agentRoot, "src/VeilAgent/WindowFrameStreamer.cs"), "utf8");
  const captureInterface = await readFile(resolve(agentRoot, "src/VeilAgent/IWindowFrameCapture.cs"), "utf8");

  assert.match(captureInterface, /CaptureFrameAsync\([^)]*int sequence/);
  assert.match(session, /StreamWindow:\s*launched/);
  assert.match(session, /NextFrameSequence:\s*frame is null \? 1 : 2/);
  assert.match(session, /CaptureInitialFrameOrNilAsync/);
  assert.doesNotMatch(session, /BootstrapPngFrameCapture/);
  assert.match(session, /WaitAsync\(InitialFrameCaptureTimeout/);
  assert.match(session, /SerializeFrame\(WindowFrame frame\)/);
  assert.match(server, /StartFrameStream/);
  assert.match(server, /WindowFrameStreamer/);
  assert.match(server, /SerializeFrame\(result\.Frame\)/);
  assert.match(streamer, /PeriodicTimer/);
  assert.match(streamer, /firstSequence/);
  assert.match(streamer, /TryCaptureFrameAsync/);
  assert.match(streamer, /WaitAsync\(CaptureTimeout/);
  assert.doesNotMatch(streamer, /BootstrapPngFrameCapture/);
});

test("windows agent restores existing guest windows without creating duplicate Mac mirrors", async () => {
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");

  assert.match(session, /reuseExistingWindow/);
  assert.match(session, /DiscoverAdditionalWindows\(app, new HashSet<string>\(\)\)/);
  assert.match(session, /TrackWindows\(app, existingWindows\)/);
  // The app's own window stands for it, never a popup above it in z-order.
  assert.match(session, /PrimaryWindow\(existingWindows\)/);
  assert.match(session, /FirstOrDefault\(window => !window\.IsPopup && window\.Focused\)/);
});

test("windows agent listens without HttpListener URL ACL requirements", async () => {
  const endpoint = await readFile(resolve(agentRoot, "src/VeilAgent/AgentEndpoint.cs"), "utf8");
  const server = await readFile(resolve(agentRoot, "src/VeilAgent/WebSocketAgentServer.cs"), "utf8");

  assert.match(endpoint, /VEIL_AGENT_HOST"\)\s*\?\?\s*"0\.0\.0\.0"/);
  assert.match(endpoint, /IPAddress\.Any/);
  assert.match(server, /TcpListener\(endpoint\.ListenAddress,\s*endpoint\.Port\)/);
  assert.match(server, /AcceptTcpClientAsync\(cancellationToken\)/);
  assert.match(server, /IsTransientAcceptSocketError/);
  assert.match(server, /SocketError\.ConnectionReset/);
  assert.match(server, /Sec-WebSocket-Accept/);
  assert.match(server, /WebSocket\.CreateFromStream/);
  assert.doesNotMatch(server, /HttpListener/);
});

test("windows agent supports host controlled frame stream subscribe and unsubscribe", async () => {
  const messageTypes = await readFile(resolve(agentRoot, "src/VeilAgent/MessageTypes.g.cs"), "utf8");
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");
  const server = await readFile(resolve(agentRoot, "src/VeilAgent/WebSocketAgentServer.cs"), "utf8");

  assert.match(messageTypes, /WindowFrameSubscribe\s*=\s*"window\.frame\.subscribe"/);
  assert.match(messageTypes, /WindowFrameUnsubscribe\s*=\s*"window\.frame\.unsubscribe"/);
  assert.match(session, /HandleWindowFrameSubscribeAsync/);
  assert.match(session, /HandleWindowFrameUnsubscribeAsync/);
  assert.match(session, /trackedWindowsById/);
  assert.match(server, /StopFrameStream/);
  assert.match(server, /StopStreamWindowId/);
});

test("windows agent marks popups and their owners on window.created", async () => {
  const desktop = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsDesktop.cs"), "utf8");
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");

  // Owned and without a title bar: the host shows these as overlays on their owner.
  assert.match(desktop, /GW_OWNER/);
  assert.match(desktop, /WS_CAPTION/);
  assert.match(session, /message\["popup"\] = true/);
  assert.match(session, /message\["ownerWindowId"\]/);
});

test("windows agent accepts host window close requests", async () => {
  const messageTypes = await readFile(resolve(agentRoot, "src/VeilAgent/MessageTypes.g.cs"), "utf8");
  const desktopInterface = await readFile(resolve(agentRoot, "src/VeilAgent/IWindowsDesktop.cs"), "utf8");
  const desktop = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsDesktop.cs"), "utf8");
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");

  assert.match(messageTypes, /WindowCloseRequest\s*=\s*"window\.close\.request"/);
  assert.match(messageTypes, /WindowCloseResponse\s*=\s*"window\.close\.response"/);
  assert.match(desktopInterface, /CloseWindowAsync\(string windowId,\s*CancellationToken cancellationToken\)/);
  assert.match(desktop, /WM_CLOSE/);
  assert.match(desktop, /PostMessage/);
  assert.match(session, /MessageTypes\.WindowCloseRequest/);
  assert.match(session, /HandleWindowCloseAsync/);
  assert.match(session, /TryGetTrackedWindow\(windowId,\s*out _\)/);
  assert.match(session, /MessageTypes\.WindowCloseResponse/);
});

test("windows agent accepts host window focus requests", async () => {
  const messageTypes = await readFile(resolve(agentRoot, "src/VeilAgent/MessageTypes.g.cs"), "utf8");
  const desktopInterface = await readFile(resolve(agentRoot, "src/VeilAgent/IWindowsDesktop.cs"), "utf8");
  const desktop = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsDesktop.cs"), "utf8");
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");

  assert.match(messageTypes, /WindowFocusRequest\s*=\s*"window\.focus\.request"/);
  assert.match(messageTypes, /WindowFocusResponse\s*=\s*"window\.focus\.response"/);
  assert.match(desktopInterface, /FocusWindowAsync\(string windowId,\s*CancellationToken cancellationToken\)/);
  assert.match(desktop, /FocusWindowAsync/);
  assert.match(desktop, /EnsureWindowReadyForInput\(hwnd\)/);
  assert.match(session, /MessageTypes\.WindowFocusRequest/);
  assert.match(session, /HandleWindowFocusAsync/);
  assert.match(session, /TryGetTrackedWindow\(windowId,\s*out _\)/);
  assert.match(session, /MessageTypes\.WindowFocusResponse/);
});

test("windows agent propagates mirrored window resize to the real HWND", async () => {
  const messageTypes = await readFile(resolve(agentRoot, "src/VeilAgent/MessageTypes.g.cs"), "utf8");
  const desktopInterface = await readFile(resolve(agentRoot, "src/VeilAgent/IWindowsDesktop.cs"), "utf8");
  const desktop = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsDesktop.cs"), "utf8");
  const models = await readFile(resolve(agentRoot, "src/VeilAgent/WindowModels.cs"), "utf8");
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");

  assert.match(messageTypes, /WindowResizeRequest\s*=\s*"window\.resize\.request"/);
  assert.match(messageTypes, /WindowResizeResponse\s*=\s*"window\.resize\.response"/);
  assert.match(models, /WindowResizeInput/);
  assert.match(desktopInterface, /ResizeWindowAsync\(WindowResizeInput input,/);
  assert.match(desktop, /SetWindowPos/);
  assert.match(desktop, /GetWindowScale/);
  assert.match(desktop, /SWP_NOACTIVATE/);
  assert.match(session, /MessageTypes\.WindowResizeRequest/);
  assert.match(session, /HandleWindowResizeAsync/);
  assert.match(session, /IsPlausibleResize/);
  assert.match(session, /MessageTypes\.WindowResizeResponse/);
});

test("windows agent accepts host mouse input events", async () => {
  const messageTypes = await readFile(resolve(agentRoot, "src/VeilAgent/MessageTypes.g.cs"), "utf8");
  const desktopInterface = await readFile(resolve(agentRoot, "src/VeilAgent/IWindowsDesktop.cs"), "utf8");
  const desktop = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsDesktop.cs"), "utf8");
  const models = await readFile(resolve(agentRoot, "src/VeilAgent/WindowModels.cs"), "utf8");
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");

  assert.match(messageTypes, /InputMouse\s*=\s*"input\.mouse"/);
  assert.match(models, /WindowMouseInput/);
  assert.match(desktopInterface, /SendMouseInputAsync\(WindowMouseInput input,\s*CancellationToken cancellationToken\)/);
  const injector = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsInputInjector.cs"), "utf8");
  // Real input, not posted window messages: XAML apps such as Paint ignore posted mouse messages, and a
  // posted WM_MOUSEMOVE carries no button state, so drags could never work.
  assert.match(desktop, /WindowsInputInjector\.SendMouse/);
  assert.match(injector, /SendInput/);
  assert.match(injector, /MOUSEEVENTF_LEFTDOWN/);
  assert.match(injector, /MOUSEEVENTF_LEFTUP/);
  assert.match(injector, /MOUSEEVENTF_ABSOLUTE/);
  // The ack reports where the cursor went so the host can move QEMU's tablet there; otherwise the tablet
  // snaps the cursor back to its last absolute position between events.
  assert.match(desktop, /LastInjectedPointer/);
  assert.match(session, /ack\["pointer"\]/);
  assert.match(session, /MessageTypes\.InputMouse/);
  assert.match(session, /HandleMouseInputAsync/);
  assert.match(session, /window_not_tracked/);
  assert.match(session, /\["input"\]\s*=\s*true/);
});

test("windows agent accepts host key input events", async () => {
  const messageTypes = await readFile(resolve(agentRoot, "src/VeilAgent/MessageTypes.g.cs"), "utf8");
  const desktopInterface = await readFile(resolve(agentRoot, "src/VeilAgent/IWindowsDesktop.cs"), "utf8");
  const desktop = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsDesktop.cs"), "utf8");
  const models = await readFile(resolve(agentRoot, "src/VeilAgent/WindowModels.cs"), "utf8");
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");

  assert.match(messageTypes, /InputKey\s*=\s*"input\.key"/);
  assert.match(models, /WindowKeyInput/);
  assert.match(desktopInterface, /SendKeyInputAsync\(WindowKeyInput input,\s*CancellationToken cancellationToken\)/);
  const injector = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsInputInjector.cs"), "utf8");
  assert.match(desktop, /WindowsInputInjector\.SendKey/);
  assert.match(injector, /SendInput/);
  assert.match(injector, /KEYEVENTF_KEYUP/);
  assert.match(injector, /VK_CONTROL/);
  assert.match(session, /MessageTypes\.InputKey/);
  assert.match(session, /HandleKeyInputAsync/);
  assert.match(session, /window_not_tracked/);
});

test("windows agent serves frames on a dedicated binary channel", async () => {
  const codec = await readFile(resolve(agentRoot, "src/VeilAgent/FrameChannelCodec.cs"), "utf8");
  const server = await readFile(resolve(agentRoot, "src/VeilAgent/WebSocketAgentServer.cs"), "utf8");
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");

  assert.match(codec, /"VFR2"/);
  assert.match(codec, /KeyFrameFlag/);
  // Network byte order on every field, or the host decodes garbage on a little-endian guest.
  assert.match(codec, /WriteUInt32BigEndian/);
  assert.match(codec, /WriteUInt16BigEndian/);
  // The payload must be decoded from base64 here; sending the base64 string would keep the 33% inflation
  // this channel exists to remove.
  assert.match(codec, /Convert\.FromBase64String/);

  // Routing by path is what keeps this additive for existing control connections.
  assert.match(server, /FrameChannelPath\s*=\s*"\/frames"/);
  assert.match(server, /IsFrameChannelPath/);
  assert.match(server, /frameChannelClients/);
  assert.match(server, /WebSocketMessageType\.Binary/);
  // A host that does not open the frame channel must keep receiving JSON frames.
  assert.match(server, /SerializeFrame\(result\.Frame\)/);

  assert.match(session, /\["binaryFrameChannel"\]\s*=\s*true/);
  assert.match(session, /\["windowResize"\]\s*=\s*true/);
});

test("windows agent sends only the region of a window that changed", async () => {
  const differ = await readFile(resolve(agentRoot, "src/VeilAgent/WindowFrameDiffer.cs"), "utf8");
  const capture = await readFile(resolve(agentRoot, "src/VeilAgent/GdiWindowFrameCapture.cs"), "utf8");
  const models = await readFile(resolve(agentRoot, "src/VeilAgent/WindowModels.cs"), "utf8");
  const server = await readFile(resolve(agentRoot, "src/VeilAgent/WebSocketAgentServer.cs"), "utf8");

  assert.match(differ, /ChangedRegion/);
  assert.match(differ, /ShouldPromoteToKeyFrame/);
  assert.match(models, /WindowFrameTileRect/);
  assert.match(models, /IsKeyFrame/);

  // Only the changed rectangle is encoded; that is the entire point of the slice.
  assert.match(capture, /EncodeRegion/);
  assert.match(capture, /bitmap\.Clone/);
  // A key frame reuses the full-surface encode rather than encoding the same pixels twice.
  assert.match(capture, /isKeyFrame/);

  // The full-surface encode must be skipped when no legacy JSON subscriber exists.
  assert.match(server, /needsFullFrame|!clients\.IsEmpty/);
  assert.match(server, /result\.Tile is not null/);
  assert.match(server, /result\.Frame is not null/);
});

test("windows agent skips redundant frame encodes and proves liveness instead", async () => {
  const messageTypes = await readFile(resolve(agentRoot, "src/VeilAgent/MessageTypes.g.cs"), "utf8");
  const captureInterface = await readFile(resolve(agentRoot, "src/VeilAgent/IWindowFrameCapture.cs"), "utf8");
  const capture = await readFile(resolve(agentRoot, "src/VeilAgent/GdiWindowFrameCapture.cs"), "utf8");
  const differ = await readFile(resolve(agentRoot, "src/VeilAgent/WindowFrameDiffer.cs"), "utf8");
  const models = await readFile(resolve(agentRoot, "src/VeilAgent/WindowModels.cs"), "utf8");
  const streamer = await readFile(resolve(agentRoot, "src/VeilAgent/WindowFrameStreamer.cs"), "utf8");
  const cadence = await readFile(resolve(agentRoot, "src/VeilAgent/WindowFrameStreamCadence.cs"), "utf8");
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");
  const server = await readFile(resolve(agentRoot, "src/VeilAgent/WebSocketAgentServer.cs"), "utf8");

  assert.match(messageTypes, /WindowFrameUnchanged\s*=\s*"window\.frame\.unchanged"/);
  assert.match(models, /WindowFrameCaptureResult/);
  assert.match(captureInterface, /CaptureFrameResultAsync/);
  assert.match(captureInterface, /ForgetWindow/);

  // The comparison has to happen on raw pixels, because the PNG encode is the cost being avoided.
  assert.match(capture, /LockBits/);
  assert.match(differ, /SequenceEqual/);
  assert.match(capture, /WindowFrameCaptureResult\.Unchanged/);

  // A retained full-window buffer per streamed window must be released, or a closed window leaks it for
  // the rest of the agent process's lifetime.
  assert.match(capture, /previousPixelsByWindowId\.Remove/);
  assert.match(server, /frameStreamer\.ForgetWindow/);

  assert.match(streamer, /onUnchanged/);
  assert.match(cadence, /IsIdle/);
  assert.match(session, /SerializeUnchangedFrame/);
  assert.match(server, /SerializeUnchangedFrame/);
});

test("windows agent accepts committed Unicode text input", async () => {
  const messageTypes = await readFile(resolve(agentRoot, "src/VeilAgent/MessageTypes.g.cs"), "utf8");
  const desktopInterface = await readFile(resolve(agentRoot, "src/VeilAgent/IWindowsDesktop.cs"), "utf8");
  const desktop = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsDesktop.cs"), "utf8");
  const models = await readFile(resolve(agentRoot, "src/VeilAgent/WindowModels.cs"), "utf8");
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");

  assert.match(messageTypes, /InputText\s*=\s*"input\.text"/);
  assert.match(models, /WindowTextInput/);
  assert.match(desktopInterface, /SendTextInputAsync\(WindowTextInput input,\s*CancellationToken cancellationToken\)/);

  // Unicode key events are what make non-virtual-key characters possible at all; a virtual key cannot
  // express a Hangul syllable.
  const injector = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsInputInjector.cs"), "utf8");
  assert.match(desktop, /WindowsInputInjector\.SendText/);
  assert.match(injector, /KEYEVENTF_UNICODE/);
  assert.match(desktop, /MaxTextInputUtf16Length/);
  assert.match(session, /MessageTypes\.InputText/);
  assert.match(session, /HandleTextInputAsync/);
  assert.match(session, /text_too_long/);
  assert.match(session, /input_text_failed/);
});

test("windows agent foregrounds the HWND before forwarding host input", async () => {
  const desktop = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsDesktop.cs"), "utf8");

  const injector = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsInputInjector.cs"), "utf8");

  assert.match(desktop, /EnsureWindowReadyForInput\(hwnd\)/);
  assert.match(desktop, /WindowsInputInjector\.PrepareTarget\(hwnd\)/);
  assert.match(injector, /SetForegroundWindow/);
  // Windows only lets the process that received the last input take the foreground.
  assert.match(injector, /AttachThreadInput/);
  // Restoring unconditionally used to un-maximize a maximized window on every click.
  assert.match(injector, /IsIconic\(hwnd\)/);
});

test("windows agent accepts host clipboard text updates", async () => {
  const messageTypes = await readFile(resolve(agentRoot, "src/VeilAgent/MessageTypes.g.cs"), "utf8");
  const desktopInterface = await readFile(resolve(agentRoot, "src/VeilAgent/IWindowsDesktop.cs"), "utf8");
  const desktop = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsDesktop.cs"), "utf8");
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");

  assert.match(messageTypes, /ClipboardTextSet\s*=\s*"clipboard\.text\.set"/);
  assert.match(desktopInterface, /SetClipboardTextAsync\(string text,\s*CancellationToken cancellationToken\)/);
  assert.match(desktop, /SetClipboardUnicodeText/);
  assert.match(desktop, /OpenClipboard/);
  assert.match(desktop, /SetClipboardData/);
  assert.match(session, /MessageTypes\.ClipboardTextSet/);
  assert.match(session, /HandleClipboardTextSetAsync/);
  assert.match(session, /\["clipboardText"\]\s*=\s*true/);
});

test("windows agent reports package identity from the Windows app model API", async () => {
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");
  const packageIdentityProbe = await readFile(resolve(agentRoot, "src/VeilAgent/PackageIdentityProbe.cs"), "utf8");
  const sparsePackageStatusProbe = await readFile(resolve(agentRoot, "src/VeilAgent/SparsePackageStatusProbe.cs"), "utf8");

  assert.match(session, /IPackageIdentityProbe/);
  assert.match(session, /ISparsePackageStatusProbe/);
  assert.match(session, /new WindowsPackageIdentityProbe\(\)/);
  assert.match(session, /new SparsePackageStatusProbe\(\)/);
  assert.match(session, /var hasPackageIdentity\s*=\s*packageIdentityProbe\.HasPackageIdentity/);
  assert.match(session, /\["packageIdentity"\]\s*=\s*hasPackageIdentity/);
  assert.match(session, /\["packageIdentityStatus"\]\s*=\s*sparsePackageStatus/);
  assert.doesNotMatch(session, /\["packageIdentity"\]\s*=\s*false/);
  assert.match(packageIdentityProbe, /GetCurrentPackageFullName/);
  assert.match(packageIdentityProbe, /AppModelErrorNoPackage\s*=\s*15700/);
  assert.match(packageIdentityProbe, /OperatingSystem\.IsWindows\(\)/);
  assert.match(sparsePackageStatusProbe, /sparse-package-status\.json/);
  assert.match(sparsePackageStatusProbe, /\["stage"\]/);
  assert.match(sparsePackageStatusProbe, /\["succeeded"\]/);
  assert.match(sparsePackageStatusProbe, /\["statusPath"\]/);
  assert.doesNotMatch(sparsePackageStatusProbe, /CertificatePassword/);
});

test("windows agent wires package-gated Windows notification listener", async () => {
  const project = await readFile(resolve(agentRoot, "src/VeilAgent/VeilAgent.csproj"), "utf8");
  const program = await readFile(resolve(agentRoot, "src/VeilAgent/Program.cs"), "utf8");
  const manifest = await readFile(resolve(agentRoot, "package/AppxManifest.xml"), "utf8");
  const listener = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsUserNotificationListener.cs"), "utf8");
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");
  const streamer = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsNotificationStreamer.cs"), "utf8");
  const models = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsNotificationModels.cs"), "utf8");

  assert.match(project, /net8\.0-windows10\.0\.19041\.0/);
  assert.match(program, /WindowsNotificationListenerFactory\.Create\(packageIdentityProbe\)/);
  assert.match(manifest, /uap3:Capability Name="userNotificationListener"/);
  assert.match(listener, /IWindowsNotificationAccessProbe/);
  assert.match(listener, /WindowsNotificationAccessProbe/);
  assert.match(listener, /UserNotificationListener\.Current/);
  assert.match(listener, /GetAccessStatus\(\)\s*!=\s*UserNotificationListenerAccessStatus\.Allowed/);
  assert.match(listener, /UserNotificationListener\.Current\.GetAccessStatus\(\)/);
  assert.match(listener, /RequestAccessAsync\(\)/);
  assert.match(listener, /GetNotificationsAsync\(NotificationKinds\.Toast\)/);
  assert.match(listener, /NotificationChanged/);
  assert.match(listener, /KnownNotificationBindings\.ToastGeneric/);
  assert.match(listener, /OperatingSystem\.IsWindows\(\)/);
  assert.match(listener, /packageIdentityProbe\.HasPackageIdentity/);
  assert.match(session, /IWindowsNotificationAccessProbe/);
  assert.match(session, /notificationAccessProbe\.ReadStatus\(hasPackageIdentity\)/);
  assert.match(session, /MessageTypes\.NotificationListenerRequest/);
  assert.match(session, /notificationAccessProbe\.RequestAccessAsync\(hasPackageIdentity,\s*cancellationToken\)/);
  assert.match(session, /MessageTypes\.NotificationListenerResponse/);
  assert.match(session, /\["notificationListener"\]/);
  assert.match(streamer, /TryAccept/);
  assert.match(models, /MessageTypes\.NotificationReceived/);
  assert.match(models, /NotificationReceived/);
  assert.match(session, /\["accepted"\]\s*=\s*status\["canListen"\]/);
  assert.match(await readFile(resolve(agentRoot, "src/VeilAgent/MessageTypes.g.cs"), "utf8"), /NotificationListenerRequest\s*=\s*"notification\.listener\.request"/);
  assert.match(await readFile(resolve(agentRoot, "src/VeilAgent/MessageTypes.g.cs"), "utf8"), /NotificationListenerResponse\s*=\s*"notification\.listener\.response"/);
});

test("windows agent broadcasts guest clipboard text changes without host echo loops", async () => {
  const program = await readFile(resolve(agentRoot, "src/VeilAgent/Program.cs"), "utf8");
  const server = await readFile(resolve(agentRoot, "src/VeilAgent/WebSocketAgentServer.cs"), "utf8");
  const desktopInterface = await readFile(resolve(agentRoot, "src/VeilAgent/IWindowsDesktop.cs"), "utf8");
  const desktop = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsDesktop.cs"), "utf8");

  assert.match(program, /new ClipboardTextStreamer\(/);
  assert.match(server, /ClipboardTextStreamer/);
  assert.match(server, /StartClipboardStream/);
  assert.match(desktopInterface, /GetClipboardTextAsync\(CancellationToken cancellationToken\)/);
  assert.match(desktop, /GetClipboardUnicodeText/);
  assert.match(desktop, /GetClipboardData/);
  assert.match(desktop, /lastHostClipboardText/);
  assert.match(desktop, /lastHostClipboardSequence/);
});

test("windows agent discovers additional windows for already-launched apps", async () => {
  const program = await readFile(resolve(agentRoot, "src/VeilAgent/Program.cs"), "utf8");
  const server = await readFile(resolve(agentRoot, "src/VeilAgent/WebSocketAgentServer.cs"), "utf8");
  const desktopInterface = await readFile(resolve(agentRoot, "src/VeilAgent/IWindowsDesktop.cs"), "utf8");
  const desktop = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsDesktop.cs"), "utf8");
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");
  const streamer = await readFile(resolve(agentRoot, "src/VeilAgent/WindowDiscoveryStreamer.cs"), "utf8");

  assert.match(program, /new WindowDiscoveryStreamer\(/);
  assert.match(server, /WindowDiscoveryStreamer/);
  assert.match(server, /StartWindowDiscoveryStream/);
  assert.match(
    desktopInterface,
    /DiscoverAdditionalWindows\(WindowsAppDescriptor app,\s*IReadOnlySet<string>\s*knownWindowIds\)/
  );
  assert.match(desktop, /DiscoverAdditionalWindows/);
  assert.match(desktopInterface, /IsWindowStillOpen\(string windowId\)/);
  assert.match(desktop, /IsWindowStillOpen/);
  assert.match(session, /SnapshotTrackedAppsForDiscovery/);
  assert.match(session, /TryTrackDiscoveredWindow/);
  assert.match(session, /TryUntrackClosedWindow/);
  assert.match(streamer, /WaitForNextScanAsync/);
  assert.match(program, /windowChanged: windowChanges.WaitAsync/);
  assert.match(streamer, /PruneClosedWindowsAsync/);
});

test("windows agent exposes an inbox app catalog for native-style Mac windows", async () => {
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");
  const desktopInterface = await readFile(resolve(agentRoot, "src/VeilAgent/IWindowsDesktop.cs"), "utf8");
  const desktop = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsDesktop.cs"), "utf8");
  const models = await readFile(resolve(agentRoot, "src/VeilAgent/WindowModels.cs"), "utf8");

  assert.match(models, /WindowsAppDescriptor/);
  assert.match(desktopInterface, /LaunchAppAsync\(WindowsAppDescriptor app,\s*CancellationToken cancellationToken\)/);
  assert.match(desktop, /LaunchAppAsync\(WindowsAppDescriptor app,\s*CancellationToken cancellationToken\)/);
  assert.match(session, /AppCatalog/);
  assert.match(session, /winapp_notepad/);
  assert.match(session, /winapp_calculator/);
  assert.match(session, /winapp_paint/);
  assert.match(session, /desktop\.LaunchAppAsync\(app,\s*cancellationToken\)/);
  assert.match(session, /app_launch_failed/);
  assert.match(session, /handler_failed/);
  assert.match(session, /WindowCreatedEvent\(app,\s*launched\)/);
  assert.match(desktop, /SnapshotAppWindowHandles\(app\)/);
  // Start menu apps also match packaged windows by AppUserModelID, so the per-window check takes the handle.
  assert.match(desktop, /DoesWindowMatchApp\(hwnd,\s*windowProcessId,\s*app\)/);
  assert.match(desktop, /DoesProcessMatchApp\(processId,\s*app\)/);
  assert.match(desktop, /\.Append\(app\.Executable\)/);
  assert.match(desktop, /\.Select\(Path\.GetFileNameWithoutExtension\)/);
  assert.match(desktop, /OrderBy\(candidate\s*=>\s*candidate\.IsPopup\)/);
  assert.match(desktop, /ThenByDescending\(candidate\s*=>\s*candidate\.IsNewWindow\)/);
  // The process id comes from Process.Start for shortcuts or from ActivateApplication for packaged apps.
  assert.match(desktop, /TryFindTopLevelWindow\(app,\s*launchedProcessId,\s*existingWindowHandles,\s*out var launched\)/);
  assert.match(desktop, /EnumWindows/);
  assert.match(desktop, /GetWindowThreadProcessId/);
  assert.match(desktop, /GetWindowText/);
  assert.match(desktop, /WindowGeometry\.Read/);
});

test("windows agent sample launch flow emits Notepad window and first frame", async () => {
  const transcript = JSON.parse(
    await readFile(resolve(agentRoot, "fixtures/notepad-launch-with-frame.json"), "utf8")
  );

  assert.equal(transcript.scenario, "notepad-launch-with-frame");
  assert.equal(transcript.messages.length, 3);

  const [launch, window, frame] = transcript.messages;
  assert.equal(launch.type, MessageType.AppLaunchResponse);
  assert.equal(window.type, MessageType.WindowCreated);
  assert.equal(frame.type, MessageType.WindowFrame);

  assert.deepEqual(validateNotepadAcceptance(launch, window), {
    appId: "winapp_notepad",
    processId: launch.processId,
    windowId: window.windowId,
    title: window.title
  });

  validateWindowFrame(frame);
  assert.equal(frame.windowId, window.windowId);
  assert.equal(frame.format, "png");
});

test("windows agent installs VirtIO drivers and keeps one display while ramfb is attached", async () => {
  const drivers = await readFile(resolve(agentRoot, "scripts/Install-VeilVirtIODrivers.ps1"), "utf8");
  const repair = await readFile(resolve(agentRoot, "scripts/Repair-VeilAgentConnectivity.ps1"), "utf8");
  const bootstrap = await readFile(resolve(agentRoot, "scripts/Bootstrap-VeilAgentFromMedia.ps1"), "utf8");
  const desktop = await readFile(resolve(agentRoot, "src/VeilAgent/WindowsDesktop.cs"), "utf8");
  const session = await readFile(resolve(agentRoot, "src/VeilAgent/AgentSession.cs"), "utf8");

  for (const folder of ["NetKVM", "viogpudo", "viorng", "Balloon", "vioserial"]) {
    assert.match(drivers, new RegExp(`"${folder}"`));
  }
  assert.match(drivers, /VolumeLabel -like "virtio-win\*"/);
  assert.match(drivers, /\\w11\\ARM64/);
  assert.match(drivers, /pnputil \/add-driver/);
  assert.match(drivers, /SetDisplayConfig/);
  assert.match(drivers, /\$SdcTopologyExternal = 0x8/);
  // Setup and repair must never stop on a driver problem.
  assert.match(drivers, /^exit 0$/m);
  assert.match(repair, /Install-VeilVirtIODrivers\.ps1/);
  assert.match(repair, /"viogpudo"[\s\S]+-SingleBootDisplay/);
  assert.match(bootstrap, /Install-VeilVirtIODrivers\.ps1[\s\S]+-DriverFolders @\(\) -SingleBootDisplay/);
  assert.match(desktop, /VirtioGpuDisplay\.TrySetCustomMode/);
  assert.match(desktop, /TryFindListedModeCovering/);
  assert.match(session, /\["virtioGpuDisplay"\] = VirtioGpuDisplay\.IsDriverInstalled\(\)/);
});

test("windows agent includes user-logon install and uninstall scripts", async () => {
  const install = await readFile(resolve(agentRoot, "scripts/Install-VeilAgent.ps1"), "utf8");
  const uninstall = await readFile(resolve(agentRoot, "scripts/Uninstall-VeilAgent.ps1"), "utf8");
  const start = await readFile(resolve(agentRoot, "scripts/Start-VeilAgent.ps1"), "utf8");
  const diagnostics = await readFile(resolve(agentRoot, "scripts/Collect-VeilAgentDiagnostics.ps1"), "utf8");
  const repair = await readFile(resolve(agentRoot, "scripts/Repair-VeilAgentConnectivity.ps1"), "utf8");
  const bootstrap = await readFile(resolve(agentRoot, "scripts/Bootstrap-VeilAgentFromMedia.ps1"), "utf8");
  const publish = await readFile(resolve(agentRoot, "scripts/Publish-VeilAgentBundle.ps1"), "utf8");
  const publishShell = await readFile(resolve(agentRoot, "scripts/publish-veil-agent-bundle.sh"), "utf8");
  const sparsePackage = await readFile(resolve(agentRoot, "scripts/Build-VeilAgentSparsePackage.ps1"), "utf8");

  assert.match(install, /Register-ScheduledTask/);
  assert.match(install, /New-ScheduledTaskTrigger\s+-AtLogOn/);
  // A shutdown cancelled by an unsaved document closes the agent and leaves a locked session: unlock restarts it.
  assert.match(install, /MSFT_TaskSessionStateChangeTrigger/);
  assert.match(install, /StateChange = 8/);
  assert.match(install, /-Trigger \$Triggers/);
  assert.match(repair, /MSFT_TaskSessionStateChangeTrigger/);
  assert.match(repair, /-Trigger \$Triggers/);
  assert.match(install, /VeilAgent/);
  assert.match(install, /dotnet publish/);
  assert.match(install, /BundledAgentExe/);
  assert.match(install, /Using packaged VeilAgent app bundle/);
  assert.match(install, /VEIL_AGENT_PORT/);
  assert.match(install, /Start-Transcript/);
  assert.match(install, /install\.log/);
  assert.match(install, /Collect-VeilAgentDiagnostics\.ps1/);
  assert.match(install, /Repair-VeilAgentConnectivity\.ps1/);
  assert.match(install, /Get-Process\s+-Name\s+"VeilAgent"/);
  assert.match(install, /Stop-Process\s+-Force/);
  assert.match(install, /netsh\s+advfirewall\s+firewall\s+add\s+rule/);
  assert.match(install, /Windows Firewall inbound rule/);
  assert.match(install, /Register-VeilSparsePackage/);
  assert.match(install, /\[string\]\$SparsePackagePath\s*=\s*""/);
  assert.match(install, /\[string\]\$SparsePackageCertificatePath\s*=\s*""/);
  assert.match(install, /\[switch\]\$RequirePackageIdentity/);
  assert.match(install, /VeilAgent\.Identity\.msix/);
  assert.match(install, /Add-AppxPackage\s+-Path\s+\$PackagePath\s+-ExternalLocation\s+\$ExternalLocation/);
  assert.match(install, /Import-Certificate[\s\S]+TrustedPeople/);
  assert.match(start, /VeilAgent\.exe/);
  assert.match(start, /0\.0\.0\.0/);
  assert.match(start, /127\.0\.0\.1/);
  assert.match(start, /start\.log/);
  assert.match(start, /agent\.stdout\.log/);
  assert.match(start, /agent\.stderr\.log/);
  assert.match(start, /Test-VeilAgentPort/);
  assert.match(start, /Test-VeilAgentHealth/);
  assert.match(start, /Get-VeilGuestIPv4Addresses/);
  assert.match(start, /Test-VeilAgentGuestAddressHealth/);
  assert.match(start, /ClientWebSocket/);
  assert.match(start, /agent\.health\.request/);
  assert.match(start, /agent\.health\.response/);
  assert.match(start, /\[switch\]\$RequirePackageIdentity/);
  assert.match(start, /\[switch\]\$RequireGuestAddress/);
  assert.match(start, /RequireGuestAddress/);
  assert.match(start, /if \(\$RequireGuestAddress -and \$GuestIPv4Addresses\.Count -gt 0\)/);
  assert.match(start, /capabilities\.packageIdentity/);
  assert.match(start, /package identity is not ready yet/);
  assert.match(start, /package identity was not ready/);
  assert.match(start, /Guest IPv4 addresses visible to Windows/);
  assert.match(start, /Get-Process\s+-Name\s+"VeilAgent"/);
  assert.match(start, /VeilAgent is already running/);
  assert.match(start, /loopback health/);
  assert.match(start, /RedirectStandardOutput\s+\$StdOutLogPath/);
  assert.match(start, /RedirectStandardError\s+\$StdErrLogPath/);
  assert.match(install, /-RequirePackageIdentity:\$RequirePackageIdentity/);
  assert.match(diagnostics, /Compress-Archive/);
  assert.match(diagnostics, /veil-agent-diagnostics-\$Timestamp\.zip/);
  assert.match(diagnostics, /Get-ScheduledTask\s+-TaskName\s+\$TaskName/);
  assert.match(diagnostics, /bootstrap\.log|install\.log|start\.log|LogRoot/);
  assert.match(diagnostics, /SparsePackageStatusPath/);
  assert.match(diagnostics, /sparse-package-status\.json/);
  assert.doesNotMatch(diagnostics, /VeilAgent\.Identity\.pfx/);
  assert.match(repair, /Start-Process[\s\S]+-Verb\s+RunAs/);
  assert.match(repair, /VeilAgent WebSocket Port/);
  assert.match(repair, /localport=\$Port/);
  assert.match(repair, /Repair-VeilAgentConnectivity/);
  assert.match(repair, /Start-VeilAgent\.ps1/);
  assert.match(repair, /StatusPath/);
  assert.match(repair, /repair-status\.json/);
  assert.match(repair, /Wait-VeilRepairStatus/);
  assert.match(repair, /Sync-VeilInstalledSupportScripts/);
  assert.match(repair, /Copy-Item[\s\S]+-Destination\s+\$InstalledScriptsRoot/);
  assert.match(repair, /"Start-VeilAgent\.ps1"/);
  assert.match(repair, /"Collect-VeilAgentDiagnostics\.ps1"/);
  assert.match(repair, /Sync-VeilInstalledAppBundle/);
  assert.match(repair, /function\s+Find-VeilSharedAgentRoot/);
  assert.match(repair, /\$BundledAppRoot\s*=\s*Join-Path\s+\(Find-VeilSharedAgentRoot\)\s+"app"/);
  // Stop-Process returns before the agent's files are released; wait, and retry the folder move.
  for (const script of [repair, install]) {
    assert.match(script, /Wait-Process\s+-Timeout/);
    assert.match(script, /function\s+Move-VeilItemWithRetry/);
    // An app holding the folder as its current directory blocks the rename, not the files.
    assert.match(script, /Replacing the VeilAgent files in place/);
  }
  // The tools update disc sits beside an older VEIL_AUTO; the bundle next to the script must win.
  assert.match(repair, /\$ScriptRootAgentRoot\s+-ne\s+\$InstallRoot[\s\S]{0,120}app\\VeilAgent\.exe[\s\S]{0,120}CachedSharedAgentRoot\s*=\s*\$ScriptRootAgentRoot/);
  assert.match(repair, /Resolved bundle source is the installed app folder itself/);
  assert.match(repair, /Resolved support script source is the installed scripts folder itself/);
  assert.match(repair, /Refreshed installed VeilAgent app bundle/);
  assert.match(repair, /Install-VeilVirtIONetworkDriver/);
  assert.match(repair, /NetKVM\\w11\\ARM64/);
  assert.match(repair, /pnputil\s+\/add-driver/);
  assert.match(repair, /networkDriverInstalled/);
  assert.match(repair, /function\s+Start-VeilAgentAsStandardUser/);
  assert.match(repair, /New-ScheduledTaskPrincipal[\s\S]+-LogonType\s+Interactive[\s\S]+-RunLevel\s+Limited/);
  assert.match(repair, /Register-ScheduledTask[\s\S]+-TaskName\s+\$TaskName/);
  assert.match(repair, /Start-ScheduledTask\s+-TaskName\s+\$TaskName/);
  assert.match(repair, /standardUserAgentStartRequested/);
  assert.match(repair, /Start-VeilAgentAsStandardUser\s+-StartScriptPath\s+\$StartScript/);
  assert.match(repair, /guestAgentHealthSucceeded/);
  assert.match(repair, /-RequireGuestAddress/);
  // With the firewall rules in place, a tools update replaces user-owned files and restarts the agent
  // as the user, so it must not wait on a Windows approval prompt; the elevated repair stays the fallback.
  assert.match(repair, /function\s+Test-VeilFirewallRulesReady/);
  assert.match(repair, /Get-NetFirewallApplicationFilter\)\.Program\s+-eq\s+\$AgentExe/);
  assert.match(repair, /if\s+\(-not\s+\(Test-VeilAdministrator\)\s+-and\s+\(Test-Path\s+\$AgentExe\)\s+-and\s+\(Test-VeilFirewallRulesReady\)\)/);
  assert.match(repair, /Falling back to the elevated repair/);
  assert.ok(
    repair.indexOf("function Invoke-VeilUnelevatedUpdate") < repair.indexOf("Requesting UAC elevation"),
    "the unelevated update must be tried before the UAC request"
  );
  assert.match(bootstrap, /Bootstrap-VeilAgentFromMedia/);
  assert.match(bootstrap, /Install Veil Agent\.cmd/);
  assert.match(bootstrap, /bootstrap\.log/);
  // Start-Process -Wait waits for the agent the installer leaves running, so first logon would hang.
  assert.doesNotMatch(bootstrap, /^\s*-Wait\b/m);
  assert.match(bootstrap, /\$Process\.WaitForExit\(\)/);
  assert.match(bootstrap, /VEIL_UNATTENDED/);
  assert.match(uninstall, /Unregister-ScheduledTask/);
  assert.match(uninstall, /Get-AppxPackage\s+-Name\s+\$SparsePackageName/);
  assert.match(uninstall, /Remove-AppxPackage/);
  assert.match(uninstall, /VeilAgent/);
  assert.match(publish, /--runtime\s+\$Runtime/);
  assert.match(publish, /--self-contained:\$SelfContained/);
  assert.match(publish, /EnableWindowsTargeting=true/);
  assert.match(publish, /VeilAgent\.exe/);
  assert.match(publishShell, /--runtime "\$runtime"/);
  assert.match(publishShell, /--self-contained "\$self_contained"/);
  assert.match(publishShell, /EnableWindowsTargeting=true/);
  assert.match(publishShell, /VeilAgent\.exe/);
  assert.match(sparsePackage, /\[string\]\$OutputRoot\s*=\s*""/);
  assert.match(sparsePackage, /\[string\]\$StatusPath\s*=\s*""/);
  assert.match(sparsePackage, /sparse-package-status\.json/);
  assert.match(sparsePackage, /function\s+Write-VeilSparsePackageStatus/);
  assert.match(sparsePackage, /ConvertTo-Json\s+-Depth\s+6/);
  assert.match(sparsePackage, /trap\s*{/);
  assert.match(sparsePackage, /\$SparsePackageFailureStage\s*=\s*"failed"/);
  assert.match(sparsePackage, /-Stage\s+\$SparsePackageFailureStage/);
  assert.match(sparsePackage, /prerequisiteMissing/);
  assert.match(sparsePackage, /requiredTools\s*=\s*@\("MakeAppx\.exe",\s*"SignTool\.exe"\)/);
  assert.match(sparsePackage, /Install the Windows 10\/11 SDK/);
  assert.match(sparsePackage, /Resolve the SDK tools before creating any development certificate/);
  assert.match(sparsePackage, /\$MakeAppx\s*=\s*Resolve-WindowsSdkTool\s+"MakeAppx\.exe"[\s\S]+\$SignTool\s*=\s*Resolve-WindowsSdkTool\s+"SignTool\.exe"[\s\S]+if \(\$CreateDevelopmentCertificate\)/);
  assert.match(sparsePackage, /New-Item\s+-ItemType\s+Directory\s+-Force\s+-Path\s+\$OutputRoot/);
  assert.match(sparsePackage, /function\s+New-VeilPackagePngAsset/);
  assert.match(sparsePackage, /Add-Type\s+-AssemblyName\s+System\.Drawing/);
  assert.match(sparsePackage, /StoreLogo\.png/);
  assert.match(sparsePackage, /Square44x44Logo\.png/);
  assert.match(sparsePackage, /Square150x150Logo\.png/);
  assert.match(sparsePackage, /assetsGenerated/);
  assert.match(sparsePackage, /packagePacked/);
  assert.match(sparsePackage, /packageSigned/);
  assert.match(sparsePackage, /certificateTrusted/);
  assert.match(sparsePackage, /privateKeyMaterial/);
  assert.doesNotMatch(sparsePackage, /password\s*=\s*\$CertificatePassword/i);
  assert.match(sparsePackage, /MakeAppx\.exe/);
  assert.match(sparsePackage, /SignTool\.exe/);
  assert.match(sparsePackage, /New-SelfSignedCertificate/);
  assert.match(sparsePackage, /VeilAgent\.Identity\.msix/);
  assert.match(sparsePackage, /Cert:\\CurrentUser\\TrustedPeople/);
});

test("windows agent sparse package manifests line up with executable identity", async () => {
  const project = await readFile(resolve(agentRoot, "src/VeilAgent/VeilAgent.csproj"), "utf8");
  const executableManifest = await readFile(resolve(agentRoot, "src/VeilAgent/app.manifest"), "utf8");
  const packageManifest = await readFile(resolve(agentRoot, "package/AppxManifest.xml"), "utf8");
  const gitignore = await readFile(resolve(repoRoot, ".gitignore"), "utf8");

  assert.match(project, /<ApplicationManifest>app\.manifest<\/ApplicationManifest>/);
  assert.match(executableManifest, /<msix[\s\S]+publisher="CN=UULab"[\s\S]+packageName="UULab\.Veil\.Agent"[\s\S]+applicationId="VeilAgent"/);
  assert.match(packageManifest, /<Identity[\s\S]+Name="UULab\.Veil\.Agent"[\s\S]+Publisher="CN=UULab"/);
  assert.match(packageManifest, /<uap10:AllowExternalContent>true<\/uap10:AllowExternalContent>/);
  assert.match(packageManifest, /<rescap:Capability Name="runFullTrust" \/>/);
  assert.match(packageManifest, /<rescap:Capability Name="unvirtualizedResources" \/>/);
  assert.match(packageManifest, /<uap3:Capability Name="userNotificationListener" \/>/);
  assert.match(packageManifest, /Id="VeilAgent"[\s\S]+Executable="VeilAgent\.exe"[\s\S]+uap10:TrustLevel="mediumIL"[\s\S]+uap10:RuntimeBehavior="win32App"/);
  assert.match(gitignore, /apps\/windows-agent\/package\/\*\.pfx/);
  assert.match(gitignore, /apps\/windows-agent\/package\/\*\.msix/);
  assert.match(gitignore, /apps\/windows-agent\/package\/\*\.cer/);
});

test("windows agent installs logon task against the local installed scripts", async () => {
  const install = await readFile(resolve(agentRoot, "scripts/Install-VeilAgent.ps1"), "utf8");

  assert.match(install, /\$InstalledScriptsRoot\s*=\s*Join-Path\s+\$InstallRoot\s+"scripts"/);
  assert.match(install, /Copy-Item[\s\S]+Start-VeilAgent\.ps1[\s\S]+-Destination\s+\$InstalledScriptsRoot/);
  assert.match(install, /Copy-Item[\s\S]+Collect-VeilAgentDiagnostics\.ps1[\s\S]+-Destination\s+\$InstalledScriptsRoot/);
  assert.match(install, /\$StartScript\s*=\s*Join-Path\s+\$InstalledScriptsRoot\s+"Start-VeilAgent\.ps1"/);
  assert.doesNotMatch(install, /\$StartScript\s*=\s*Join-Path\s+\$AgentRoot\s+"scripts\\Start-VeilAgent\.ps1"/);
});

test("windows agent installer starts the installed agent immediately by default", async () => {
  const install = await readFile(resolve(agentRoot, "scripts/Install-VeilAgent.ps1"), "utf8");

  assert.match(install, /\[switch\]\$NoStart/);
  assert.match(install, /if\s*\(-not\s+\$NoStart\)\s*{/);
  assert.match(install, /&\s+\$StartScript\s+-InstallRoot\s+\$InstallRoot\s+-Port\s+\$Port/);
  assert.match(install, /Write-Host "VeilAgent started inside Windows on 0\.0\.0\.0:\$Port\. The macOS host connects through QEMU at ws:\/\/127\.0\.0\.1:\$Port\/\."/);
});

test("PowerShell publish and install preserve the last usable bundle until promotion succeeds", async () => {
  const publish = await readFile(resolve(agentRoot, "scripts/Publish-VeilAgentBundle.ps1"), "utf8");
  const install = await readFile(resolve(agentRoot, "scripts/Install-VeilAgent.ps1"), "utf8");
  const repair = await readFile(resolve(agentRoot, "scripts/Repair-VeilAgentConnectivity.ps1"), "utf8");

  assert.match(publish, /PublishStagingRoot|\.publish-staging/);
  assert.match(publish, /BundleLockPath/);
  assert.match(publish, /CreateNew/);
  assert.match(publish, /VeilAgent\.deps\.json/);
  assert.match(publish, /VeilAgent\.runtimeconfig\.json/);
  assert.match(publish, /--output \$PublishNextRoot\s+if \(\$LASTEXITCODE\s*-ne\s*0\)/);
  assert.match(publish, /Move-Item[\s\S]+BundleRoot/);
  assert.match(publish, /BundleLockStream\.Dispose/);
  assert.doesNotMatch(publish, /if \(Test-Path \$BundleRoot\) \{\s*Remove-Item \$BundleRoot/);

  assert.match(install, /InstallStagingRoot|\.install-staging/);
  assert.match(install, /BundleLockPath/);
  assert.match(install, /CreateNew/);
  assert.match(install, /InstallBackupRoot|\.install-backup/);
  assert.match(install, /VeilAgent\.deps\.json/);
  assert.match(install, /VeilAgent\.runtimeconfig\.json/);
  assert.match(install, /--output \$InstallStagedAppRoot\s+if \(\$LASTEXITCODE\s*-ne\s*0\)/);
  assert.match(install, /Move-Item[\s\S]+PublishRoot/);
  assert.match(install, /BundleLockStream\.Dispose/);
  assert.doesNotMatch(install, /Get-ChildItem -Path \$PublishRoot[\s\S]+Remove-Item/);

  assert.match(repair, /RepairStagingRoot|\.repair-staging/);
  assert.match(repair, /BundleLockPath/);
  assert.match(repair, /CreateNew/);
  assert.match(repair, /VeilAgent\.deps\.json/);
  assert.match(repair, /VeilAgent\.runtimeconfig\.json/);
  assert.match(repair, /Move-Item[\s\S]+InstallRootApp/);
  assert.match(repair, /BundleLockStream\.Dispose/);
  assert.doesNotMatch(repair, /Get-ChildItem -Path \$InstallRootApp[\s\S]+Remove-Item/);
});

test("the start script supervises the agent and restarts it only when it dies by itself", async () => {
  const start = await readFile(resolve(agentRoot, "scripts/Start-VeilAgent.ps1"), "utf8");
  const supervisor = start.slice(start.indexOf("$SupervisorTemplate = @'"), start.indexOf("\n'@"));

  // A hidden PowerShell, started from text, so it does not depend on the console that ran the script.
  assert.match(start, /Start-Process[\s\S]+?-FilePath\s+"powershell\.exe"[\s\S]+?-WindowStyle\s+Hidden[\s\S]+?"-EncodedCommand"/);
  // It waits for the agent it was started for and reads how that process ended.
  assert.match(supervisor, /Get-Process\s+-Id\s+\$AgentProcessId/);
  assert.match(supervisor, /\$null\s*=\s*\$Agent\.Handle/);
  assert.match(supervisor, /\$Agent\.WaitForExit\(\)/);
  // Stop-Process, which an update and a repair use, ends the agent with -1. That, a clean exit, and
  // Windows closing it at sign-out are not crashes.
  assert.match(supervisor, /\$ExitCode\s+-eq\s+0\s+-or\s+\$ExitCode\s+-eq\s+-1\s+-or\s+\$ExitCode\s+-eq\s+-1073741510/);
  // A bounded number of restarts, so an agent that dies at once does not start forever.
  assert.match(supervisor, /\$Recent\.Count\s+-ge\s+5/);
  assert.match(supervisor, /TotalMinutes\s+-lt\s+10/);
  // The restart goes through the start script again, which starts the next supervisor.
  assert.match(supervisor, /&\s+\$StartScript\s+-InstallRoot\s+\$InstallRoot\s+-Port\s+\$Port/);
  // It restarts from the installed copy, since the update disc is ejected.
  assert.match(start, /Join-Path\s+\$InstallRoot\s+"scripts\\Start-VeilAgent\.ps1"/);
  // A supervisor that cannot start must not stop the agent from starting.
  assert.match(start, /try\s*\{\s*Start-VeilAgentSupervisor[\s\S]+?\}\s*catch\s*\{/);
  // Every placeholder in the template is filled in.
  const placeholders = [...supervisor.matchAll(/__[A-Z_]+__/g)].map((match) => match[0]);
  assert.ok(placeholders.length > 0);
  for (const placeholder of new Set(placeholders)) {
    assert.ok(start.includes(`.Replace("${placeholder}"`), placeholder);
  }
});
