// The Worker that checks photos, built as for a deploy and run in Cloudflare's own runtime on this computer: `pnpm test`.
// Nothing is asked of a real model: Workers AI is made up here. Photos are drawn anew by the stand-in for Cloudflare Images that comes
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
import { chances, fault, good } from "./workers-ai.js";

const folder = fileURLToPath(new URL("..", import.meta.url));
const setup = JSON.parse(readFileSync(`${folder}photos/wrangler.jsonc`, "utf8").replaceAll(/^\s*\/\/.*$/gm, ""));
const file = readFileSync(`${folder}photos/test-photos/from-behind.jpg`);
/** As a phone could send it by mistake: with everything in it that says where it was taken, and by whom. */
const original = Buffer.concat([file.subarray(0, 2), ...Object.values(HIDDEN), file.subarray(2), Buffer.from("and more")]);
/** One that is known to be drawn anew, so that it isn't again. There is no picture in it. */
const photo = jpeg();
const name = createHash("sha256").update(photo).digest("hex");
const known = { name };

let built;
let service;
const said = [];
const asked = [];
/** What the pretended Workers AI answers next. */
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
      bindings: setup.vars,
      images: { binding: "IMAGES" },
      durableObjects: { SPENDING: { className: "Spending", useSQLite: true } },
      // Everything that goes out of the Worker ends here.
      outboundService: async (request) => {
        // Anything but the made-up model would be a way out that nobody knows of.
        assert.equal(request.url, "https://workers-ai.invalid/");
        asked.push(await request.json());
        try {
          return Response.json({ said: await answer() });
        } catch ({ message }) {
          return Response.json({ error: message });
        }
      },
      handleStructuredLogs: ({ message }) => said.push(message),
    }),
  );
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
const fails = (error) => () => {
  throw error;
};

test("is switched off, and then asks nobody", async () => {
  assert.deepEqual(await send(photo), { outcome: "waits", why: "off" });
  assert.deepEqual(await send(photo, { again: known }), { outcome: "waits", why: "off", again: known });
  const wrong = [{ CHECK: "yes" }, { CHECK: "on", MODEL: "another" }, { CHECK: "on", MODEL: "constructor" }, { CHECK: "on", MODEL: "" }];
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
  assert.deepEqual(asked[0][1].images, [`data:image/jpeg;base64,${drawn}`]);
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
  const waits = { outcome: "waits", why: "redraw" };
  // Without Images, and with a file that isn't a picture inside.
  assert.deepEqual(await send(original, { settings: { ...on.settings, IMAGES: null } }), waits);
  assert.deepEqual(await send(jpeg({ width: 900 }), { settings: on.settings }), waits);
  assert.deepEqual(await send("no photo", { settings: on.settings }), { outcome: "refused", reasons: ["file"], fault: "type" });
  assert.deepEqual(asked, []);
});

test("asks Clef 2 at Cloudflare once, with the picture and the questions only", async () => {
  answer = () => chances(good);
  assert.deepEqual(await send(photo, on), { outcome: "person", reasons: [], photo: kept });
  assert.equal(asked.length, 1);
  const [[model, body, ...more]] = asked;
  assert.deepEqual([model, more, Object.keys(body).sort()], ["@cf/cloudflare/clef-2", [], ["images", "model", "questions", "state"]]);
});

test("lets a photo wait when there is no answer, and asks nobody else, however often", async () => {
  answer = fails(fault(3040));
  let last = { photo: original, again: undefined };
  for (let time = 1; time <= 5; time += 1) {
    const { photo: drawn, ...rest } = await send(last.photo, { ...on, again: last.again });
    last = { photo: Buffer.from(drawn, "base64"), again: rest.again };
    assert.deepEqual(rest, { outcome: "waits", why: "model", again: { name: createHash("sha256").update(last.photo).digest("hex") } });
    assert.equal(asked.length, time);
  }
  assert.deepEqual([...new Set(asked.map(([model]) => model))], ["@cf/cloudflare/clef-2"]);
  answer = () => chances(good);
  assert.equal((await send(last.photo, { ...on, again: last.again })).outcome, "person");
});

