# Protocol Fixtures

These JSON files mirror the stable examples in `docs/protocol.md`.

## Current Fixtures

- `agent.health.request.json`
- `agent.health.response.json`
- `app.list.request.json`
- `app.list.response.json`
- `app.launch.request.json`
- `app.launch.response.json`
- `window.created.json`
- `window.created.popup.json`
- `window.list.request.json`
- `tools.update.request.json`
- `tools.update.response.json`
- `window.list.response.json`
- `window.updated.json`
- `window.layout.json`
- `window.crop.set.json`
- `window.move.request.json`
- `display.scale.request.json`
- `display.scale.request.restore.json`
- `display.scale.response.json`
- `window.closed.json`
- `window.frame.json`
- `window.frame.unchanged.json`
- `window.frame.subscribe.json`
- `window.frame.unsubscribe.json`
- `window.focus.request.json`
- `window.focus.response.json`
- `window.close.request.json`
- `window.close.response.json`
- `window.resize.request.json`
- `window.resize.response.json`
- `file.open.request.json`
- `file.open.response.json`
- `input.mouse.left-down.json`
- `input.mouse.pinch-zoom.json`
- `input.key.copy.json`
- `input.key.browser-back.json`
- `input.text.json`
- `input.text.composition.json`
- `input.ime.set.json`
- `host.folder.mount.request.json`
- `host.folder.mount.response.json`
- `host.folder.unmount.request.json`
- `host.folder.unmount.response.json`
- `frame.capture.strategy.set.json`
- `operation.ack.mouse-pointer.json`
- `clipboard.text.set.host.json`
- `clipboard.text.set.guest.json`
- `clipboard.image.set.host.json`
- `clipboard.image.set.guest.json`
- `clipboard.files.set.host.json`
- `clipboard.files.set.guest.json`
- `notification.listener.request.json`
- `notification.listener.response.json`
- `notification.received.json`
- `shared.folder.request.json`
- `shared.folder.response.json`
- `time.sync.request.json`
- `time.sync.response.json`
- `time.sync.repair.request.json`
- `time.sync.repair.response.json`
- `appearance.set.request.json`
- `appearance.set.response.json`
- `visual.effects.set.request.json`
- `visual.effects.set.response.json`
- `error.app_not_found.json`

## Validation Rule

`packages/protocol` now exists, and its test suite parses every fixture listed above through
`parseMessage()` plus the matching `validateXxx()` helper. Run it with:

```bash
cd packages/protocol
npm test
```

A new stable message is not done until it has a fixture here, an entry in `MessageType`, and a
validator call in `packages/protocol/test/messages.test.mjs`. Keep fixture shapes aligned with
`docs/protocol.md`.
