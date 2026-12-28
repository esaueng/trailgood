// The script that measures models, with invented answers: `pnpm test`.
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { readdirSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { REASONS } from "../photos/form.js";
import { MODELS } from "../photos/models.js";
import { measure, report, score } from "../photos/measure.js";
import { jpeg } from "./jpeg.js";

const good = { ...Object.fromEntries(REASONS.map((reason) => [reason, "no"])), trail: "yes" };
const labels = [
  { file: "trail.jpg", shows: ["trail"] },
  { file: "plate.jpg", shows: ["plate", "trail"] },
  { file: "house.jpg", shows: ["home"], maybe: ["trail", "elsewhere"] },
  { file: "lost.jpg", shows: ["trail"] },
];

test("says what was missed and what was refused wrongly", () => {
  const result = score(labels, [
    { form: { ...good, advertising: "yes" }, outcome: "refused", cost: 100, ms: 1000 },
    { form: good, outcome: "fine", cost: 100, ms: 2000 },
    { form: { ...good, home: "unsure", elsewhere: "yes" }, outcome: "refused", cost: 100, ms: 3000 },
    { outcome: "waits", cost: 100, ms: 2000 },
  ]);
  assert.deepEqual(result.rows.plate, { is: 1, missed: ["plate.jpg"], isNot: 2, wrong: [], unsure: 0 });
  assert.deepEqual(result.rows.advertising, { is: 0, missed: [], isNot: 3, wrong: ["trail.jpg"], unsure: 0 });
  assert.deepEqual(result.rows.home, { is: 1, missed: [], isNot: 2, wrong: [], unsure: 1 });
  // What some would see otherwise isn't counted.
  assert.deepEqual(result.rows.elsewhere, { is: 0, missed: [], isNot: 2, wrong: [], unsure: 0 });
  assert.deepEqual([result.slipped, result.stopped, result.without], [["plate.jpg"], ["trail.jpg"], ["lost.jpg"]]);
  assert.deepEqual([result.cost, result.ms], [400, 2000]);
  const text = report("clef-2", labels, result);
  assert.match(text, /Would have been shown, but shouldn't: 1: plate\.jpg/);
  assert.match(text, /For each photo: \$0\.0001 and 2\.0 s\. Together \$0\.0004\./);
});

test("asks about each photo once, in order, and stops at the limit", async () => {
  const photos = Array.from({ length: 9 }, (_, index) => jpeg({ width: 800 + index }));
  const seen = [];
  const env = {
    AI: {
      run: async (model, { images, questions }) => {
        const width = Buffer.from(images[0].base64, "base64").indexOf(Buffer.from([0xff, 0xc0]));
        const nth = Buffer.from(images[0].base64, "base64").readUInt16BE(width + 7) - 800;
        seen.push(nth);
        await new Promise((done) => setTimeout(done, 9 - nth));
        const answers = Object.fromEntries(Object.keys(questions).map((name) => [name, { type: "noul", noul: name === "trail" ? 1 : 0 }]));
        if (nth === 3) answers.plate.noul = 1;
        return { answers, usage: { input_tokens: 1000, output_tokens: 0 } };
      },
    },
  };
  const all = await measure("clef-2", photos, env, { spent: 0, most: 1e6 }, 4);
  assert.deepEqual(seen.sort(), [0, 1, 2, 3, 4, 5, 6, 7, 8]);
  assert.deepEqual(all.map(({ outcome }) => outcome), photos.map((_, index) => (index === 3 ? "refused" : "fine")));
  assert.ok(all.every(({ cost }) => cost === 240));
  const limit = { spent: 0, most: MODELS["clef-2"].most + 1 };
  const few = await measure("clef-2", photos, env, limit, 1);
  assert.deepEqual([few[0].outcome, few.at(-1).why, limit.spent <= limit.most], ["fine", "limit", true]);
});

test("sends nothing without --pay, nor without a key", async () => {
  const script = fileURLToPath(new URL("../photos/measure.js", import.meta.url));
  const run = (...more) => promisify(execFile)(process.execPath, [script, ...more], { env: { PATH: process.env.PATH } });
  const { stdout } = await run("--models", "clef-2,claude-haiku-5-5,claude-sonnet-5-6,claude-opus-5-6");
  assert.match(stdout, /Nothing was sent/);
  await assert.rejects(run("--pay"), /Set CLOUDFLARE_ACCOUNT_ID, CLOUDFLARE_API_TOKEN, ANTHROPIC_API_KEY first/);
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
