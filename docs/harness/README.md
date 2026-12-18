# Development Harness

The harness exists so host, guest, and protocol work can move independently.

## Goals

- Let macOS host developers test without a Windows VM.
- Let Windows agent developers replay protocol messages without the host app.
- Keep protocol examples executable and versioned.
- Catch clipboard loops, malformed messages, and window lifecycle edge cases early.

## Harness Pieces

```text
harness/
├─ fake-agent/             WebSocket server that behaves like the Windows agent
├─ fake-host/              CLI client that sends host messages to the agent
├─ runtime-provider-probe/ JSON shape validation for local VM providers
├─ app-runtime-status/     JSON shape validation for host app-runtime status/actions
├─ app-runtime-review/     JSON shape validation for one-screen release review cards
├─ app-runtime-action/     JSON shape validation for host app-runtime actions
├─ app-window-proof/       JSON shape validation for launch/HWND/first-frame proof
├─ coherence-proof/        JSON shape validation for launch/HWND/frame/input/clipboard proof
├─ mvp-proof/              JSON shape validation for guest wait plus Coherence proof
├─ multi-app-proof/        JSON shape validation for Notepad/Calculator/Paint proof coverage
├─ notification-proof/     JSON shape validation for Windows notification bridge proof
├─ printer-bridge-plan/    JSON shape validation for Mac shared-printer to Windows IPP setup
├─ printer-bridge-proof/   JSON shape validation for Windows printer test-page evidence
├─ guest-agent-wait/       JSON shape validation for post-install guest-agent readiness
├─ qemu-boot-plan/         JSON shape validation for dry-run QEMU/HVF boot plans
├─ qemu-doctor/            JSON shape validation for QEMU/HVF readiness reports
├─ qemu-install-status/    JSON shape validation for visible Windows install evidence
├─ qemu-smoke/             JSON shape validation for bounded QEMU/HVF boot smoke reports
├─ qemu-display-smoke/     JSON shape validation for live embedded VNC frame evidence
├─ windows-agent-contract/ JSON and project-shape validation for the C# Windows agent
└─ protocol-fixtures/      JSON fixtures for every stable message
```

The repository-level harness entry point is `harness/README.md`. This document explains the strategy; files under `harness/` are executable or fixture-oriented assets.

Current executable pieces:

- `harness/fake-agent`: a WebSocket simulator for the Windows guest agent.
- `harness/fake-host`: a CLI simulator for the macOS host flow.
- `harness/runtime-provider-probe`: a JSON validator for serverless local runtime provider output.
- `harness/app-runtime-status`: a JSON validator for app runtime status, open HWND sessions, Dock integration state, and supported actions. It also checks the optional `displayScaling` section, which compares the Mac's backing scale factor against the DPI scale the guest rendered the latest frame at. The rules there exist so the section cannot lie: `scaleRatio` must follow from the two scales it claims to compare, a window cannot be both starved of pixels and over-supplied with them, a mismatch cannot be claimed without a ratio, and a mismatch report must name the Windows percentage that resolves it, since "your scaling is wrong" leaves the user choosing between 125, 150, and 200. The section is optional because saved reports predate it; absence means the report was produced before the check existed and must not be read as a matched scale. Supply the host side from the CLI with `veil-vmctl app-runtime-status --json --host-backing-scale 2`, since that process has no window server to read a scale from.
- `harness/app-runtime-review`: a JSON validator for one-screen release review cards generated from app-runtime status, release-gate steps, screenshot slots, and latest app-check evidence.
- `harness/app-runtime-action`: a JSON validator for launch, pending-launch fulfillment, bring-forward, focus, close, close-all, restore, guest-agent wait, input, clipboard, quiet-runtime, recommended proof, multi-app proof, and notification proof app-runtime actions.
- `harness/app-window-proof`: a JSON validator for one app launch, one tracked HWND, first captured frame evidence, and first-frame latency budget evidence.
- `harness/coherence-proof`: a JSON validator for one app launch, one tracked HWND, first and post-input frame evidence, frame latency budget evidence, mouse/key input, and host clipboard send evidence.
- `harness/mvp-proof`: a JSON validator for the full Notepad MVP gate: guest-agent readiness plus Coherence proof evidence.
- `harness/multi-app-proof`: a JSON validator for one command that runs Coherence proof coverage across Notepad, Calculator, and Paint and saves per-app artifacts for app-runtime status.
- `harness/notification-proof`: a JSON validator for the Windows notification bridge gate: guest-agent readiness plus one real `notification.received` event from the guest.
- `harness/printer-bridge-plan`: a JSON validator for the manual Mac shared-printer to Windows IPP setup plan.
- `harness/printer-bridge-proof`: a JSON validator for manual printer bridge evidence metadata after a Windows test page is saved.
- `harness/guest-agent-wait`: a JSON validator for waiting until the installed Windows guest agent is reachable after setup/login.
- `harness/qemu-boot-plan`: a JSON validator for dry-run QEMU/HVF Windows Arm boot plans.
- `harness/qemu-doctor`: a JSON validator for QEMU/HVF readiness reports and next actions.
- `harness/qemu-install-status`: a JSON validator for the latest Windows install state, launch evidence, console screenshot, and recovery actions.
- `harness/qemu-smoke`: a JSON validator for bounded QEMU/HVF boot smoke reports.
- `harness/qemu-display-smoke`: a JSON validator for app-launched loopback VNC frame evidence.
- `harness/frame-pipeline-report`: a JSON validator for frame pipeline throughput and efficiency
  measurements. It enforces the invariants that make a report trustworthy rather than merely well-formed:
  byte totals that add up, tile coverage bounded to 0-100%, nearest-rank percentiles ordered
  `p50 <= p95 <= maximum`, a full-frame estimate present whenever it was computable and absent when no key
  frame was observed, and an explicit statement that the full-frame comparison is an estimate. A report
  with no observed frames must say so and point at `app-runtime-status`, so it can never be mistaken for a
  measured result of zero.
- `harness/vm-session`: a JSON validator for Windows session suspend/resume reports. It enforces that a
  completed suspend records durable evidence, that a completed resume consumes it, that suspend and
  resume are never offered at the same time, and that the memory-state file never lives under
  `Diagnostics` (guest RAM is not metadata).
- `harness/vm-snapshots`: a JSON validator for QEMU internal snapshot reports. It enforces the honest
  capability gate: snapshots need a `qcow2` system disk, so a raw-disk report must be `unavailable`
  and must name both the `qemu-img convert` path and the `vm-suspend` alternative that does work on
  the shipping disk format.
- `harness/shared-folder`: a JSON validator for live shared folder reports. It enforces that the port
  forward is bound to loopback rather than every interface, that the readiness state follows from the
  three things that must agree (boot plan wired, guest publishing, Mac mounted) instead of being
  asserted, that the guest is sharing the same name and folder the host asked for, and that the macOS
  install-media staging directory is never reported as the shared folder. It also enforces that the
  `host-smb` direction Veil does not ship is reported as unsupported with the working alternative.
- `harness/device-passthrough`: a JSON validator for the USB and network passthrough capability report.
  It exists to keep a "no" honest: every unavailable capability must name its prerequisite, a QEMU built
  without libusb must not be reported as a privilege problem (the two need different fixes), USB
  availability must be `unknown` when QEMU was not probed rather than guessed, the shipping usermode-NAT
  mode must never be reported unavailable, and the report must present the privileged-helper blocker as
  an open decision while explicitly ruling out running QEMU under `sudo`.
- `harness/windows-agent-contract`: a contract validator for the first C# Windows agent scaffold, inbox app catalog, and app launch transcript.
- `packages/protocol`: shared protocol constants and validation helpers.

The macOS host shell also includes an internal demo agent fallback. If the
WebSocket agent is unavailable, the app still loads demo Windows app metadata so
the shell can show launch readiness and recovery guidance. Real launch actions
must not fabricate demo HWNDs; only explicit demo mode may run selected-app demo
launch flows for the first inbox app catalog. The header and Agent view label
fallback metadata as Demo mode and include the unreachable endpoint. The
overview fallback is limited to network availability errors; protocol and agent
errors remain visible. Use the external fake agent when testing the transport
boundary itself.

## App Runtime Status Scenario

