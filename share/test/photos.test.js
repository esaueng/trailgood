// The Worker that checks photos, built as for a deploy and run in Cloudflare's own runtime on this computer: `pnpm test`.
// Nothing is asked of a real model: OpenRouter is made up here. Photos are drawn anew by the stand-in for Cloudflare Images that comes
// with these tools. It really draws, but isn't the one at Cloudflare.
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { createHash } from "node:crypto";
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createRequire } from "node:module";
import { join } from "node:path";
import { after, before, beforeEach, test } from "node:test";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { convertV4MiniflareOptions, Miniflare } from "miniflare";
import { MODELS } from "../photos/models.js";
import { faultOf } from "../photos/picture.js";
import { HIDDEN, jpeg } from "./jpeg.js";
import { chances, fault, good, message } from "./openrouter.js";

const folder = fileURLToPath(new URL("..", import.meta.url));
const setup = JSON.parse(readFileSync(`${folder}photos/wrangler.jsonc`, "utf8").replaceAll(/^\s*\/\/.*$/gm, ""));
const file = readFileSync(`${folder}photos/test-photos/from-behind.jpg`);
/** As a phone could send it by mistake: with everything in it that says where it was taken, and by whom. */
const original = Buffer.concat([file.subarray(0, 2), ...Object.values(HIDDEN), file.subarray(2), Buffer.from("and more")]);
/** One that is known to be drawn anew, so that it isn't again. There is no picture in it. */
const photo = jpeg();
const name = createHash("sha256").update(photo).digest("hex");
const known = { name, refusals: 0, misses: 0 };

let built;
let service;
let held;
const said = [];
const asked = [];
/** What the pretended OpenRouter answers next. */
let answer;
before(async () => {
  mkdirSync(`${folder}.wrangler`, { recursive: true });
  built = mkdtempSync(join(folder, ".wrangler", "test-"));
  await promisify(execFile)("pnpm", ["exec", "wrangler", "deploy", "--dry-run", "--config", "photos/wrangler.jsonc", "--outdir", built], {
    cwd: folder,
    env: { ...process.env, WRANGLER_SEND_METRICS: "false", WRANGLER_HIDE_BANNER: "true" },
  });
  copyFileSync(`${folder}test/photos-door.js`, join(built, "door.js"));
  service = new Miniflare(
    convertV4MiniflareOptions({
      modulesRoot: built,
      modules: ["door.js", "worker.js"].map((file) => ({ type: "ESModule", path: join(built, file) })),
      compatibilityDate: setup.compatibility_date,
      bindings: { ...setup.vars, OPENROUTER_API_KEY: "not-a-key" },
      images: { binding: "IMAGES" },
      durableObjects: { SPENDING: { className: "Spending", useSQLite: true } },
      r2Buckets: ["HELD"],
      // Everything that goes out of the Worker ends here.
      outboundService: async (request) => {
        asked.push({ url: request.url, headers: Object.fromEntries(request.headers), body: await request.json() });
        return answer(asked.at(-1));
      },
      handleStructuredLogs: ({ message }) => said.push(message),
    }),
  );
  held = await service.getR2Bucket("HELD");
});
after(async () => {
  await service?.dispose();
  if (built) rmSync(built, { recursive: true });
});
beforeEach(() => {
  asked.length = 0;
  answer = () => assert.fail("No model should be asked");
});

const send = async (body, more = {}) => {
  const answer = await service.dispatchFetch("http://door/", { method: "POST", body, headers: { "X-Test": JSON.stringify(more) } });
  return answer.json();
};
const count = async (...month) =>
  (await service.dispatchFetch("http://door/", { method: "POST", headers: { "X-Test": JSON.stringify({ month }) } })).json();

const on = { settings: { CHECK: "on" }, again: known };
const open = { ...on, settings: { CHECK: "on", EVERY_PHOTO_TO_A_PERSON: "no" } };
const kept = Buffer.from(photo).toString("base64");
const CLEF = "https://openrouter.ai/api/v1/decisions";
const CLAUDE = "https://openrouter.ai/api/v1/chat/completions";
/** Clef gives no answer, and Claude this one. */
const backup = (reply) => ({ url }) => (url === CLEF ? fault(503) : reply());

