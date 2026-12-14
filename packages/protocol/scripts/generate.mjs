#!/usr/bin/env node
// Writes the message type lists of the Mac host (Swift), the Windows agent (C#), and the JavaScript harness
// from catalog.json, the one place message types are defined.
//
//   node scripts/generate.mjs           write the generated files
//   node scripts/generate.mjs --check   fail when a generated file differs from what the catalog gives
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join, relative } from "node:path";
import { fileURLToPath } from "node:url";

const packageDir = join(dirname(fileURLToPath(import.meta.url)), "..");
const repoRoot = join(packageDir, "..", "..");
const catalogPath = join(packageDir, "catalog.json");

export const outputs = {
  swift: join(repoRoot, "apps/mac-host/Sources/VeilHostCore/ProtocolCatalog.generated.swift"),
  csharp: join(repoRoot, "apps/windows-agent/src/VeilAgent/MessageTypes.g.cs"),
  javascript: join(packageDir, "src/catalog.generated.mjs")
};

const kinds = new Set(["request", "response", "command", "event"]);
const senders = new Set(["host", "guest", "either"]);

export function loadCatalog(path = catalogPath) {
  const catalog = JSON.parse(readFileSync(path, "utf8"));
  validateCatalog(catalog);
  return catalog;
}

export function validateCatalog(catalog) {
  const problems = [];
  if (!Number.isInteger(catalog.protocolVersion) || catalog.protocolVersion < 1) {
    problems.push("protocolVersion must be a positive integer");
  }
  if (!Number.isInteger(catalog.minimumProtocolVersion)
    || catalog.minimumProtocolVersion < 1
    || catalog.minimumProtocolVersion > catalog.protocolVersion) {
    problems.push("minimumProtocolVersion must be a positive integer no greater than protocolVersion");
  }
  const types = new Set();
  const names = new Set();
  for (const message of catalog.messages ?? []) {
    const label = message.type ?? JSON.stringify(message);
    if (!/^[a-z]+(\.[a-z]+)*$/.test(message.type ?? "")) problems.push(`${label}: type must be dotted lowercase words`);
    if (!/^[A-Z][A-Za-z]*$/.test(message.name ?? "")) problems.push(`${label}: name must be PascalCase`);
    if (types.has(message.type)) problems.push(`${label}: listed twice`);
    if (names.has(message.name)) problems.push(`${label}: name ${message.name} used twice`);
    if (!kinds.has(message.kind)) problems.push(`${label}: kind must be one of ${[...kinds].join(", ")}`);
    if (!senders.has(message.from)) problems.push(`${label}: from must be one of ${[...senders].join(", ")}`);
    if (typeof message.summary !== "string" || message.summary.length === 0) problems.push(`${label}: summary is required`);
    if (message.kind === "request" && !(message.replies?.length > 0)) problems.push(`${label}: a request lists its replies`);
    if (message.unsolicited && message.from === "host") problems.push(`${label}: only guest messages can be unsolicited`);
    types.add(message.type);
    names.add(message.name);
  }
  for (const message of catalog.messages ?? []) {
    for (const reply of message.replies ?? []) {
      if (!types.has(reply)) problems.push(`${message.type}: reply ${reply} is not in the catalog`);
    }
  }
  if (types.size === 0) problems.push("the catalog lists no messages");
  if (problems.length > 0) {
    throw new Error(`catalog.json is invalid:\n  ${problems.join("\n  ")}`);
  }
}

const header = (comment) =>
  `${comment} Generated from packages/protocol/catalog.json by packages/protocol/scripts/generate.mjs. Do not edit;\n` +
  `${comment} change the catalog and run \`npm --prefix packages/protocol run generate\`.\n`;

const lowerFirst = (name) => name[0].toLowerCase() + name.slice(1);