The app runtime status command exposes the same host-side model used by the
macOS app so automation can inspect Windows app availability, mirrored HWND
sessions, Dock integration, quiet-runtime readiness, restore intent, and
supported actions without clicking the UI.
`launchPlan` records whether the selected Windows app can launch immediately or
whether Veil must start the local Windows runtime, wait for the guest agent, and
then replay the pending app launch command.
`launchPlan.willOpenAppAutomatically` is the productized app-path contract:
it is true only when the app shell can continue from the user's app-open action
into the queued/start/wait/repair handoff without leaving the user at a raw VM
management step.
`localRuntime.installEvidence` is the structured authority for whether the app
shell should treat Windows as installed. A profile flag may keep the local disk
bootable, but a live app connection must report `kind=guestAgent` so the
first-run launcher and review automation can distinguish real guest-agent
evidence from manual installed-state copy. When
`connection.hasLiveAgentConnection` is true, `localRuntime.windowsInstalled`
and `localRuntime.installEvidence` must both reflect that live guest-agent
evidence.
Demo fallback status must not expose `connection.agentVersion`,
`connection.os`, or `connection.capabilities`. Those fields are reserved for a
real Windows guest-agent health response, while non-live status should rely on
`connection.connectionDetail` and `guestAgentDiagnostics` for recovery copy.
`pendingLaunch` records whether an app launch is queued and whether Veil will
automatically fulfill it when the guest agent reconnects, so a product surface
can show "Windows is starting, your app will open" without inventing a window.
The queued app id is persisted locally as a pending-launch intent, allowing the
handoff to survive a host process restart while Windows is still starting.
`dockIntegration.pendingLaunchCount` and the `...` Dock badge keep that queued
app visible even before a guest HWND exists.
`dockIntegration.restorableAppCount`, `canReconnectPreviousApps`, and the `R`
Dock badge keep previous app restore visible after the launcher is hidden or
the guest agent temporarily disconnects.
`menuBarIntegration` mirrors the same app-first state for the macOS menu bar:
compact status title, symbol, and primary action id/title must stay aligned
with the supported action list.
The `openWindowsApp` release-gate step and any derived `primaryNextAction`
title must name the selected or queued app (`Open Notepad`, `Continue
Notepad`) instead of falling back to a generic VM-manager phrase. This keeps
the launcher, menu bar, review card, and automation surface centered on the
Windows app the user asked to open.
Queued app launches take precedence over previous-app reconnect actions in the
menu bar primary action. If the menu title says an app is waiting, the primary
action must continue that queued app by starting Windows, repairing the app
connection, waiting, or fulfilling the pending launch; reconnect-restore stays
secondary until the pending launch is cleared.
The supported actions include `runtime.fulfillPendingLaunch`, which only
becomes available after a queued app launch has a live guest agent capable of
opening that app.
When Windows is already running but the live guest agent is not connected,
`launchPlan.recommendedRepairCommand` points at
`veil-vmctl app-runtime-action --json --action repair-agent --wait-seconds 120`, and the matching
`runtime.repairGuestAgentForApp` action becomes available. This gives the app
shell and CLI one shared gate for the Parallels-style path: queue the Windows
app, repair or start the guest agent from attached media, then fulfill the
pending launch when the agent reconnects.
If `qemu-install-status` reports stale or missing guest tools media,
`localRuntime.requiresGuestToolsMediaRebuild=true` blocks that repair action.
The one-screen app flow must first expose `app-runtime-action --action
stop-runtime`, keep `runtime.repairGuestAgentForApp` unavailable, and preserve
the `veil-vmctl prepare --installer ...` rebuild command for the next stopped
state before app launch recovery can continue.
When the local VM is still running but the embedded console preview is stale or
unavailable, `localRuntime.recommendedAction=recover-runtime-display` exposes
`runtime.recoverDisplay`. The matching `app-runtime-action --action
recover-display` report must include `displayRecovery` evidence from
`qemu-capture`, and the harness accepts it only when the refreshed preview state
becomes `fresh`.
That stale-display state also blocks the `windowsSetup` release-gate step:
review readiness cannot pass while `runtime.recoverDisplay` is still the next
product action.
Successful `qemu-capture` runs persist `consoleScreenshotRefreshedAt` in the
latest QEMU launch record so a refreshed console remains `fresh` across
subsequent status polling instead of falling back into a stale-display loop.
The `openWindowsApp` release-gate step only passes when the selected app can be
launched through a live Windows app connection, or when a mirrored macOS app
window already exists. Queued app launches that still need start, wait, or
repair remain actionable, but they do not promote the review card to ready.
When the next action is `runtime.startWindowsForApp`, launcher and menu routes
must preserve the app-open intent instead of starting a generic VM session:
clicking the action should queue or continue the selected app handoff, start
Windows if needed, and let the reconnect path open the mirrored macOS app
window after the guest agent is ready.
`macWindowIntegration` records whether a live agent can feed guest HWND events
into automatic macOS app-window presentation, including mirrored, pending-frame,
streaming, foregroundable, fresh-frame, delayed-frame, and stale-frame window
counts. The same object carries aggregate frame latency health:
`frameLatencyHealth`, `frameLatencyBudgetMilliseconds`,
`frameStaleTimeoutMilliseconds`, `slowestFrameWindowId`,
`slowestFrameWindowTitle`, `slowestFrameAgeMilliseconds`, and
`frameLatencyRecommendedAction`. Harness validators derive those fields from
`mirrorSessions[]`, so app UI, CLI output, and review cards cannot disagree on
whether the app screens are healthy, waiting, delayed, or stale. Each
`mirrorSessions[]` entry also carries `frameStreamStatus`,
`frameStreamRequestedAt`, `frameStreamWaitingAgeMilliseconds`,
`latestFrameReceivedAt`, `latestFrameAgeMilliseconds`,
`latestFrameIntervalMilliseconds`, `receivedFrameCount`, and
`frameStreamRecommendedAction` so app UI and CLI output can distinguish "waiting
for first frame" from a timed-out first frame, fresh, delayed, or stale mirrored
Windows app surface.
Pending capture sessions with no received frame remain
`waitingForFirstFrame` until `frameStreamWaitingAgeMilliseconds` reaches 8
seconds; after that, they must become `stale` so the automatic app-screen
maintenance path can recover blank windows without a separate manual diagnosis.
The same session record carries `frameStreamRestartCount`,
`latestFrameStreamRestartedAt`, `frameStreamRecoveryEscalated`, and
`frameStreamReopenEscalated`; after two stale restart attempts on the same HWND,
`frameStreamRecommendedAction` must move from `restart-frame-subscription` to
`recover-window-capture` so support does not loop on a weak recovery. If the
same HWND stalls again after capture recovery, `frameStreamRecommendedAction`
must move to `reopen-windows-app`.
When any mirrored app surface is stale, `actions[]` must expose
`windowsApps.restartFrameStream` as available so the app can resubscribe the
frame stream without falling back to a generic VM display. `actions[]` must also
expose `windowsApps.maintainFrameStreams` as available so automation and the
host shell can run the strongest recovery without user selection. The executable
handoffs are `veil-vmctl app-runtime-action --json --action restart-frame-stream`
and `veil-vmctl app-runtime-action --json --action maintain-frame-streams`;
accepted reports must list the restarted HWNDs in `restartedFrameWindowIds` and
return those sessions to `frameStreamStatus=waitingForFirstFrame` with restart
evidence recorded on the matching `mirrorSessions[]` entry.
When `frameStreamRecoveryEscalated=true`, `actions[]` must also expose
`windowsApps.recoverWindowCapture` as available. The executable handoff is
`veil-vmctl app-runtime-action --json --action recover-window-capture`; accepted
reports must list the recovered HWNDs in `recoveredFrameWindowIds`, clear
`frameStreamRecoveryEscalated`, and leave those sessions waiting for the next
first frame.
When `frameStreamReopenEscalated=true`, `actions[]` must expose
`windowsApps.reopenWindow` as available. The executable handoff is
`veil-vmctl app-runtime-action --json --action reopen-window`; accepted reports
must list the old HWNDs in `reopenRequestedWindowIds`, list the new
`window.created` records in `reopenedWindows`, remove the old HWNDs from
`mirrorSessions[]`, and leave the reopened windows waiting for their next first
frame or already fresh.
Accepted `maintain-frame-streams` reports may include any combination of
`restartedFrameWindowIds`, `recoveredFrameWindowIds`,
`reopenRequestedWindowIds`, and `reopenedWindows`, but at least one maintenance
evidence field must be non-empty and the resulting status must clear stale frame
maintenance availability.
The foregroundable count must move with mirrored HWND sessions so successful
launch, restore, and pending-launch fulfillment reports prove the Windows app
can be brought forward as a macOS window instead of merely existing inside the
guest. When mirrored windows are open, `foregroundWindowId` and
`foregroundWindowTitle` name the HWND that Dock/menu bring-forward actions
should make frontmost.
`launcherVisibility` records the matching Coherence policy: while live mirrored
Windows app windows are open, the main Veil launcher should stay hidden and
Dock/menu controls should remain available for recovery and window management.
When every mirrored Windows app window has closed, `quietRuntime` also reports
whether Veil will automatically quiet the local runtime and the current delay
before that stop/suspend policy is attempted. When quieting is allowed, the
same status includes `recommendedStopCommand` so automation can hand off to the
bounded local runtime shutdown command without guessing. The `actions` list
also exposes `runtime.stopWhenIdle` so callers can gate the actual stop command
from the same app-runtime status contract.
Action reports reuse that same recovery contract: when stale guest tools media
blocks an app launch or wait-agent attempt, `nextActions` must point at
`app-runtime-action --action stop-runtime` and the `veil-vmctl prepare
--installer ...` rebuild command, and must not send the operator back to
guest-agent repair before the media is rebuilt.
When a live app connection is present, `connection.capabilities` mirrors the
app launch, window capture, input, and clipboard support exposed by the Windows
side. The app-check actions `proof.appWindow`, `proof.coherence`, and
`proof.mvp` are available only when those capabilities can support the matching
check command. The sibling `proofPlan` object carries the selected app id,
readiness booleans, and exact
`veil-vmctl app-window-proof`, `coherence-proof`, and `mvp-proof --require-proved`
commands so automation can move from status to app check without rebuilding command
strings. It also exposes `recommendedProofKind` and `recommendedProofCommand`
as the strongest currently available single app-check CTA. When the live app
catalog can launch all Daily Use proof targets and the agent supports capture,
input, and clipboard, `proofPlan.canRunMultiAppProof=true` and
`proofPlan.recommendedMultiAppProofCommand` must be
`veil-vmctl multi-app-proof --json --require-complete`. The `actions` list must
include `proof.recommended`, available exactly when the single-app recommended
command is present, and `proof.multiApp`, available exactly when the multi-app
coverage command is present. The matching single-app command surface is
`veil-vmctl app-runtime-action --json --action proof-recommended`, which runs
the strongest available check and returns a `proof` evidence summary inside the
same action report. The matching Daily Use command surface is
`veil-vmctl app-runtime-action --json --action proof-multi-app`, which runs the
multi-app coverage check and returns the aggregate `windowsMultiAppProof` as
`multiAppProof` inside the same action report. When the full Daily Use target
set is launchable, `dailyUseReadiness.recommendedCommand` must point at that
same `proof-multi-app` action so the launcher hero, menu bar primary action, and
in-app Daily Use button all execute the same aggregate check. The status report
also includes `proofArtifacts`, a
metadata-only pointer to the latest saved app-check JSON under Veil diagnostics so
automation can attach or inspect the current check evidence without copying
Windows media, disk contents, product keys, or guest data. When that JSON carries
proof latency evidence, `proofArtifacts` also promotes the latest app-check
latency health, slowest proof measurement, budget, stale timeout, and recommended
latency action; review cards mirror the same fields so release evidence cannot
hide a slow first-frame or post-input proof. `proofArtifacts.latestProofsByApp`
keeps the latest proof per app, and `multiAppProofCoverageHealth` reports
whether the Daily Use proof targets (`winapp_notepad`, `winapp_calculator`,
`winapp_paint`) are `missing`, `partial`, or `complete`. The matching automation
surface is `veil-vmctl multi-app-proof --json --require-complete`, which runs
Coherence proof for the target apps, writes the per-app JSON files under
`Coherence Proof`, writes an aggregate report under `Recommended Proof`, and
then lets `app-runtime-status` promote complete coverage without hand-editing
diagnostics.

