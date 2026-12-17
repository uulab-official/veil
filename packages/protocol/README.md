# @veil/protocol

The host/guest protocol's message types, defined once, and the JavaScript helpers the harness uses.

## The catalog

`catalog.json` lists every message type. Each entry has:

- `type`: the wire name, such as `window.focus.request`.
- `name`: the symbol name. Swift uses it with a lowercase first letter (`MessageType.windowFocusRequest`),
  C# and JavaScript as written (`MessageTypes.WindowFocusRequest`, `MessageType.WindowFocusRequest`).
- `from`: `host`, `guest`, or `either`.
- `kind`: `request` (answered by `replies`), `command` (answered by `operation.ack` when the agent
  advertises `operationAcks`), `response`, or `event`.
- `replies`: what answers a request or command.
- `unsolicited`: a guest message that is never a reply. A host connection waiting for a reply skips it.
- `summary`: one line, copied into each language's doc comment.

`protocolVersion` and `minimumProtocolVersion` are the versions this build speaks; see "Protocol version" in
`docs/protocol.md`.

## Changing it

1. Edit `catalog.json`.
2. Run `npm --prefix packages/protocol run generate`. It writes:
   - `apps/mac-host/Sources/VeilHostCore/ProtocolCatalog.generated.swift`
   - `apps/windows-agent/src/VeilAgent/MessageTypes.g.cs`
   - `packages/protocol/src/catalog.generated.mjs`
3. Add a fixture for a new type to `harness/protocol-fixtures`, and describe it in `docs/protocol.md`.

`npm --prefix packages/protocol test` fails when a generated file differs from the catalog, when a type has
no fixture, or when a fixture's type is not in the catalog. The host and agent test suites check the same
fixtures against their generated types.

Message fields are not generated yet: each language still writes its own structures, checked against the
shared fixtures.
