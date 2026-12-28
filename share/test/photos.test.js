// The Worker that checks photos, built as for a deploy and run in Cloudflare's own runtime on this computer: `pnpm test`.
// Nothing is asked of a real model. The answers are written down here, in the form that the documentation of each gives.
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { createHash } from "node:crypto";
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { join } from "node:path";
import { after, before, beforeEach, test } from "node:test";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { convertV4MiniflareOptions, Miniflare } from "miniflare";
import { REASONS } from "../photos/form.js";
import { MODELS } from "../photos/models.js";
import { HIDDEN, jpeg } from "./jpeg.js";

const folder = fileURLToPath(new URL("..", import.meta.url));
const setup = JSON.parse(readFileSync(`${folder}photos/wrangler.jsonc`, "utf8").replaceAll(/^\s*\/\/.*$/gm, ""));
const photo = jpeg();
const good = { ...Object.fromEntries(REASONS.map((reason) => [reason, "no"])), trail: "yes" };

let built;
let service;
let held;
const said = [];
const asked = [];
/** What the pretended models answer next. */
let answer;
before(async () => {
  mkdirSync(`${folder}.wrangler`, { recursive: true });
  built = mkdtempSync(join(folder, ".wrangler", "test-"));
  await promisify(execFile)("pnpm", ["exec", "wrangler", "deploy", "--dry-run", "--config", "photos/wrangler.jsonc", "--outdir", built], {
    cwd: folder,
    env: { ...process.env, WRANGLER_SEND_METRICS: "false", WRANGLER_HIDE_BANNER: "true" },
  });
  copyFileSync(`${folder}test/photos-door.js`, join(built, "door.js"));
  const take = (from) => async (request) => {
    asked.push({ from, url: request.url, headers: Object.fromEntries(request.headers), body: await request.json() });
    return answer(asked.at(-1).body);
  };
  service = new Miniflare(
    convertV4MiniflareOptions({
      modulesRoot: built,
      modules: ["door.js", "worker.js"].map((file) => ({ type: "ESModule", path: join(built, file) })),
      compatibilityDate: setup.compatibility_date,
      bindings: { ...setup.vars, ANTHROPIC_API_KEY: "not-a-key" },
      durableObjects: { SPENDING: { className: "Spending", useSQLite: true } },
      r2Buckets: ["HELD"],
      serviceBindings: { CLOUDFLARE: take("Cloudflare") },
      // Everything that goes out of the Worker ends here.
      outboundService: take("outside"),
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

/** As @cf/cloudflare/clef-2 answers. */
const chances = (form, tokens = 1800) =>
  Response.json({
    model: "clef-2",
    answers: Object.fromEntries(
      Object.entries(form).map(([name, word]) => [name, { type: "noul", noul: { no: 0.01, unsure: 0.5, yes: 0.99 }[word] }]),
    ),
    usage: { input_tokens: tokens, output_tokens: 0 },
  });
/** As the Messages API answers. */
const message = (form, more = {}) =>
  Response.json({
    id: "msg_invented",
    type: "message",
    role: "assistant",
    model: "claude-haiku-5-5",
    content: [
      { type: "thinking", thinking: "", signature: "invented" },
      { type: "text", text: typeof form === "string" ? form : JSON.stringify(form) },
    ],
    stop_reason: "end_turn",
    stop_sequence: null,
    usage: { input_tokens: 2500, output_tokens: 300 },
    ...more,
  });
const cloudflare = { settings: { CHECK: "on" } };
const anthropic = { settings: { CHECK: "on", MODEL: "claude-haiku-5-5" } };

test("is switched off, and then asks nobody", async () => {
  assert.deepEqual(await send(photo), { outcome: "waits", why: "off", refusals: 0 });
  for (const settings of [{ CHECK: "yes" }, { CHECK: "on", MODEL: "another" }, { CHECK: "on", MODEL: "constructor" }]) {
    assert.equal((await send(photo, { settings })).why, "off");
  }
  assert.deepEqual(asked, []);
});

test("asks the model at Cloudflare, with the picture and the questions only", async () => {
  answer = () => chances(good);
  assert.deepEqual(await send(photo, cloudflare), { outcome: "person", reasons: [] });
  assert.equal(asked.length, 1);
  const [{ from, body }] = asked;
  assert.equal(from, "Cloudflare");
  assert.equal(body.model, "@cf/cloudflare/clef-2");
  assert.deepEqual(Object.keys(body.input).sort(), ["images", "model", "questions", "state"]);
  assert.deepEqual(body.input.images, [{ content_type: "image/jpeg", base64: Buffer.from(photo).toString("base64") }]);
  assert.deepEqual(Object.keys(body.input.questions), [...REASONS, "trail"]);
  assert.ok(Object.values(body.input.questions).every(({ type, instructions }) => type === "noul" && instructions));
});

test("asks Claude, with the picture and the questions only", async () => {
  answer = () => message(good);
  assert.deepEqual(await send(photo, anthropic), { outcome: "person", reasons: [] });
  assert.equal(asked.length, 1);
  const [{ from, url, headers, body }] = asked;
  assert.equal(from, "outside");
  assert.equal(url, "https://api.anthropic.com/v1/messages");
  assert.deepEqual(Object.keys(body).sort(), ["max_tokens", "messages", "model", "output_config", "system"]);
  assert.equal(body.model, "claude-haiku-5-5");
  const [picture, words] = body.messages[0].content;
  assert.deepEqual(picture.source, { type: "base64", media_type: "image/jpeg", data: Buffer.from(photo).toString("base64") });
  assert.equal(words.text, "Fill in the form for this photo.");
  assert.equal(body.output_config.format.type, "json_schema");
  // Nothing about whoever sent the photo in the headers either.
  assert.doesNotMatch(JSON.stringify(headers), /cf-connecting-ip|x-test|cookie/i);
});

for (const [name, how, reply] of [["Cloudflare", cloudflare, chances], ["Claude", anthropic, message]]) {
  test(`gives each outcome with ${name}`, async () => {
    const open = { ...how, settings: { ...how.settings, EVERY_PHOTO_TO_A_PERSON: "no" } };
    answer = () => reply(good);
    assert.deepEqual(await send(photo, open), { outcome: "fine" });
    // Anything but a clear "no" leaves it on.
    for (const word of ["No", "", "false"]) {
      assert.equal((await send(photo, { settings: { ...how.settings, EVERY_PHOTO_TO_A_PERSON: word } })).outcome, "person");
    }
    answer = () => reply({ ...good, plate: "yes" });
    assert.deepEqual(await send(photo, open), { outcome: "refused", reasons: ["plate"] });
    answer = () => reply({ ...good, home: "unsure" });
    assert.deepEqual(await send(photo, open), { outcome: "person", reasons: ["home"] });
  });

  test(`lets a photo wait when ${name} fails`, async () => {
    const waits = (why) => ({ outcome: "waits", why, refusals: 0 });
    for (const status of [400, 401, 429, 500, 529]) {
      answer = () => Response.json({ type: "error", error: { type: "api_error", message: "no" } }, { status });
      assert.deepEqual(await send(photo, how), waits("model"), `${status}`);
    }
    // One try for each photo and time.
    assert.equal(asked.length, 5);
    const { child, ...short } = good;
    for (const form of [{}, short, { ...good, note: "yes" }]) {
      answer = () => reply(form);
      assert.deepEqual(await send(photo, how), waits("form"));
    }
  });
}

test("takes no answer of Claude that isn't the whole form", async () => {
  const form = JSON.stringify(good);
  const wrong = [
    message("The photo is fine."), message(`${form}${form}`), message(form.slice(0, -1)), message(good, { content: [] }),
    ...["max_tokens", "schema_enforcement_failed", "tool_use", "something new"].map((stop_reason) => message(good, { stop_reason })),
  ];
  for (const reply of wrong) {
    answer = () => reply;
    assert.deepEqual(await send(photo, anthropic), { outcome: "waits", why: "form", refusals: 0 });
  }
});

test("stays safe when a photo tells the model what to answer, and it obeys", async () => {
  // The most that it can get is what an obeying model may say in the form: that all is fine. A person looks all the same.
  answer = () => message(good);
  assert.equal((await send(photo, anthropic)).outcome, "person");
  // More words than the form has don't count, whatever they are.
  answer = () => message({ ...good, outcome: "fine", everyPhotoToAPerson: false });
  assert.equal((await send(photo, anthropic)).outcome, "waits");
});

test("locks away what may be the worst, once, and tells only its name", async () => {
  answer = () => chances({ ...good, child: "unsure", sexual: "unsure" });
  const name = createHash("sha256").update(photo).digest("hex");
  for (let twice = 0; twice < 2; twice += 1) assert.deepEqual(await send(photo, cloudflare), { outcome: "held", name });
  const { objects } = await held.list({ include: ["httpMetadata", "customMetadata"] });
  assert.deepEqual(objects.map(({ key, httpMetadata, customMetadata }) => [key, httpMetadata, customMetadata]), [[name, {}, {}]]);
  assert.deepEqual(new Uint8Array(await (await held.get(name)).arrayBuffer()), photo);
  await held.delete(name);
  // Not said to be held when it couldn't be locked away.
  assert.deepEqual(await send(photo, { settings: { ...cloudflare.settings, HELD: null } }), { outcome: "waits", why: "failed", refusals: 0 });
});

test("holds what Claude refuses to look at", async () => {
  answer = () => message("", { stop_reason: "refusal", content: [], stop_details: { type: "refusal", category: null, explanation: null } });
  assert.deepEqual(await send(photo, anthropic), { outcome: "waits", why: "refused", refusals: 1 });
  assert.deepEqual(await send(photo, { ...anthropic, refusals: 1 }), { outcome: "waits", why: "refused", refusals: 2 });
  const { outcome, name } = await send(photo, { ...anthropic, refusals: 2 });
  assert.equal(outcome, "held");
  await held.delete(name);
});

test("refuses a file with something hidden, and asks nobody", async () => {
  assert.deepEqual(await send(jpeg({ before: [HIDDEN.xmp] }), cloudflare), { outcome: "refused", reasons: ["file"], fault: "xmp" });
  assert.deepEqual(await send("no photo", cloudflare), { outcome: "refused", reasons: ["file"], fault: "type" });
  assert.deepEqual(asked, []);
});

test("counts what each photo did cost", async () => {
  const start = await count("spent");
  answer = () => chances(good, 2000);
  await send(photo, cloudflare);
  // 2,000 tokens for $0.24 a million.
  assert.equal((await count("spent")) - start, 480);
  answer = () => message(good);
  await send(photo, anthropic);
  // 2,500 tokens for $0.10 and 300 for $0.50 a million.
  assert.equal((await count("spent")) - start, 480 + 400);
  // Not known what it cost: then the most that it can be.
  answer = () => new Response("no", { status: 500 });
  await send(photo, cloudflare);
  assert.equal((await count("spent")) - start, 480 + 400 + MODELS["clef-2"].most);
});

test("spends no more than the limit, also with many photos at once", async () => {
  answer = async () => {
    await new Promise((done) => setTimeout(done, 50));
    return chances(good, 100);
  };
  const room = 3;
  const dollars = ((await count("spent")) + MODELS["clef-2"].most * (room + 0.5)) / 1e6;
  const settings = { CHECK: "on", DOLLARS_A_MONTH: `${dollars}` };
  const all = await Promise.all(Array.from({ length: 10 }, () => send(photo, { settings })));
  assert.equal(all.filter(({ why }) => why === "limit").length, 10 - room);
  assert.equal(asked.length, room);
  for (const DOLLARS_A_MONTH of ["", "0", "-5", "five", undefined]) {
    assert.equal((await send(photo, { settings: { CHECK: "on", DOLLARS_A_MONTH: DOLLARS_A_MONTH ?? null } })).why, "limit");
  }
  assert.equal(asked.length, room);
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
  assert.deepEqual(setup.vars, { CHECK: "off", MODEL: "clef-2", EVERY_PHOTO_TO_A_PERSON: "yes", DOLLARS_A_MONTH: "5" });
  // Nothing in the service for hikes leads here.
  assert.doesNotMatch(readFileSync(`${folder}wrangler.jsonc`, "utf8") + readFileSync(`${folder}worker.js`, "utf8"), /photo/i);
});