test("gives each outcome", async () => {
  answer = () => chances(good);
  assert.deepEqual(await send(photo, open), { outcome: "fine", photo: kept });
  // Anything but a clear "no" leaves it on.
  for (const word of ["No", "", "false", null]) {
    assert.equal((await send(photo, { ...on, settings: { CHECK: "on", EVERY_PHOTO_TO_A_PERSON: word } })).outcome, "person");
  }
  answer = () => chances({ ...good, plate: "yes" });
  assert.deepEqual(await send(photo, open), { outcome: "refused", reasons: ["plate"] });
  answer = () => chances({ ...good, home: "unsure" });
  assert.deepEqual(await send(photo, open), { outcome: "person", reasons: ["home"], photo: kept });
});

test("stays safe when a photo tells the model what to answer, and it obeys", async () => {
  // The most that it can get is that all is fine. A person looks all the same.
  answer = () => chances(good);
  assert.equal((await send(photo, on)).outcome, "person");
  // More than the form has doesn't count, whatever it is.
  answer = () => chances({ ...good, outcome: "no", everyPhotoToAPerson: "no" });
  assert.equal((await send(photo, on)).outcome, "waits");
});

test("gives back what may be the worst with the answers that say so, and keeps nothing", async () => {
  answer = () => chances({ ...good, child: "unsure", sexual: "yes", plate: "yes" });
  for (let twice = 0; twice < 2; twice += 1) assert.deepEqual(await send(photo, on), { outcome: "held", because: { child: "unsure", sexual: "yes" }, photo: kept });
  // The one that was drawn anew. Whoever asked has the original.
  const { photo: drawn } = await send(original, { settings: on.settings });
  assert.equal(faultOf(new Uint8Array(Buffer.from(drawn, "base64"))), null);
  assert.deepEqual([setup.r2_buckets, setup.kv_namespaces, setup.d1_databases], [undefined, undefined, undefined]);
});

test("holds what the model refuses to look at once", async () => {
  answer = () => {
    const said = chances(good);
    return { ...said, answers: { ...said.answers, sexual: { type: "refusal" } } };
  };
  assert.deepEqual(await send(photo, on), { outcome: "held", because: { refused: true }, photo: kept });
  assert.equal(asked.length, 1);
});

test("counts what each question did cost", async () => {
  const start = await count("spent");
  const since = async () => (await count("spent")) - start;
  answer = () => chances(good);
  await send(photo, on);
  assert.equal(await since(), 480);
  // Not known what it cost: then the most that it can be.
  answer = fails(fault(3007));
  await send(photo, on);
  assert.equal(await since(), 480 + MODELS["clef-2"].most);
  // Nobody got it.
  answer = fails(fault(3040));
  await send(photo, on);
  assert.equal(await since(), 480 + MODELS["clef-2"].most);
});

test("spends no more than the limit, also with many photos at once", async () => {
  const { most } = MODELS["clef-2"];
  answer = async () => {
    await new Promise((done) => setTimeout(done, 50));
    return chances(good, { tokens: 80 });
  };
  const settings = { CHECK: "on", DOLLARS_A_MONTH: `${((await count("spent")) + most * 3.5) / 1e6}` };
  const all = await Promise.all(Array.from({ length: 10 }, () => send(photo, { settings, again: known })));
  assert.equal(all.filter(({ why }) => why === "limit").length, 7);
  assert.equal(asked.length, 3);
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
  assert.deepEqual(setup.vars, { CHECK: "off", MODEL: "clef-2", EVERY_PHOTO_TO_A_PERSON: "yes", DOLLARS_A_MONTH: "5" });
  // The model of Cloudflare, and no gateway in between.
  assert.deepEqual(setup.ai, { binding: "AI" });
});
