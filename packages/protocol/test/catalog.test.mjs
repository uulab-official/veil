import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import { resolve } from "node:path";
import test from "node:test";
import { generatedFiles, loadCatalog } from "../scripts/generate.mjs";
import { MESSAGE_CATALOG, MessageType, parseMessage } from "../src/messages.mjs";

const fixtures = resolve(import.meta.dirname, "../../../harness/protocol-fixtures");

async function allFixtures() {
  const names = (await readdir(fixtures)).filter((name) => name.endsWith(".json")).sort();
  return Promise.all(names.map(async (name) => [name, JSON.parse(await readFile(resolve(fixtures, name), "utf8"))]));
}

test("the Swift, C#, and JavaScript type lists match catalog.json", async () => {
  for (const [path, expected] of generatedFiles(loadCatalog())) {
    const actual = await readFile(path, "utf8").catch(() => "");
    assert.equal(actual, expected, `${path} is stale; run \`npm --prefix packages/protocol run generate\``);
  }
});

test("every message type has a fixture, and every fixture's type is in the catalog", async () => {
  const types = new Set(MESSAGE_CATALOG.map((message) => message.type));
  const covered = new Set();
  for (const [name, fixture] of await allFixtures()) {
    assert.ok(types.has(fixture.type), `${name} has type ${fixture.type}, which catalog.json does not list`);
    covered.add(fixture.type);
  }
  const missing = [...types].filter((type) => !covered.has(type));
  assert.deepEqual(missing, [], "add a fixture to harness/protocol-fixtures for each of these");
});

test("every fixture parses", async () => {
  for (const [name, fixture] of await allFixtures()) {
    const result = parseMessage(fixture);
    assert.ok(result.ok, `${name}: ${JSON.stringify(result.error)}`);
  }
});

test("MessageType is the catalog's list", () => {
  assert.deepEqual(
    Object.values(MessageType),
    MESSAGE_CATALOG.map((message) => message.type)
  );
});