`dailyUseReadiness` tracks the v1.5 integration preflight separately from the
MVP app-check proof path. It requires live package identity before borderless
capture and Windows notification listener work can move forward, keeps the
printer bridge in the current `manual-ipp-experiment` lane, and exposes the
single next readiness action (`connect-agent`, `prepare-sparse-package`,
`verify-window-capture`, or `verify-daily-use-integrations`) so status cards
cannot imply Parallels-style daily-use polish before the signed sparse package
gate is actually satisfied.
The same section also carries lane-specific guidance:
`borderlessCaptureRecommendedAction` and `borderlessCaptureRequirement` preserve
the signed sparse package plus `windowCapture` capability prerequisite for
borderless Windows Graphics Capture consent, while
`notificationBridgeRecommendedAction` and `notificationBridgeRequirement` keep
the Windows `UserNotificationListener` consent spike tied to package identity
instead of presenting notifications as generally ready. When the live agent
reports `connection.notificationListener`, the harness expects
`notificationBridgePreflightPassed` to stay false until `canListen=true`; denied
or unspecified Windows listener access must keep the next action on the specific
consent or settings blocker.
The printer lane is intentionally explicit while it is still a manual
experiment: `printerBridgeRecommendedAction=manual-ipp-experiment`,
`printerBridgeEndpointTemplate=http://10.0.2.2:631/printers/<shared-printer-name>`,
`printerBridgePlanCommand=veil-vmctl printer-bridge-plan --json --shared-printer <shared-printer-name>`,
and `printerBridgeSetupHint` tell the app and CLI to guide users through Mac
printer sharing plus Windows IPP network-printer registration over QEMU's
existing user-mode network path. The generated plan uses Windows PowerShell
`Add-Printer -IppURL` and keeps the limitation explicit: Veil must not claim
automatic printer support until a real Windows test page is proven.
The app action surface must also include
`actions[].id=dailyUse.planPrinterBridge` with title `Printer Setup`, so the
launcher and menu-bar routers can keep printer setup in the same product action
family as Daily Use app checks and notification checks.
Once a Windows test page has been saved by the user, `veil-vmctl
printer-bridge-proof --json --evidence /path/to/test-page.pdf` records proof
metadata under `Diagnostics/Printer Proof` and `app-runtime-status` promotes the
latest `proofArtifacts.latestPrinterBridgeProof*` summary. The proof command
does not copy printer output into diagnostics; it records path, file name, byte
count, modified date, and the generated IPP plan.
The `prepare-sparse-package` command is host-actionable:
`veil-vmctl app-runtime-action --json --action prepare-sparse-package --wait-seconds 120`
drives the attached `P.cmd` entrypoint through QEMU keyboard automation, while
`veil-vmctl qemu-prepare-sparse-package --json --wait-seconds 120` exposes the
lower-level attempt report directly.
The macOS launcher treats both `runtime.prepareSparsePackage` and the
`prepare-sparse-package`/`qemu-prepare-sparse-package` command forms as package
identity preparation, not as the generic Windows ISO preparation path, so Daily
Use readiness can continue from the top-level app controls without sending the
operator back to setup media selection.
The app-runtime status hero-action contract also lists
`runtime.prepareSparsePackage` as an in-app launcher action, keeping shell
routing, one-screen readiness, and harness validation aligned while the sparse
package flow remains a Daily Use gate rather than a generic release-gate launch
step.
When no mirrored Windows app window, queued launch, or previous app restore is
more urgent, the menu-bar primary action promotes the same Daily Use gate:
`runtime.prepareSparsePackage` for package identity preparation and
`dailyUse.verifyWindowCapture` for the intermediate app-screen capture check,
then `dailyUse.verifyIntegrations` for the follow-up app check. This keeps the
top-level menu bar useful for service-quality work instead of only opening the
launcher.
The app-runtime action harness includes a live accepted
`prepare-sparse-package` fixture so package identity success must carry both
`sparsePackagePreparation.agentWait.diagnostic.health.capabilities.packageIdentity=true`
and `dailyUseReadiness.packageIdentityReady=true`.
Once package identity and window capture are both ready, the Daily Use readiness
command moves from status refresh to
`veil-vmctl app-runtime-action --json --action proof-recommended`, and the
`actions` list exposes `dailyUse.verifyIntegrations` so the launcher can continue
with an in-app app check instead of sending the operator back to a passive status
screen.
The same `actions` list now includes `dailyUse.verifyWindowCapture` for the
intermediate "package identity exists, window capture still needs verification"
state and `dailyUse.requestNotificationConsent` when package identity exists but
Windows `UserNotificationListener` access is still denied or unspecified. The
window-capture gate must also be promoted to the menu-bar primary action as
`Check App Screen`, so a package-identity-ready report cannot jump straight to
launching apps while borderless capture remains unverified. The matching
automation surface for notification consent is `veil-vmctl app-runtime-action
--json --action request-notification-consent`; accepted reports must carry the agent's
`notification.listener.response` and point the operator at `notification-proof`.
The launcher hero and menu bar primary action must route
`dailyUse.requestNotificationConsent` to that same in-app request path so this
Daily Use lane does not regress to terminal-only guidance. After package
identity and app-screen capture are ready, that action is promoted as the
single `Allow Notifications` launcher and menu-bar action; it must remain
distinct from the later `Check Notifications` proof action.
Once Windows listener access is allowed, `actions` must expose
`dailyUse.verifyNotifications`; the launcher hero and menu bar route that action
to `veil-vmctl app-runtime-action --json --action proof-notifications`, which
runs the same notification proof path and embeds the resulting
`notificationProof` report in the action JSON before saving evidence under Veil
diagnostics.
Saved notification proof JSON is summarized under
`proofArtifacts.latestNotificationProof*` in app-runtime status and mirrored into
app-runtime review evidence. The harness requires those paths to come from the
`Notification Proof` diagnostics folder and requires proved artifacts to include
the delivered notification id, title, and received timestamp. Review
verification also reads the referenced notification proof JSON and blocks
sharing if the file is missing, malformed, unproved, or no longer matches the
review evidence metadata.
Saved printer bridge proof JSON is summarized under
`proofArtifacts.latestPrinterBridgeProof*` in app-runtime status and mirrored
into app-runtime review evidence. The harness requires those paths to come from
the `Printer Proof` diagnostics folder, keeps the QEMU host IPP endpoint
contract, and records only metadata for the Windows test-page evidence. Review
verification also reads the referenced printer proof JSON and blocks sharing if
the file is missing, malformed, unproved, or no longer matches the review
evidence metadata.
The sibling `notificationBridge` section tracks the actual guest-to-host
notification event path separately from that consent preflight. It is blocked
until the live agent and package identity gate are present, moves to
the listener-specific action from `connection.notificationListener` while
waiting for Windows listener permission, moves to `run-notification-proof` once
listener access is allowed, and only reports `receiving-windows-notifications` after a real
`notification.received` event has reached the macOS host. The host retains only
the latest short recent-notification window, and the harness rejects missing or
malformed latest-notification evidence.
The macOS launcher and menu bar route both `dailyUse.verifyIntegrations` and
`proof.recommended` to the same recommended app-check action, keeping Daily Use
verification reachable from the Parallels-style top-level controls.
When the guest has written sparse package evidence,
`dailyUseReadiness.packageIdentityStatus` carries the latest sanitized
`sparse-package-status.json` stage from `agent.health.response`, allowing
automation to distinguish "not started" from "failed while packing/signing" and
from "package built but process still lacks package identity."
The same evidence is also flattened into
`dailyUseReadiness.packageIdentityStage`, `packageIdentitySucceeded`,
`packageIdentityMessage`, and `packageIdentityEvidencePath` so app surfaces can
show the current Daily Use blocker without parsing the full nested status
object. The app-runtime-status harness rejects drift between those summary
fields and `packageIdentityStatus`. It also rejects contradictory live readiness:
`connection.capabilities.packageIdentity` and
`connection.packageIdentityStatus.succeeded` must agree whenever sparse package
evidence is present, and a notification listener cannot claim `canListen=true`
without live package identity.