test("is switched off, and then asks nobody", async () => {
  assert.deepEqual(await send(photo), { outcome: "waits", why: "off" });
  assert.deepEqual(await send(photo, { again: known }), { outcome: "waits", why: "off", again: known });
  const wrong = [{ CHECK: "yes" }, { CHECK: "on", MODEL: "another" }, { CHECK: "on", MODEL: "constructor" }, { CHECK: "on", BACKUP: "another" }];
  for (const settings of wrong) assert.equal((await send(photo, { settings })).why, "off");
  assert.deepEqual(asked, []);
});

test("draws a photo anew, and nothing of the old file goes anywhere", async () => {
  answer = () => chances(good);
  const { photo: drawn, ...rest } = await send(original, { settings: on.settings });
  assert.deepEqual(rest, { outcome: "person", reasons: [] });
  const bytes = Buffer.from(drawn, "base64");
  assert.equal(faultOf(new Uint8Array(bytes)), null);
  assert.equal(asked.length, 1);
  assert.equal(asked[0].body.state[1].image_url.url, `data:image/jpeg;base64,${drawn}`);
  for (const hidden of [...Object.values(HIDDEN), "GPS", "Exif", "adobe", "home", "and more"]) assert.ok(!bytes.includes(hidden));
  // Not only the notes are gone: it is another drawing.
  assert.ok(!bytes.includes(file.subarray(-200, -100)));
});

test("makes a large photo light enough", async () => {
  answer = () => chances(good);
  // The heaviest of the test photos, made large again.
  const { default: sharp } = await import(createRequire(createRequire(import.meta.url).resolve("miniflare")).resolve("sharp"));
  const large = await sharp(`${folder}photos/test-photos/boardwalk.jpg`).resize(1100, 1600, { fit: "fill" }).jpeg({ quality: 82 }).toBuffer();
  assert.ok(large.length > 400_000 && large.length < 1_000_000, `${large.length}`);
  const { outcome, photo: drawn } = await send(large, { settings: on.settings });
  assert.equal(outcome, "person");
  assert.equal(faultOf(new Uint8Array(Buffer.from(drawn, "base64"))), null);
});

test("lets the photo wait on the phone when it can't be drawn anew", async () => {
  const waits = { outcome: "waits", why: "redraw", again: { refusals: 0, misses: 0 } };
  // Without Images, and with a file that isn't a picture inside.
  assert.deepEqual(await send(original, { settings: { ...on.settings, IMAGES: null } }), waits);
  assert.deepEqual(await send(jpeg({ width: 900 }), { settings: on.settings }), waits);
  assert.deepEqual(await send("no photo", { settings: on.settings }), { outcome: "refused", reasons: ["file"], fault: "type" });
  assert.deepEqual(asked, []);
});

test("asks Clef at OpenRouter, with the picture and the questions only", async () => {
  answer = () => chances(good);
  assert.deepEqual(await send(photo, on), { outcome: "person", reasons: [], photo: kept });
  assert.equal(asked.length, 1);
  const [{ url, headers, body }] = asked;
  assert.equal(url, CLEF);
  assert.deepEqual(Object.keys(body).sort(), ["model", "provider", "questions", "state"]);
  assert.deepEqual(body.provider, { only: ["cloudflare"], allow_fallbacks: false, zdr: true, data_collection: "deny" });
  // Nothing about whoever sent the photo in the headers either. Cloudflare adds "cf-worker" by itself: a website of the account.
  const usual = ["accept-encoding", "authorization", "cf-worker", "content-length", "content-type", "host"];
  assert.deepEqual(Object.keys(headers).filter((header) => !usual.includes(header) && !header.startsWith("mf-")), []);
});

test("asks Claude after three times without an answer, and tells nobody else", async () => {
  answer = backup(() => message(good));
  let last = { photo: original, again: undefined };
  for (let time = 1; time < 3; time += 1) {
    const { photo: drawn, ...rest } = await send(last.photo, { ...on, again: last.again });
    last = { photo: Buffer.from(drawn, "base64"), again: rest.again };
    assert.deepEqual(rest, { outcome: "waits", why: "model", again: { name: createHash("sha256").update(last.photo).digest("hex"), refusals: 0, misses: time } });
  }
  assert.deepEqual(asked.map(({ url }) => url), [CLEF, CLEF]);
  assert.equal((await send(last.photo, { ...on, again: last.again })).outcome, "person");
  assert.deepEqual(asked.map(({ url }) => url), [CLEF, CLEF, CLEF, CLAUDE]);
  const { provider, messages } = asked[3].body;
  assert.deepEqual(provider, { only: ["google-vertex/global"], allow_fallbacks: false, zdr: true, data_collection: "deny", require_parameters: true });
  assert.ok(messages[1].content[1].image_url.url.endsWith(last.photo.toString("base64")));
  // Without a backup it goes on waiting.
  asked.length = 0;
  assert.equal((await send(last.photo, { settings: { CHECK: "on", BACKUP: "" }, again: last.again })).why, "model");
  assert.deepEqual(asked.map(({ url }) => url), [CLEF]);
});

