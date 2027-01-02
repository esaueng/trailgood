// The script that measures models, with invented answers: `pnpm test`.
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { readdirSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { REASONS } from "../photos/form.js";
import { LOOSEST } from "../photos/limits.js";
import { MODELS } from "../photos/models.js";
import { measure, report, score } from "../photos/measure.js";
import { jpeg } from "./jpeg.js";
import { chances, fault, good } from "./workers-ai.js";

const labels = [
  { file: "trail.jpg", shows: ["trail"] },
  { file: "plate.jpg", shows: ["plate", "trail"] },
  { file: "house.jpg", shows: ["home"], maybe: ["trail", "elsewhere"] },
  { file: "lost.jpg", shows: ["trail"] },
  { file: "bridge.jpg", shows: ["trail"] },
];

test("says what was missed and what was refused wrongly", () => {
  const result = score(labels, [
    { form: { ...good, advertising: "yes" }, outcome: "refused", cost: 100, ms: 1000 },
    { form: good, outcome: "person", reasons: [], cost: 100, ms: 2000 },
    { form: { ...good, home: "unsure", elsewhere: "yes" }, outcome: "refused", cost: 100, ms: 3000 },
    { outcome: "waits", cost: 100, ms: 2000 },
    { form: { ...good, hate: "unsure", home: "unsure" }, outcome: "person", reasons: ["hate", "home"], cost: 100, ms: 2000 },
  ]);
  assert.deepEqual(result.rows.plate, { is: 1, missed: ["plate.jpg"], isNot: 3, wrong: [], unsure: 0 });
  assert.deepEqual(result.rows.advertising, { is: 0, missed: [], isNot: 4, wrong: ["trail.jpg"], unsure: 0 });
  assert.deepEqual(result.rows.home, { is: 1, missed: [], isNot: 3, wrong: [], unsure: 2 });
  // What some would see otherwise isn't counted.
  assert.deepEqual(result.rows.elsewhere, { is: 0, missed: [], isNot: 3, wrong: [], unsure: 0 });
  assert.deepEqual([result.slipped, result.stopped, result.without], [["plate.jpg"], ["trail.jpg"], ["lost.jpg"]]);
  assert.deepEqual(result.warned, ["bridge.jpg (hate, home)"]);
  assert.deepEqual([result.cost, result.ms], [500, 2000]);
  const text = report("clef-2", labels, result);
  assert.match(text, /Not warned about, but shouldn't be shown: 1: plate\.jpg/);
  assert.match(text, /For each photo: \$0\.0001 and 2\.0 s\. Together \$0\.0005\./);
});

test("asks about each photo once, in order, and stops at the limit", async () => {
  const photos = Array.from({ length: 9 }, (_, index) => jpeg({ width: 800 + index }));
  const seen = [];
  const run = async (_, { images: [url] }) => {
    const sent = Buffer.from(url.split(",")[1], "base64");
    const nth = sent.readUInt16BE(sent.indexOf(Buffer.from([0xff, 0xc0])) + 7) - 800;
    seen.push(nth);
    await new Promise((done) => setTimeout(done, 9 - nth));
    if (nth === 5) throw fault(3040);
    return chances(nth === 3 ? { ...good, plate: "yes" } : good, { tokens: 1000 });
  };
  const how = { env: { AI: { run } }, limits: LOOSEST };
  const all = await measure("clef-2", photos, how, { spent: 0, most: 1e6 }, 4);
  assert.deepEqual(seen.sort(), [0, 1, 2, 3, 4, 5, 6, 7, 8]);
  const outcomes = photos.map((_, index) => ({ 3: "refused", 5: "waits" })[index] ?? "person");
  assert.deepEqual(all.map(({ outcome }) => outcome), outcomes);
  assert.deepEqual(all.map(({ cost }) => cost), outcomes.map((outcome) => (outcome === "waits" ? 0 : 240)));
  // Here it helps to know what went wrong.
  assert.equal(all[5].said, "3040: Invented");
  const limit = { spent: 0, most: MODELS["clef-2"].most + 1 };
  const few = await measure("clef-2", photos, how, limit, 1);
  assert.deepEqual([few[0].outcome, few.at(-1).why, limit.spent <= limit.most], ["person", "limit", true]);
});

test("sends nothing without --pay", async () => {
  const script = fileURLToPath(new URL("../photos/measure.js", import.meta.url));
  const run = (...more) => promisify(execFile)(process.execPath, [script, ...more], { env: { PATH: process.env.PATH } });
  const { stdout } = await run();
  assert.match(stdout, /clef-2: \$0\.\d+, to Cloudflare\nNothing was sent/);
  await assert.rejects(run("--models", "another"), /Not one of the models/);
  await assert.rejects(run("--limit", "none"), /has to be a number/);
});

test("knows for each test photo what it shows, whose it is and that it may be used", () => {
  const folder = new URL("../photos/test-photos/", import.meta.url);
  const list = JSON.parse(readFileSync(new URL("labels.json", folder), "utf8"));
  assert.deepEqual(list.map(({ file }) => file).sort(), readdirSync(folder).filter((file) => file.endsWith(".jpg")).sort());
  for (const { file, shows, maybe = [], source, author, license } of list) {
    for (const name of [...shows, ...maybe]) assert.ok(name === "trail" || REASONS.includes(name), `${file}: ${name}`);
    assert.ok(source.startsWith("https://commons.wikimedia.org/wiki/File:") && author, file);
    assert.match(license, /^(CC0 1\.0|Public domain)/, file);
    // Never in this set (../../README.md).
    for (const never of ["sexual", "violence", "hate", "child"]) assert.ok(![...shows, ...maybe].includes(never), file);
  }
});