`releaseGate` turns the one-minute Parallels-style launch checklist into a
machine-readable contract. It records the five required release-card steps:
Windows setup readiness, one-screen app path, open-app readiness, saved app
check evidence, and close/quiet/restore readiness. It also carries the proof
card screenshot slots so automation can tell contributors exactly which current
screenshots to attach before promoting a build.

`primaryNextAction` is derived from that release gate and names the single next
product action for the app-first flow. It includes the release-gate step id,
product-facing title, availability, whether it `runsInApp`, exact command when
one exists, optional `actionId` for launcher/menu execution, and the same
evidence text as the gate step. The `actionId` must match an entry from the
top-level `actions` list when the next step is executable inside the app, for example
`windowsApps.launchSelected`, `runtime.repairGuestAgentForApp`,
`windowsApps.reconnectRestore`, `windowsApps.closeAll`, or
`proof.recommended`. When all release-card steps pass, it points at
`veil-vmctl app-runtime-review --json` so the next step becomes sharing the
review card instead of guessing from lower-level status fields; that review
handoff intentionally has no launcher `actionId` and reports `runsInApp=false`.

`visibleSurfacePolicy` captures the normal user-facing window contract: before a
mirrored Windows app opens, the launcher is the single expected surface; after a
live mirrored HWND opens, the Windows app windows become the expected surfaces
and the VM display remains a manual recovery surface.

`oneScreenUX` is the Parallels/UTM-style acceptance gate layered over those
lower-level signals. It must confirm a single primary surface family, the exact
expected visible surface count, hidden-launcher behavior during mirrored app
use, menu/Dock recovery availability through `canRecoverFromMenuOrDock`,
launcher fallback after the final Windows app window closes through
`returnsToLauncherWhenNoAppWindows`, manual display recovery, and the
executable primary action id that the launcher or menu should run next. Its
`heroRunsPrimaryAction` flag must match `primaryNextAction.runsInApp`, so every
app-native next action has a one-screen hero execution path and review-card
handoff stays out of broken in-app buttons. The host computes this from the
supported installed-runtime hero action ids rather than blindly trusting the
next-action flag, which catches newly introduced app actions before they drift
into command-only guidance.

`launchOnboarding` is the app-facing summary of that one-screen gate. It
combines `releaseGate`, `primaryNextAction`, and `oneScreenUX` into one launcher
state: `blocked`, `continue-in-app`, `external-check`, or `ready-for-review`.
It repeats the current product step, a `currentStepDetail` sentence suitable
for the launcher surface, the routed primary action id/command when available,
whether the hero can continue inside Veil, the expected visible surface count,
menu/Dock recovery readiness, manual VM display recovery, and whether live
proof is still pending. It also carries current-step progress as
`completedStepCount`, `totalStepCount`, `currentStepNumber`, and
`progressLabel`, so the app can show Parallels-style "continue the app flow"
progress without recomputing raw release-card state in the view layer. The
status and action harnesses validate this object, and review cards now surface
the same object at the top level, so a launcher UI or release-evidence card
cannot silently drift back into a separate VM manager flow or show a broken
in-app button for a review/CLI-only handoff.

`guestAgentDiagnostics` points every app-runtime status report at the same
guest-agent readiness gate: run `veil-host-probe --diagnose-agent` before and
after a Windows-side install attempt, then use
`veil-vmctl guest-agent-wait --json --wait-seconds 30` before app-window proof.
The actions list also exposes `runtime.waitAgent`, available exactly when the
live guest agent is missing, so the product automation surface can wait and
return the same host-forward probe evidence without switching to a separate
low-level command.

`localRuntime` keeps app-first actions honest about the VM layer. When
`qemu-install-status` says the local Windows runtime is not boot ready,
`launchPlan.recommendedAction` becomes `prepare-local-runtime` and
`runtime.startWindowsForApp` stays unavailable instead of exposing a Start
button that cannot succeed.
When the runtime is otherwise booted but the attached `VeilAutoInstall.iso`
cannot repair the current guest agent, `launchPlan.recommendedAction` becomes
`rebuild-guest-tools-media-before-launch` and the app-runtime harness rejects
any report that still exposes guest-agent repair.

```bash
cd apps/mac-host
swift run veil-vmctl app-runtime-status --json --demo | node ../../harness/app-runtime-status/src/validate-app-runtime-status.mjs
node ../../harness/app-runtime-status/src/validate-app-runtime-status.mjs < ../../harness/app-runtime-status/fixtures/app-runtime-status.mac-window-live.json
```

Use `--demo` for deterministic local harness checks. Without `--demo`, the
command tries `VEIL_AGENT_URL` or `ws://127.0.0.1:18444` and falls back to demo
metadata only for network availability errors.

## App Runtime Review Card Scenario