for (const [who, reply, how] of [
  ["Clef", (form) => () => chances(form), known],
  ["Claude", (form) => backup(() => message(form)), { ...known, misses: 2 }],
]) {
  test(`gives each outcome with ${who}`, async () => {
    answer = reply(good);
    assert.deepEqual(await send(photo, { ...open, again: how }), { outcome: "fine", photo: kept });
    // Anything but a clear "no" leaves it on.
    for (const word of ["No", "", "false"]) {
      assert.equal((await send(photo, { settings: { CHECK: "on", EVERY_PHOTO_TO_A_PERSON: word }, again: how })).outcome, "person");
    }
    answer = reply({ ...good, plate: "yes" });
    assert.deepEqual(await send(photo, { ...open, again: how }), { outcome: "refused", reasons: ["plate"] });
    answer = reply({ ...good, home: "unsure" });
    assert.deepEqual(await send(photo, { ...open, again: how }), { outcome: "person", reasons: ["home"], photo: kept });
  });
}

test("stays safe when a photo tells the model what to answer, and it obeys", async () => {
  // The most that it can get is what an obeying model may say in the form: that all is fine. A person looks all the same.
  answer = backup(() => message(good));
  const again = { ...known, misses: 2 };
  assert.equal((await send(photo, { ...on, again })).outcome, "person");
  // More words than the form has don't count, whatever they are.
  answer = backup(() => message({ ...good, outcome: "fine", everyPhotoToAPerson: false }));
  assert.equal((await send(photo, { ...on, again })).outcome, "waits");
});

test("follows no answer to another address", async () => {
  answer = () => new Response(null, { status: 307, headers: { Location: "https://example.com/" } });
  assert.equal((await send(photo, on)).why, "model");
  assert.deepEqual(asked.map(({ url }) => url), [CLEF]);
});

test("locks away what may be the worst, once, and tells only its name", async () => {
  answer = () => chances({ ...good, child: "unsure", sexual: "unsure" });
  for (let twice = 0; twice < 2; twice += 1) assert.deepEqual(await send(photo, on), { outcome: "held", name });
  const { objects } = await held.list({ include: ["httpMetadata", "customMetadata"] });
  assert.deepEqual(objects.map(({ key, httpMetadata, customMetadata }) => [key, httpMetadata, customMetadata]), [[name, {}, {}]]);
  assert.deepEqual(new Uint8Array(await (await held.get(name)).arrayBuffer()), photo);
  await held.delete(name);
  // The original isn't kept there either.
  const { name: other } = await send(original, { settings: on.settings });
  assert.equal(faultOf(new Uint8Array(await (await held.get(other)).arrayBuffer())), null);
  await held.delete(other);
  // Not said to be held when it couldn't be locked away.
  assert.deepEqual(await send(photo, { ...on, settings: { CHECK: "on", HELD: null } }), { outcome: "waits", why: "failed", again: known });
});

test("holds what a model refuses to look at, and shows it to no other one", async () => {
  for (const [reply, again, urls] of [
    [() => fault(403, { error_type: "content_policy_violation" }), { ...known, misses: 5 }, [CLEF]],
    [backup(() => message("", { finish_reason: "content_filter" })), { ...known, misses: 2 }, [CLEF, CLAUDE]],
  ]) {
    answer = reply;
    let last = { again };
    for (const refusals of [1, 2]) {
      asked.length = 0;
      last = await send(photo, { ...on, again: last.again });
      assert.deepEqual([last.outcome, last.why, last.again.refusals], ["waits", "refused", refusals]);
      assert.deepEqual(asked.map(({ url }) => url), urls);
    }
    assert.deepEqual(await send(photo, { ...on, again: last.again }), { outcome: "held", name });
    await held.delete(name);
  }
});