export function swiftSource(catalog) {
  const cases = catalog.messages
    .map((message) => `    /// ${message.summary}\n    case ${lowerFirst(message.name)} = "${message.type}"`)
    .join("\n");
  const unsolicited = catalog.messages
    .filter((message) => message.unsolicited)
    .map((message) => `.${lowerFirst(message.name)}`)
    .join(", ");
  return `${header("//")}
/// Every message type of the host/guest protocol; see \`docs/protocol.md\`.
public enum MessageType: String, Codable, Sendable, CaseIterable {
${cases}
}

public extension MessageType {
    /// A message the guest sends on its own, never as the reply to a request. A connection waiting for a
    /// reply skips it.
    var isUnsolicited: Bool {
        switch self {
        case ${unsolicited}:
            true
        default:
            false
        }
    }
}

/// The protocol versions this build speaks.
public enum VeilProtocol {
    /// The version this build sends.
    public static let version = ${catalog.protocolVersion}
    /// The oldest version this build still understands.
    public static let minimumVersion = ${catalog.minimumProtocolVersion}

    /// Whether a peer that reports \`version\` can be served. Each side turns away a peer older than its own
    /// minimum; the newer side of a pair speaks the older side's version.
    public static func acceptsPeer(_ version: Int) -> Bool {
        version >= minimumVersion
    }
}
`;
}

export function csharpSource(catalog) {
  const constants = catalog.messages
    .map((message) => `    /// <summary>${escapeXml(message.summary)}</summary>\n    public const string ${message.name} = "${message.type}";`)
    .join("\n");
  const all = catalog.messages.map((message) => `        ${message.name},`).join("\n");
  return `${header("//")}
namespace Veil.Agent;

/// <summary>Every message type of the host/guest protocol; see <c>docs/protocol.md</c>.</summary>
public static class MessageTypes
{
${constants}

    public static readonly IReadOnlyList<string> All =
    [
${all}
    ];
}

/// <summary>The protocol versions this build speaks.</summary>
public static class ProtocolVersions
{
    /// <summary>The version this build sends.</summary>
    public const int Current = ${catalog.protocolVersion};

    /// <summary>The oldest version this build still understands.</summary>
    public const int Minimum = ${catalog.minimumProtocolVersion};

    /// <summary>
    /// Whether a peer that reports <paramref name="version"/> can be served. Each side turns away a peer older
    /// than its own minimum; the newer side of a pair speaks the older side's version.
    /// </summary>
    public static bool AcceptsPeer(int version) => version >= Minimum;
}
`;
}

export function javascriptSource(catalog) {
  const entries = catalog.messages.map((message) => `  ${message.name}: "${message.type}"`).join(",\n");
  const records = catalog.messages
    .map((message) => `  Object.freeze(${JSON.stringify(message)})`)
    .join(",\n");
  return `${header("//")}
export const PROTOCOL_VERSION = ${catalog.protocolVersion};
export const MINIMUM_PROTOCOL_VERSION = ${catalog.minimumProtocolVersion};

export const MessageType = Object.freeze({
${entries}
});

export const MESSAGE_CATALOG = Object.freeze([
${records}
]);
`;
}

function escapeXml(text) {
  return text.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;");
}

export function generatedFiles(catalog = loadCatalog()) {
  return [
    [outputs.swift, swiftSource(catalog)],
    [outputs.csharp, csharpSource(catalog)],
    [outputs.javascript, javascriptSource(catalog)]
  ];
}

function readOrEmpty(path) {
  try {
    return readFileSync(path, "utf8");
  } catch {
    return "";
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const check = process.argv.includes("--check");
  const stale = [];
  for (const [path, contents] of generatedFiles()) {
    if (readOrEmpty(path) === contents) continue;
    if (check) {
      stale.push(relative(repoRoot, path));
    } else {
      writeFileSync(path, contents);
      console.log(`wrote ${relative(repoRoot, path)}`);
    }
  }
  if (stale.length > 0) {
    console.error(
      `These files do not match packages/protocol/catalog.json:\n  ${stale.join("\n  ")}\n` +
      "Run `npm --prefix packages/protocol run generate` and commit the result."
    );
    process.exit(1);
  }
}