The app runtime review command converts `app-runtime-status` into a
Parallels-style release card for the current build. It keeps the full status
report embedded for automation, but surfaces the human review contract directly:
app-flow readiness, the next product action, the five release-gate steps, the
top-level `launchOnboarding` state used by the launcher, the required
screenshot slots, the minimum screenshot dimensions, the latest app-check
artifact, and the recommended next app check. Its evidence block mirrors the
Daily Use preflight from `status.dailyUseReadiness` as well: package identity
readiness, borderless capture readiness, Windows notification readiness, the
current Daily Use action/command/reason, and the sparse package evidence stage
when present. The review harness rejects drift between that evidence summary
and the embedded status so reviewers can see the current Parallels-style
integration blocker without parsing nested JSON. Its evidence block also
includes the staged host app bundle
contract: `dist/Veil.app`, `Info.plist`, executable, icon, bundle identifier,
the latest successful `veil-launch-report-latest.plist`, the latest failed
launch-contract report when present, and the exact
`./script/build_and_run.sh --verify` command that proves the branded one-window
launcher surface. A review card is ready only when both the Windows app release
gate, this host app bundle evidence, and all required review screenshots pass;
if the Windows app evidence passes but the staged app bundle is missing, stale,
or lacks a current successful one-window launch report, the next review action
becomes the bundle verification command. If the Windows app and host app bundle
pass but screenshots are still missing, the next review action becomes the
evidence-folder verification command instead of promoting the card as ready.

Run `app-runtime-review-init` before a live VM pass to create the evidence
folder, `review-manifest.json`, and a human-readable `README.md`. The manifest
lists every required PNG path, the 640 x 360 minimum screenshot contract, the ordered capture steps, the exact
`screencapture -i` save command, supporting commands, a saved
`mvp-proof --require-proved --output .../mvp-proof.json` app-check command, a
structured Finder `open` command, supplemental notification/printer proof
regeneration guidance, and follow-up review/verify commands, so contributors can
capture screenshots and keep the real Windows app plus Daily Use proof artifacts
in one predictable evidence pass instead of inventing names during review. The
manifest harness also checks that screenshot paths, `readmePath`,
`appCheckProofFile.path`, `reviewCommand`, `verifyCommand`,
`openEvidenceDirectoryCommand`, supplemental proof guidance, and next actions
all point back to the same evidence directory and the `5/5 attached` release
gate.

Pass `--evidence-dir` to point the card at a screenshot folder. Each required
slot expects one valid, non-empty PNG matching the card's 640 x 360 minimum
screenshot dimensions and named after the release-gate slot id, for example
`preBootLauncher.png`, `firstAppLaunch.png`, `appWindowOnly.png`,
`menuRestore.png`, and `closeQuiet.png`. The card marks each slot as `attached`
or `missing`, records the attached PNG byte count and dimensions, and reports
slot-level `attachmentIssueReason` metadata when an existing file is unreadable,
not a valid PNG, or below the minimum dimensions. It also exposes the
attached/required screenshot count plus `invalidScreenshotCount`, and switches
the next step to replacing screenshots when existing files are unusable.
`areRequiredScreenshotsAttached` is set only when the current evidence folder
has the full valid PNG set. `isReadyForReview` remains false until this
screenshot gate is also complete. It does this without copying Windows media,
disk contents, product keys, or guest data.

After screenshots are captured, `app-runtime-review-verify` checks the existing
folder end to end: manifest presence, README presence, screenshot count,
minimum screenshot dimensions, missing files, the saved `mvp-proof.json`
contract (`kind=windowsMVPProof`, `status=proved`), embedded review card state,
the next missing capture step, and the next actions needed before sharing evidence.
The verification report repeats the same open/review/verify commands and
minimum screenshot contract, and fails validation if they drift from the
manifest. Existing but unusable screenshot files are reported separately as
`invalidScreenshotFiles` with a reason such as `notValidPNG` or
`belowMinimumDimensions`. The report also includes `invalidCaptureSteps` and
`nextInvalidCaptureStep`, so a contributor can replace the right file with the
exact capture command instead of guessing which capture step failed. Its
`screenshotEvidenceSummary` gives the review UI and automation one compact
share-readiness surface: valid, missing, invalid, pending counts, the minimum
PNG size, the current state (`ready`, `needs-capture`, or `needs-replacement`),
and the exact next capture command when screenshots are still pending. The
top-level `nextEvidenceAction` repeats the single next product action for the
evidence folder: replace the first invalid screenshot, capture the first missing
screenshot, run the app-check proof, or open the complete folder when it is ready to share. Harness
validation requires that action to match the underlying capture step or share
command, so UI code does not need to compare the invalid and missing step arrays
itself.

```bash
cd apps/mac-host
swift run veil-vmctl app-runtime-review-init --json --demo --evidence-dir ../../docs/checklists/artifacts/2026-07-09-app-runtime-review | node ../../harness/app-runtime-review/src/validate-app-runtime-review-manifest.mjs
swift run veil-vmctl app-runtime-review --json --demo | node ../../harness/app-runtime-review/src/validate-app-runtime-review.mjs
swift run veil-vmctl app-runtime-review --json --demo --evidence-dir ../../docs/checklists/artifacts/2026-07-09-app-runtime-review | node ../../harness/app-runtime-review/src/validate-app-runtime-review.mjs
swift run veil-vmctl app-runtime-review-verify --json --demo --evidence-dir ../../docs/checklists/artifacts/2026-07-09-app-runtime-review | node ../../harness/app-runtime-review/src/validate-app-runtime-review-verification.mjs
node ../../harness/app-runtime-review/src/validate-app-runtime-review.mjs < ../../harness/app-runtime-review/fixtures/app-runtime-review.demo.json
node ../../harness/app-runtime-review/src/validate-app-runtime-review-manifest.mjs < ../../harness/app-runtime-review/fixtures/app-runtime-review-manifest.demo.json
node ../../harness/app-runtime-review/src/validate-app-runtime-review-verification.mjs < ../../harness/app-runtime-review/fixtures/app-runtime-review-verification.demo.json
```

## App Runtime Action Scenario

The app runtime action command lets automation press the same narrow product
buttons that the macOS shell exposes: launch an app, bring tracked Windows app
windows forward from Dock/menu state, fulfill a persisted pending launch after
the guest agent reconnects, focus a mirrored HWND, close a mirrored HWND, close
all mirrored Windows app windows, click inside a mirrored HWND, set Windows
clipboard text, type bounded ASCII text, restore persisted app-window intent
after reconnect with requested app ids matched to restored HWNDs, run an
explicit reconnect-restore proof while the live agent may still be unavailable,
confirm that the runtime is ready to quiet after every mirrored Windows app
window has closed, wait for the guest agent with host-forward diagnostics, or
request the local runtime stop from the same app-runtime action surface.
Accepted launch, restore, pending-launch fulfillment, and bring-forward reports
also include `foregroundWindowId` and `foregroundWindowTitle` so automation and
logs can identify the Windows app window that should now feel frontmost on
macOS.
In real-agent mode, a launch request must not fabricate a demo HWND when the
guest agent is unavailable; it returns a rejected pending-launch action with
top-level `pendingLaunchAppId` and `launchPlan` fields that must match
`status.pendingLaunchAppId` and `status.launchPlan`. Those fields expose the
bounded start/wait/retry commands without forcing automation to infer the
handoff path from a fake Windows window.
Every action report also promotes `status.proofPlan` to a top-level
`proofPlan`, and successful launch, restore, bring-forward, focus, and
clipboard-oriented actions include the strongest currently available proof
command in `nextActions`.
When a launch has already been queued, the retry command is
`veil-vmctl app-runtime-action --json --action fulfill-pending` so the stored
intent, not a reconstructed app id, is consumed after the guest agent connects.
The guest-agent wait action is
`veil-vmctl app-runtime-action --json --action wait-agent --wait-seconds 30`.
Its report includes `agentWait`, the same structured readiness and
`hostForwardProbe` evidence produced by `guest-agent-wait`, and is accepted
only when `agent.health.response` is reachable through the forwarded endpoint.

```bash
cd apps/mac-host
swift run veil-vmctl app-runtime-action --json --demo --action launch --app-id winapp_notepad | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
```

For real guest-agent runs, omit `--demo` and use the HWND returned by
`app-window-proof`, `coherence-proof`, or `app-runtime-status`:
`--demo --action repair-agent` is a dry run only and must not send QEMU input to
the local Windows VM.