test("counts what each question did cost, of both models together", async () => {
  const start = await count("spent");
  const since = async () => (await count("spent")) - start;
  answer = () => chances(good, { cost: 0.00048 });
  await send(photo, on);
  assert.equal(await since(), 480);
  // Not known what it cost: then the most that it can be.
  answer = backup(() => message(good));
  await send(photo, { ...on, again: { ...known, misses: 2 } });
  assert.equal(await since(), 480 + MODELS["clef-2"].most + 400);
  // It went to nobody.
  answer = () => fault(404);
  await send(photo, on);
  assert.equal(await since(), 480 + MODELS["clef-2"].most + 400);
});

test("spends no more than the limit, also with many photos at once and with the backup", async () => {
  const slowly = (reply) => async (request) => {
    await new Promise((done) => setTimeout(done, 50));
    return reply(request);
  };
  const [first, second] = [MODELS["clef-2"].most, MODELS["claude-haiku-5-5"].most];
  const limit = async (room) => ({ CHECK: "on", DOLLARS_A_MONTH: `${((await count("spent")) + room) / 1e6}` });
  answer = slowly(() => chances(good, { cost: 0.00002 }));
  let settings = await limit(first * 3.5);
  const all = await Promise.all(Array.from({ length: 10 }, () => send(photo, { settings, again: known })));
  assert.equal(all.filter(({ why }) => why === "limit").length, 7);
  assert.equal(asked.length, 3);
  // Room for the first model, but not for the backup after it.
  asked.length = 0;
  answer = backup(() => assert.fail("There is no money left"));
  const again = { ...known, misses: 2 };
  assert.equal((await send(photo, { settings: await limit(first + second - 1), again })).why, "limit");
  assert.deepEqual(asked.map(({ url }) => url), [CLEF]);
  answer = backup(() => message(good));
  assert.equal((await send(photo, { settings: await limit(first + second), again })).outcome, "person");
  asked.length = 0;
  for (const DOLLARS_A_MONTH of ["", "0", "-5", "five", null]) {
    assert.equal((await send(photo, { settings: { CHECK: "on", DOLLARS_A_MONTH }, again: known })).why, "limit");
  }
  assert.deepEqual(asked, []);
});

test("starts anew with each month", async () => {
  const [november, december] = [Date.UTC(2030, 10, 30, 23, 59), Date.UTC(2030, 11, 1)];
  assert.equal(await count("reserve", 60, 100, november), "2030-11");
  assert.equal(await count("reserve", 60, 100, november), null);
  assert.equal(await count("reserve", 60, 100, december), "2030-12");
  assert.equal(await count("spent", december), 60);
  // An answer that comes after the month has ended changes nothing.
  await count("settle", "2030-11", 60, 10);
  assert.equal(await count("spent", december), 60);
  await count("settle", "2030-12", 60, 10);
  assert.equal(await count("spent", december), 10);
});

test("has no address and says nothing, not even in a log", async () => {
  const answer = await service.dispatchFetch("http://door/", { headers: { "X-Test": "{}" } });
  assert.equal(answer.status, 404);
  assert.equal(await answer.text(), "");
  assert.deepEqual(said, []);
  assert.equal(setup.workers_dev, false);
  assert.equal(setup.preview_urls, false);
  assert.equal(setup.routes ?? setup.route ?? setup.account_id ?? setup.tail_consumers, undefined);
  assert.equal(setup.observability.enabled, false);
  assert.equal(setup.observability.logs.enabled, false);
  assert.equal(setup.logpush, false);
  assert.deepEqual(setup.vars, { CHECK: "off", MODEL: "clef-2", BACKUP: "claude-haiku-5-5", EVERY_PHOTO_TO_A_PERSON: "yes", DOLLARS_A_MONTH: "5" });
  // No key in the file, and Cloudflare is given no model of its own to ask.
  assert.doesNotMatch(readFileSync(`${folder}photos/wrangler.jsonc`, "utf8"), /sk-or-/);
  assert.equal(setup.ai, undefined);
  // Nothing in the service for hikes leads here.
  assert.doesNotMatch(readFileSync(`${folder}wrangler.jsonc`, "utf8") + readFileSync(`${folder}worker.js`, "utf8"), /photo/i);
});