```bash
cd apps/mac-host
swift run veil-vmctl app-runtime-action --json --action focus --window-id hwnd:0003029A | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
swift run veil-vmctl app-runtime-action --json --action fulfill-pending | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
swift run veil-vmctl app-runtime-action --json --action reconnect-restore | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
swift run veil-vmctl app-runtime-action --json --action bring-forward | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
swift run veil-vmctl app-runtime-action --json --action recover-display | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
swift run veil-vmctl app-runtime-action --json --action wait-agent --wait-seconds 30 | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
swift run veil-vmctl app-runtime-action --json --action repair-agent --wait-seconds 120 | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
swift run veil-vmctl app-runtime-action --json --action click --window-id hwnd:0003029A --x 240 --y 130 | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
swift run veil-vmctl app-runtime-action --json --action clipboard --text "hello from macOS" | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
swift run veil-vmctl app-runtime-action --json --action type-text --window-id hwnd:0003029A --text "veil" | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs

# Committed Unicode/IME text uses input.text; interactive Enter and Tab stay on input.key.
swift run veil-vmctl app-runtime-action --json --action type-unicode --window-id hwnd:0003029A --text "안녕하세요" | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
swift run veil-vmctl app-runtime-action --json --action proof-recommended | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
swift run veil-vmctl app-runtime-action --json --action proof-multi-app | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
swift run veil-vmctl app-runtime-action --json --action proof-notifications --wait-seconds 30 | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
swift run veil-vmctl app-runtime-action --json --action close --window-id hwnd:0003029A | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
swift run veil-vmctl app-runtime-action --json --action close-all | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
swift run veil-vmctl app-runtime-action --json --action quiet-when-idle | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
swift run veil-vmctl app-runtime-action --json --action stop-runtime | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
```

## App Window Proof Scenario

The app-window proof command is the strongest local bridge check before a full
manual UI run: it asks the guest agent to launch one app, validates the returned
`window.created` HWND, subscribes to that HWND's frame stream, and records the
first PNG frame metadata plus first-frame latency against the 1 second fresh /
5 second stale app-screen budget.

```bash
cd apps/mac-host
swift run veil-vmctl app-window-proof --json --app-id winapp_notepad | node ../../harness/app-window-proof/src/validate-app-window-proof.mjs
```

To keep a durable proof artifact for bug reports or release gates, pass
`--output` and validate the saved JSON as well:

```bash
cd apps/mac-host
proof="$HOME/Library/Application Support/Veil/Diagnostics/App Window Proof/notepad-proof.json"
swift run veil-vmctl app-window-proof --json --app-id winapp_notepad --output "$proof" | node ../../harness/app-window-proof/src/validate-app-window-proof.mjs
node ../../harness/app-window-proof/src/validate-app-window-proof.mjs < "$proof"
```

Run this after `guest-agent-wait` reports connected. The command does not start
or stop the VM; it only uses the forwarded guest-agent WebSocket.

## Coherence Proof Scenario

The coherence proof command is the MVP bridge check closest to the product
demo: it launches a Windows app, captures the first HWND frame, posts a click,
posts keyboard input, sends host clipboard text, and then waits for a newer
frame from the same HWND stream. The saved JSON records both initial-frame and
post-input-frame latency evidence so the release gate can separate correctness
from responsiveness regressions.

```bash
cd apps/mac-host
proof="$HOME/Library/Application Support/Veil/Diagnostics/Coherence Proof/notepad-proof.json"
swift run veil-vmctl coherence-proof --json --app-id winapp_notepad --output "$proof" | node ../../harness/coherence-proof/src/validate-coherence-proof.mjs
node ../../harness/coherence-proof/src/validate-coherence-proof.mjs < "$proof"
```

Run this after `guest-agent-wait` reports connected and before claiming the
Notepad MVP loop is usable. The command does not start or stop the VM.

## Multi-App Proof Scenario

The multi-app proof command is the Daily Use app coverage gate. It sequentially
runs the Coherence proof for Notepad, Calculator, and Paint, keeps going after
per-app failures, saves every successful proof into the diagnostics
`Coherence Proof` directory, and saves a coverage summary into
`Recommended Proof`.

```bash
cd apps/mac-host
swift run veil-vmctl multi-app-proof --json --require-complete | node ../../harness/multi-app-proof/src/validate-multi-app-proof.mjs --require-complete
swift run veil-vmctl app-runtime-status --json | node ../../harness/app-runtime-status/src/validate-app-runtime-status.mjs
```

Expected: the first command reports `coverageHealth=complete` only when all
three apps complete launch, HWND tracking, initial/post-input frame capture,
mouse/key input, and host clipboard send. The second command should then show
`proofArtifacts.multiAppProofCoverageHealth=complete`.

## MVP Proof Scenario

The MVP proof command is the one-command release gate for the first success
demo. It waits for the guest agent and, when connected, runs the Coherence proof
for Notepad.

```bash
cd apps/mac-host
proof="$HOME/Library/Application Support/Veil/Diagnostics/MVP Proof/notepad-proof.json"
swift run veil-vmctl mvp-proof --json --app-id winapp_notepad --output "$proof" --require-proved | node ../../harness/mvp-proof/src/validate-mvp-proof.mjs --require-proved
node ../../harness/mvp-proof/src/validate-mvp-proof.mjs --require-proved < "$proof"
```

Use this before claiming the MVP loop is ready on a real Windows VM. If the
agent is unavailable, the command returns recovery JSON instead of launching an
app; `--require-proved` makes the CLI exit non-zero and the harness reject that
recovery JSON as release proof. Omit `--require-proved` only when validating
recovery-report shape.

## Notification Proof Scenario

The notification proof command is the release gate for the Parallels-style
Windows notification bridge. It waits for the guest agent, requires package
identity before listening for notification evidence, and records the first
`notification.received` event that reaches the host.

```bash
cd apps/mac-host
proof="$HOME/Library/Application Support/Veil/Diagnostics/Notification Proof/notification-proof.json"
swift run veil-vmctl notification-proof --json --output "$proof" --require-proved | node ../../harness/notification-proof/src/validate-notification-proof.mjs --require-proved
node ../../harness/notification-proof/src/validate-notification-proof.mjs --require-proved < "$proof"
```

The app-shell action surface uses the same proof path:

```bash
cd apps/mac-host
swift run veil-vmctl app-runtime-action --json --action proof-notifications --wait-seconds 30 | node ../../harness/app-runtime-action/src/validate-app-runtime-action.mjs
```

## Printer Bridge Plan Scenario

The printer bridge plan command turns the current manual IPP experiment into a
reproducible setup contract. It does not claim automatic printer provisioning;
it produces the macOS sharing prerequisite, the Windows `Add-Printer -IppURL`
command, verification steps, and proof limitations that must be satisfied before
the lane can graduate beyond `manual-ipp-experiment`.

```bash
cd apps/mac-host
swift run veil-vmctl printer-bridge-plan --json --shared-printer "Office Printer" | node ../../harness/printer-bridge-plan/src/validate-printer-bridge-plan.mjs
node ../../harness/printer-bridge-plan/src/validate-printer-bridge-plan.mjs < ../../harness/printer-bridge-plan/fixtures/printer-bridge-plan.json
```

After the Windows test page exists, save metadata proof:

```bash
cd apps/mac-host
evidence="$HOME/Desktop/windows-test-page.pdf"
swift run veil-vmctl printer-bridge-proof --json --evidence "$evidence" --shared-printer "Office Printer" | node ../../harness/printer-bridge-proof/src/validate-printer-bridge-proof.mjs
node ../../harness/printer-bridge-proof/src/validate-printer-bridge-proof.mjs < "$HOME/Library/Application Support/Veil/Diagnostics/Printer Proof/printer-bridge-proof.json"
```

Use this only after sparse package identity is live and Windows notification
listener consent has been granted. While the proof command is running, trigger
a Windows toast notification from inside the guest. Without `--require-proved`,
the command returns recovery JSON for package identity, consent, or timeout
states.

## Guest Agent Wait Scenario

The guest-agent wait command is the post-install readiness gate between
"Windows desktop is visible" and "launch a Windows app as a macOS window". It
polls `VEIL_AGENT_URL` or `ws://127.0.0.1:18444` for `agent.health.response`
without starting, stopping, or mutating the VM.

For the QEMU/HVF path, `ws://127.0.0.1:18444` is the macOS side of
`hostfwd=tcp:127.0.0.1:18444-:18444`. A start that found 18444 held by another account
of the Mac forwards a free host port instead; the commands read it from that start's
launch record, and the endpoint they print is the one they used. The Windows agent itself listens inside the guest
on `0.0.0.0:18444`; a guest-local `127.0.0.1` probe only proves the process is
running inside Windows, not that the macOS host has completed the forwarding
proof.

```bash
cd apps/mac-host
swift run veil-vmctl guest-agent-wait --json --wait-seconds 30 | node ../../harness/guest-agent-wait/src/validate-guest-agent-wait.mjs
```

A connected report must point automation at `app-runtime-status` plus the
current `proofPlan` command. An unavailable report must keep the recovery path
explicit: confirm the Windows desktop is running, install `Veil Guest Agent`
from the shared media, collect the Windows-side diagnostics ZIP if needed, and
verify QEMU/HVF port forwarding.

When the host can open the QEMU `hostfwd` TCP port but `agent.health.response`
still times out, unavailable reports include `diagnostic.hostForwardProbe` with
`status: "tcpOpen"`. Treat that as a narrower transport failure: QEMU is
listening on macOS, but the guest-side WebSocket protocol is not completing.
Current recovery guidance points at `Repair Veil Agent Connectivity.cmd`, which
requests Windows administrator approval, refreshes the VeilAgent program rule
plus a TCP port rule for 18444, and restarts the agent before diagnostics ZIP
collection.

## Provider Probe Scenario

The provider probe checks the local VM runtime boundary separately from Windows boot. It should be run before real Windows installer testing so the team knows whether the machine has only Apple Virtualization available or also a local QEMU/HVF candidate.

```bash
cd apps/mac-host
swift run veil-vmctl providers --json | node ../../harness/runtime-provider-probe/src/validate-provider-output.mjs
```

The command must not launch, stop, or mutate a VM. It only reports local provider candidates.
When QEMU/HVF is detected locally, the JSON includes `executablePath` and `executableVersion`; otherwise QEMU/HVF remains a `planned` provider.

## QEMU Boot Plan Scenario

The QEMU boot plan checks the command Veil would use for an UTM-style local Windows Arm boot path. It should be run after a profile has installer media and a virtual disk, but before Veil grows a QEMU launcher.

```bash
cd apps/mac-host
swift run veil-vmctl qemu-plan --json | node ../../harness/qemu-boot-plan/src/validate-qemu-plan.mjs
```

The command must not launch QEMU, start a VM, stop a VM, or mutate local VM files. It only validates the dry-run plan shape: local provider, HVF acceleration, installer ISO as read-only cdrom media for installer boots, disk-first `order=c` for installed Windows boots, optional automatic install media, optional read-only driver media, writable NVMe system disk, NAT networking with guest-agent host forwarding, the declared `networkAdapter`/`networkDeviceArgument` pair, Cocoa display, graphics, and input devices. The default adapter is `usb-net`; bounded live probes can set `VEIL_QEMU_NETWORK_DEVICE=e1000e` or another supported candidate before generating the plan.

## QEMU Doctor Scenario

The QEMU doctor gives contributors a single readiness report before the QEMU execution layer exists.

```bash
cd apps/mac-host
swift run veil-vmctl qemu-doctor --json | node ../../harness/qemu-doctor/src/validate-qemu-doctor.mjs
```

The report includes named checks for VM profile, installer media, automatic install media, system disk, QEMU executable, Arm UEFI firmware plus writable `uefi-vars.fd`, Secure Boot candidate status, `swtpm` TPM 2.0 emulator, and HVF command plan. Blocked reports must include next actions that a contributor can follow without guessing. Secure Boot candidate status requires the UTM-style `edk2-aarch64-secure-code.fd` plus `edk2-arm-secure-vars.fd` pair, and still stays a warning until a bounded live Windows Setup smoke proves the requirement page is gone.

## QEMU Install Status Scenario

The QEMU install status command is the read-only checkpoint for persistent
Windows setup runs. It reports the local profile, boot readiness, Windows
install evidence, automatic install media freshness, the latest QEMU launch
record, the latest VM-console screenshot path, the embedded display surface,
planned 1440x900 guest framebuffer, aspect-fit scaling policy, Retina
host-rendering policy, and safe next actions. It never starts, stops, copies, or
modifies Windows media or virtual disks. The harness rejects stale
`VeilAutoInstall.iso` reports unless the next actions tell the operator to
rebuild guest tools media and relaunch Windows before relying on attached-media
guest-agent repair.

```bash
cd apps/mac-host
swift run veil-vmctl qemu-install-status --json | node ../../harness/qemu-install-status/src/validate-qemu-install-status.mjs
```

Use this before and after `qemu-capture`, `qemu-oobe-bypass`, and
`qemu-install-agent` so issue reports can point at diagnostics metadata rather
than desktop screenshots. If Veil detects the configured disk is already
attached to a running QEMU process but the current diagnostics directory has no
launch record, the report must include `runningQEMUProcess` evidence with the
PID, command line, and detected HMP/QMP socket paths before telling the
contributor to close that existing QEMU/Windows process.

## QEMU Smoke Scenario

The QEMU smoke command runs the current QEMU/HVF boot recipe headlessly for a bounded duration and classifies serial/process output.

```bash
cd apps/mac-host
swift run veil-vmctl qemu-smoke --json --seconds 120 | node ../../harness/qemu-smoke/src/validate-qemu-smoke.mjs
```

The command uses snapshot mode and records logs plus a `qemu-smoke-*.console.png` VM-console screenshot path under `~/Library/Application Support/Veil/Diagnostics/QEMU Smoke` unless `VEIL_SMOKE_OUTPUT_DIR` overrides it. It is allowed to start a local `swtpm` process, start QEMU with pflash UEFI code plus VM-local writable vars for the requested bounded duration, send bounded boot-prompt key input through QEMU's monitor, ask the monitor for a `screendump`, convert the raw frame to PNG, then terminate QEMU for classification. The current QEMU plan includes the UTM-style secure firmware pair when present, `virtio-rng-pci`, optional external driver media, and an NVMe system disk so Windows Setup can use an inbox storage driver. On July 2, 2026, the NVMe smoke reached the Korean Windows Setup disk-selection screen with `Disk 0 Unallocated Space` visible as a 128.0 GB install target, then the UEFI/GPT unattended disk recipe advanced a later smoke to the Korean `Windows 11 installing` screen at 32%; the persistent visible install reached Windows OOBE, where the current blocker is network/driver availability. Every smoke report must also include recovery `nextActions` so boot failures point to concrete ISO, firmware, device, or log checks.

## QEMU Start Scenario

`veil-vmctl qemu-start [--json] [--wait-seconds 15] [--native-display]` is the guarded persistent-launch spike for the local QEMU/HVF provider. Unlike `qemu-plan`, it starts a local QEMU process with the stored Windows Arm profile. The default starts QEMU with `-display none` plus a loopback VNC endpoint so Veil can render the console inside its own window. `--native-display` is the advanced recovery fallback that opens QEMU's Cocoa display directly. Unlike `qemu-smoke`, it is not snapshot-only; it is meant for interactive Windows setup testing after `qemu-doctor` reports ready. The optional wait window keeps the CLI alive long enough to send boot-prompt key input through QEMU's monitor, attach a QMP socket for structured recovery input on new launches, and capture the first VM-console screenshot before returning.

The macOS app's QEMU launch boundary writes process logs under `~/Library/Application Support/Veil/Diagnostics/QEMU Launch`, reports the launched PID, and records a `qemu-console-*.png` path in `qemu-launch-latest.json`. The app asks QEMU's HMP monitor to write that screenshot from the VM display, converts the raw frame to PNG, and surfaces the latest existing screenshot plus launch metadata in the Windows setup screen. New launch records also include a QMP socket path so recovery commands can use QEMU's structured `send-key` command instead of relying only on HMP `sendkey`. The evidence is the guest console frame rather than a macOS desktop capture. It still does not distribute Windows media, activation keys, QEMU binaries, or firmware.

`veil-vmctl qemu-capture [--json] [--output /path/to/console.png]` refreshes the latest launch record's VM-console screenshot through the recorded QEMU monitor socket. Use this instead of manually typing monitor commands: it sends only `screendump`, preserves the running VM, updates `qemu-launch-latest.json` when an output path is chosen, and returns a small capture record for evidence collection.

`veil-vmctl qemu-display-smoke [--json] [--wait-seconds 5]` validates the UTM-style embedded display path for the latest app-launched or default `qemu-start` QEMU session. It reads the loopback VNC endpoint from `qemu-launch-latest.json`, opens an RFB session, requests raw encoding, and retries blank or transiently unavailable framebuffer observations until the bounded wait expires. The first usable frame (or the final blank frame at timeout) is rendered to RGBA in memory and reported with its dimensions plus byte count. Use the harness validator to keep the evidence shape stable:

```bash
cd apps/mac-host
swift run veil-vmctl qemu-start --wait-seconds 15
swift run veil-vmctl qemu-display-smoke --json | node ../../harness/qemu-display-smoke/src/validate-qemu-display-smoke.mjs
```

`veil-vmctl qemu-powerdown [--json] [--wait-seconds 30]` sends the bounded
`system_powerdown` command through the latest launch record and waits for the
recorded QEMU PID to exit. On new launch records it prefers QMP; on older
records it falls back to HMP. It is the preferred way to shut down a live
visible install before relaunching with a new runtime recipe. `qemu-start`
refuses to launch a second QEMU process while the latest recorded PID is still
alive, which prevents two local QEMU processes from writing the same Windows
disk.

`veil-vmctl qemu-force-stop [--json] --i-understand-data-loss [--wait-seconds 10]`
is the last-resort recovery path when a VM cannot shut down through
`qemu-powerdown`. It sends `SIGTERM` to the latest recorded QEMU PID, waits for
exit evidence, and refuses to run without the exact acknowledgement flag. Use it
only after recording the current console state and accepting that Windows disk
writes may be interrupted.

`veil-vmctl qemu-sendkey [--json] key [key ...]` sends a bounded list of key
commands through the latest launch record. On new launches it prefers QMP
`input-send-event` key down/up payloads; on older launch records without QMP it
falls back to HMP `sendkey`. It intentionally exposes only key operations rather
than arbitrary monitor text so recovery commands cannot accidentally terminate a
live Windows VM.

`veil-vmctl qemu-type-text [--json] --text "..."` converts bounded ASCII text
into QEMU key events and sends it through the latest launch record. It is for
live recovery commands such as guest-agent install attempts when the Windows
desktop is visible but no guest agent is connected yet. It intentionally rejects
unsupported characters and long payloads; it is not a general remote shell.

When a VM profile has external driver media configured, the QEMU/HVF boot plan
selects `virtio-net-pci` unless `VEIL_QEMU_NETWORK_DEVICE` is explicitly set.
That keeps the planned NIC aligned with the virtio-win NetKVM driver folder used
by the guest repair script. Veil still treats driver media as user-provided,
read-only local input; it does not download, bundle, or redistribute virtio-win
drivers.

`veil-vmctl mark-installed [--json]` records that the selected VM disk has
reached an installed Windows desktop. It does not start, stop, or mutate the VM
disk; it only updates the local profile so later QEMU/HVF plans boot from the
system disk without requiring or attaching the Windows installer ISO. The macOS
host shell exposes the same transition as Mark Windows Installed while the
console is running and no guest-agent evidence exists yet.

`veil-vmctl qemu-install-agent [--json] [--wait-seconds 30]` is the bounded
post-desktop recovery path. It first returns without input when guest-agent
health already succeeds. Otherwise it reads the active loopback VNC frame,
wakes one blank display, requires a visible desktop, opens Run at most twice,
selects stale Run history, scans attached drives for `Veil Guest Agent\V.cmd`,
and sends the command only after Run OCR or a meaningful frame change is ready.
On QMP launch records it clicks Run's confirmation button after the typed command
has settled; keyboard-only fallback records still use Enter. `V.cmd` runs
`Repair Veil Agent Connectivity.cmd` when present and falls back to
`Install Veil Agent.cmd` for older media layouts. The repair path writes
`%LOCALAPPDATA%\Veil\Agent\logs\repair-status.json` from the elevated Windows
process; success now means the guest itself received `agent.health.response`
over `ws://127.0.0.1:18444/` and over a non-loopback Windows guest IPv4 address,
not just that TCP port 18444 opened. The JSON report includes the desktop
activation tap, Run confirmation tap, bounded key-send evidence,
`desktopReadiness`, `runReadiness`, `uacReadiness`, and the guest-agent wait
result. Local macOS Vision OCR recognizes Korean and English UI text; luminance,
modal contrast, and frame-difference metrics provide a fallback. UAC approval is
never sent unless a UAC or centered-modal observation is ready. Polling images
use stable `qemu-readiness-<phase>-latest.png` names, replacing prior evidence
instead of creating an unbounded image history. The macOS host shell uses the
same Core activation and key-sequence path for its Install Guest Agent button and
menu bar item.

`veil-vmctl qemu-display-smoke --json` reports the active VNC frame's
`visualState`, pixel metrics, bounded OCR text, latest PNG path, and the bounded
wait used to avoid classifying a boot-time blank frame prematurely. Treat this
as the authoritative embedded-display evidence. HMP `screendump` remains a
compatibility fallback because it can capture an inactive QEMU display head
after Windows switches to the VirtIO display.

`veil-vmctl qemu-click [--json] --x <0...32767> --y <0...32767>` sends a bounded
absolute left-click through QMP `input-send-event`. It is intended for
screenshot-backed OOBE recovery steps such as activating "I do not have
internet" when keyboard focus would open the driver picker instead.
`veil-vmctl qemu-oobe-bypass [--json]` is a convenience sequence for the common
Windows OOBE `Shift+F10` plus `oobe\bypassnro` recovery path. The sequence first
sends `esc` to dismiss modal driver/folder dialogs, waits for the command prompt
after `Shift+F10`, and then sends the command text. The JSON record proves what
was attempted; a fresh `qemu-capture` screenshot remains the authority for
whether Windows accepted the input. Current live evidence shows the QMP
`input-send-event` path typing into the Administrator command prompt, executing
`oobe\bypassnro`, and continuing through offline local-user setup to the Windows
11 Arm desktop.

QMP behavior follows QEMU's documented JSON monitor protocol, `send-key`, and
`input-send-event` command shapes:

- [QEMU Machine Protocol Specification](https://www.qemu.org/docs/master/interop/qmp-spec.html)
- [QEMU QMP Reference Manual](https://qemu-project.gitlab.io/qemu/interop/qemu-qmp-ref.html)

## First Scenario: Launch Notepad

```text
host -> agent.health.request
agent -> agent.health.response
host -> app.list.request
agent -> app.list.response with winapp_notepad
host -> app.launch.request for winapp_notepad
agent -> app.launch.response accepted
agent -> window.created for hwnd:0003029A
host -> window.frame.subscribe for hwnd:0003029A
agent -> window.frame event with a PNG fixture broadcast to event clients
```

The executable fake-host scenario now validates this full local loop against
`harness/fake-agent`: direct request/reply sockets launch Notepad, a separate
event socket receives the subscribed `window.frame`, and the protocol package
validates the captured frame shape.

Notepad remains the minimum MVP proof app, but the fake agent and shared
protocol acceptance helper are app-generic so Calculator and Paint can exercise
the same HWND/window bridge.

## Notepad Input Smoke Scenario

Use this scenario against either `harness/fake-agent` or a real Windows guest
agent to exercise the first app-window input loop:

```bash
cd harness/fake-host
VEIL_AGENT_URL=ws://127.0.0.1:18444 \
VEIL_SMOKE_OUTPUT_DIR="$HOME/Downloads/Veil Diagnostics/Notepad Input" \
npm run smoke:notepad-input
```

The scenario opens Notepad, waits for a subscribed `window.frame`, clicks the
mirrored HWND at a deterministic point, sends `keyDown`/`keyUp` pairs for the
configured smoke text, and waits for a later `window.frame` after input. Set
`VEIL_INPUT_TEXT` to override the default `veil` text. When
`VEIL_SMOKE_OUTPUT_DIR` is set, the smoke writes `notepad-initial-frame.png` and
`notepad-post-input-frame.png` for visual inspection. Against a real Windows
guest, the next manual assertion is that the post-input frame shows the edited
Notepad document.

## Second Scenario: Clipboard Loop Prevention

```text
host -> clipboard.text.set origin=host sequence=1
agent updates Windows clipboard
agent does not echo the same sequence back
agent -> clipboard.text.set origin=guest sequence=2
host updates macOS pasteboard
host does not echo the same sequence back
```

## Fixture Rule

Every stable protocol message gets:

- one valid fixture,
- one malformed fixture if parsing is non-trivial,
- a short note explaining the expected result.

## Harness Before Polish

The first real implementation should create the fake agent before a polished app UI. A fake agent makes the coherence window host testable while VM feasibility work continues in parallel.
