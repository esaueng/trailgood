// The modules of ../../share/review as the page runs them, through the real Worker: lines, maps in pieces, comparing, finishing, drawing.
// And `pnpm take` with what comes of it.
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { after, before, test } from "node:test";
import { isMark, MARK } from "../../share/hike.js";
import { Session } from "../../share/review/session.js";
import { inStorage, mapServer, nameOf, sent, way } from "../../share/test/review-world.js";
import { PIECE } from "../files.js";
import { ask, get } from "../pages/ask.js";
import { BrowserMaps } from "../pages/browser-maps.js";
import { askedFor } from "../pages/drawn.js";
import { opened } from "../pages/public-files.js";
import { Sent } from "../pages/sent.js";
import { remove } from "../drawings.js";
import { take } from "../take.js";
import { REMOVED } from "../taken.js";
import { newKey, ORIGIN, SECRETS, start, token } from "../try/world.js";

const key = newKey("one");
const real = globalThis.fetch;
const addresses = [];
const ranges = [];
/** How long the questions of the page for a piece are, and the answers to them. */
const pieces = [];
let maps;
let site;
let hikes;
let own;
before(async () => {
  maps = await mapServer({
    trails: [{ id: "north", name: "North trail", line: way([-2000, 500], [2000, 500]) }],
    roads: [{ kind: "path", line: way([-2000, -500], [2000, -500]) }],
    regions: 4,
  });
  site = await start({
    outside: async (request) => {
      if (request.url.startsWith(`https://${SECRETS.ACCESS_TEAM}/`)) return Response.json({ keys: [key.jwk] });
      const name = request.url.replace("https://data.trailgood.app/app-files/", "");
      const file = maps.files.get(name);
      addresses.push(name);
      if (!file) return new Response("", { status: 404 });
      const range = /^bytes=(\d+)-(\d+)$/.exec(request.headers.get("Range"));
      if (!range) return new Response(file);
      const part = file.subarray(Number(range[1]), Number(range[2]) + 1);
      ranges.push({ name, size: part.length, asked: range[0].length });
      return new Response(part, { status: 206, headers: { "Content-Range": `bytes ${Number(range[1])}-${Number(range[1]) + part.length - 1}/${file.length}` } });
    },
  });
  [hikes, own] = await Promise.all([site.getR2Bucket("HIKES"), site.getR2Bucket("OWN")]);
  // As the browser would ask.
  globalThis.fetch = (path, options = {}) => {
    assert.ok(path.startsWith("/api/"));
    assert.equal(options.cache, "no-store");
    const answer = site.dispatchFetch(ORIGIN + path, {
      method: options.method,
      body: options.body,
      headers: { ...options.headers, ...(options.method === "POST" && { Origin: ORIGIN }), "Sec-Fetch-Site": "same-origin", "Cf-Access-Jwt-Assertion": token(key) },
    });
    if (path === "/api/files/piece") pieces.push(answer.then((one) => ({ asked: options.body.length, headers: JSON.stringify([...one.headers].filter(([name]) => name !== "date")) })));
    return answer;
  };
});
after(async () => {
  globalThis.fetch = real;
  await Promise.all([site.dispose(), maps.close()]);
});

const NEW = [[-600, 0], [0, 40], [600, 0]];
const near = (off) => inStorage(sent(way(...NEW.map(([x, y]) => [x, y + off]))));
const put = (number, text) => hikes.put(`v1/${nameOf(number)}.json`, text);
const textOf = async (number) => (await hikes.get(`v1/${nameOf(number)}.json`)).text();
const begin = async () => {
  const session = new Session({ storage: new Sent(), maps: new BrowserMaps({ keys: maps.keys }), save: (draft) => get("/api/drawings/save", askedFor(draft)) });
  await session.start();
  assert.equal(session.problem, null);
  return session;
};

test("lines are compared in the browser, and only what is near them is fetched", async () => {
  await Promise.all([put(1, near(0)), put(2, near(4)), put(3, inStorage(sent(way([-900, 502], [900, 498])))), put(4, inStorage(sent(way([-900, -502], [900, -498])))), put(5, MARK)]);
  const session = await begin();
  const { places, nothingNew, waiting } = session.overview();
  assert.equal(waiting, 4);
  assert.equal(nothingNew.length, 2);
  assert.equal(places.length, 1);
  assert.equal(places[0].same, 2);
  // The far regions aren't touched, and no address has more in it than the name of a file.
  assert.ok(addresses.every((name) => name === "index-1.json" || /^(trails|basemap)-here-[0-9a-f]{16}\./.test(name)), addresses.join());
  assert.ok((await session.tile("here", 15, ...[Math.floor(((-84.7 + 180) / 360) * 2 ** 15), 11_892])) !== undefined);
});

test("every piece of a map is of one size, also the last, and the page puts them together right", async () => {
  const bytes = 2.3 * PIECE;
  const file = Buffer.alloc(Math.round(bytes));
  for (let index = 0; index < file.length; index += 4) file.writeUInt32LE((index * 2_654_435_761) >>> 0, Math.min(index, file.length - 4));
  const small = file.subarray(0, 5000);
  const named = (letter) => `basemap-test-${letter.repeat(16)}.pmtiles`;
  maps.files.set(named("a"), file).set(named("b"), small);
  const source = (name, data) => new BrowserMaps({ keys: maps.keys }).source({ name: "Test", basemap: { name, bytes: data.length } });
  const end = file.length;
  const last = end - PIECE;
  const places = [[0, 10], [PIECE - 5, 10], [last - 5, 10], [2 * PIECE - 5, 10], [2 * PIECE, 100], [end - 7, 7], [end - 7, 50], [0, end], [PIECE, PIECE], [end + 5, 3]];
  ranges.length = pieces.length = 0;
  // Each from the beginning, so that it asks for each piece that it needs.
  for (const [offset, length] of places) {
    const read = Buffer.from(await (await source(named("a"), file)).read(offset, length));
    assert.ok(read.equals(file.subarray(offset, offset + length)), `${length} bytes at ${offset}`);
  }
  assert.ok(ranges.length >= places.length);
  assert.deepEqual([...new Set(ranges.map(({ size }) => size))], [PIECE]);
  // Nor does a question, or a header of an answer, differ.
  assert.equal(new Set(ranges.map(({ asked }) => asked)).size, 1);
  assert.equal(new Set((await Promise.all(pieces)).map((one) => JSON.stringify(one))).size, 1);
  // A map smaller than a piece comes whole.
  ranges.length = 0;
  assert.ok(Buffer.from(await (await source(named("b"), small)).read(4000, 2000)).equals(small.subarray(4000)));
  assert.deepEqual(ranges.map(({ size }) => size), [5000]);
});

test("finishing puts marks, and a line that changed meanwhile is left alone", async () => {
  const session = await begin();
  const { places, nothingNew } = session.overview();
  assert.deepEqual(await session.finish(nothingNew), { finished: 2, unsure: 0, left: 0, problems: [] });
  assert.ok(isMark(await textOf(3)) && isMark(await textOf(4)));
  const changed = near(9);
  await put(1, changed);
  await put(2, MARK);
  const result = await session.finish(places[0].lines);
  assert.deepEqual([result.finished, result.left], [1, 1]);
  assert.equal(await textOf(1), changed);
  assert.equal(await textOf(2), MARK);
});

/** As `Cloudflare` of ../../share/review/storage.js gives them. It can write only without a condition. */
const folderOf = (bucket, folder) => ({
  list: async () => (await bucket.list({ prefix: folder })).objects.map(({ key, size }) => ({ key, size })),
  get: async (id) => (await bucket.get(`${folder}${id}.json`))?.text() ?? null,
  put: async (id, text) => void (await bucket.put(`${folder}${id}.json`, text)),
});
const storageOf = (bucket) => ({ drawings: folderOf(bucket, "drawings/"), taken: folderOf(bucket, "taken/") });
const checkoutOf = () => {
  const checkout = mkdtempSync(`${tmpdir()}/trailgood-take-`);
  for (const folder of ["surveys", "hikes"]) mkdirSync(`${checkout}/${folder}`);
  return checkout;
};
const clear = async () => {
  for (const { key: name } of (await own.list()).objects) await own.delete(name);
};
const post = async (path, body) => (await ask(path, body, [404, 409])).status;
const SURVEY = { name: "Ridge path", parts: [way([-600, 10], [600, 10])], accuracy: 15, source: "https://www.example.com/map", owner: "Park", title: "map", dated: "2024", terms: "Public domain" };
const seen = async (id) => {
  const answer = await ask("/api/drawings/read", { id });
  return { etag: answer.headers.get("TrailGood-Etag"), ...(await answer.json()) };
};

test("a drawing goes from the page into a checkout of the trail data, once, and no sent line with it", async () => {
  await Promise.all([put(1, near(0)), put(2, near(4))]);
  const session = await begin();
  const drawn = { name: "2nd path", parts: [way([-600, 10], [600, 10])], accuracy: 15, alsoShown: null, corrects: null };
  const { id } = await session.saveDraft(session.overview().places[0].id, drawn);
  assert.match(id, /^[0-9a-f]{16}$/);

  const checkout = mkdtempSync(`${tmpdir()}/trailgood-take-`);
  const storage = storageOf(own);
  try {
    await assert.rejects(take(storage, checkout), /isn't a checkout/);
    mkdirSync(`${checkout}/surveys`);
    mkdirSync(`${checkout}/hikes`);
    await own.put(`drawings/${"f".repeat(16)}.json`, JSON.stringify({ format: 1, saved: "", draft: { kind: "field_report", features: [] } }));
    const told = [];
    const tell = (words) => told.push(words);
    assert.equal(await take(storage, checkout, { look: true, tell }), 1);
    assert.deepEqual(readdirSync(`${checkout}/surveys`), []);
    const before = await storage.drawings.get(id);
    assert.equal(await take(storage, checkout, { tell }), 1);
    assert.deepEqual(readdirSync(`${checkout}/surveys`), ["trail-2nd-path.geojson"]);
    assert.ok(told.includes("A drawing can't be read. Nothing was done with it."));
    const file = JSON.parse(readFileSync(`${checkout}/surveys/trail-2nd-path.geojson`));
    assert.equal(file.kind, "field_report");
    for (const number of [1, 2]) for (const [lat, lon] of JSON.parse(await textOf(number)).pieces[0]) assert.ok(!JSON.stringify(file).includes(`[${lon},${lat}]`));
    // The drawing itself is as it was, and what is beside it says the rest.
    assert.equal(await storage.drawings.get(id), before);
    const taken = await seen(id);
    assert.deepEqual([taken.state, taken.file], ["taken", "surveys/trail-2nd-path.geojson"]);
    assert.equal(await take(storage, checkout), 0);
    // Cut off after the file: the same file, not a second one.
    await own.delete(`taken/${id}.json`);
    assert.equal((await seen(id)).state, "ready");
    assert.equal(await take(storage, checkout), 1);
    assert.equal(readdirSync(`${checkout}/surveys`).length, 1);
    writeFileSync(`${checkout}/surveys/trail-2nd-path.geojson`, "{}");
    await own.delete(`taken/${id}.json`);
    await take(storage, checkout);
    assert.equal(readFileSync(`${checkout}/surveys/trail-2nd-path.geojson`, "utf8"), "{}");
  } finally {
    rmSync(checkout, { recursive: true });
  }
});

test("a drawing that is saved in the very moment it is taken is never lost, and is still ready", async () => {
  await clear();
  const checkout = checkoutOf();
  try {
    const { id } = await get("/api/drawings/save", { kind: "source", drawn: SURVEY });
    const { etag } = await seen(id);
    const storage = storageOf(own);
    // After everything the command reads, and right before the first thing it writes, wherever that is.
    let saved;
    for (const folder of Object.values(storage)) {
      const { put: write } = folder;
      folder.put = async (...given) => {
        saved ??= await post("/api/drawings/save", { kind: "source", drawn: { ...SURVEY, name: "Ridge path, west" }, id, etag });
        return write(...given);
      };
    }
    const told = [];
    assert.equal(await take(storage, checkout, { tell: (words) => told.push(words) }), 0);
    assert.equal(saved, 200);
    const now = await seen(id);
    assert.equal(now.draft.features[0].properties.name, "Ridge path, west");
    assert.equal(now.state, "ready");
    assert.match(told.at(-1), /^Ridge path was just changed on the site\. Delete surveys\/ridge-path\.geojson/);
    // The next run takes it, and says what is left of the one before.
    told.length = 0;
    assert.equal(await take(storageOf(own), checkout, { tell: (words) => told.push(words) }), 1);
    assert.ok(told.some((words) => /after it was taken as surveys\/ridge-path\.geojson/.test(words)));
    assert.equal((await seen(id)).file, "surveys/ridge-path-west.geojson");
  } finally {
    rmSync(checkout, { recursive: true });
  }
});

test("the command never writes a drawing", async () => {
  await clear();
  const checkout = checkoutOf();
  try {
    await get("/api/drawings/save", { kind: "source", drawn: SURVEY });
    const storage = storageOf(own);
    storage.drawings.put = () => assert.fail("a drawing was written");
    assert.equal(await take(storage, checkout), 1);
  } finally {
    rmSync(checkout, { recursive: true });
  }
});

test("removing leaves alone what was saved in another tab right before", async () => {
  await clear();
  const { id } = await get("/api/drawings/save", { kind: "source", drawn: SURVEY });
  const { etag } = await seen(id);
  // Everything that the removing reads says that nothing has changed, and then the other tab saves.
  let saved;
  const late = (name) => async (...given) => {
    saved ??= await post("/api/drawings/save", { kind: "source", drawn: { ...SURVEY, name: "Newer path" }, id, etag });
    return own[name](...given);
  };
  const racing = { head: (key) => own.head(key), get: (key) => own.get(key), put: late("put"), delete: late("delete") };
  await assert.rejects(remove(racing, { id, etag }), /changed meanwhile/);
  assert.equal(saved, 200);
  assert.equal((await seen(id)).draft.features[0].properties.name, "Newer path");
});

test("what was removed is nowhere, can't come back, and isn't taken", async () => {
  await clear();
  const checkout = checkoutOf();
  try {
    const { id } = await get("/api/drawings/save", { kind: "source", drawn: SURVEY });
    assert.equal(await take(storageOf(own), checkout), 1);
    const { etag } = await seen(id);
    assert.equal(await post("/api/drawings/remove", { id, etag }), 200);
    assert.equal(await (await own.get(`drawings/${id}.json`)).text(), REMOVED);
    assert.equal(await own.head(`taken/${id}.json`), null);
    assert.deepEqual(await get("/api/drawings"), []);
    assert.equal(await post("/api/drawings/read", { id }), 404);
    // Twice is fine, and neither the old one nor the mark can be replaced.
    const { etag: mark } = await own.head(`drawings/${id}.json`);
    assert.equal(await post("/api/drawings/remove", { id, etag }), 200);
    for (const one of [etag, mark]) assert.equal(await post("/api/drawings/save", { kind: "source", drawn: SURVEY, id, etag: one }), 409);
    assert.equal(await (await own.get(`drawings/${id}.json`)).text(), REMOVED);
    const storage = storageOf(own);
    assert.equal(await take(storage, checkout), 0);
    // Also when the list doesn't say how large a thing is.
    const { list } = storage.drawings;
    storage.drawings.list = async () => (await list()).map(({ key }) => ({ key }));
    const told = [];
    assert.equal(await take(storage, checkout, { tell: (words) => told.push(words) }), 0);
    assert.deepEqual(told, []);
  } finally {
    rmSync(checkout, { recursive: true });
  }
});

test("damaged and unsigned files aren't used", async () => {
  const signed = maps.files.get("index-1.json").toString();
  await assert.rejects(opened(signed), /isn't signed by TrailGood/);
  const other = { ...JSON.parse(signed), payload: Buffer.from('{"format":1}').toString("base64") };
  await assert.rejects(opened(JSON.stringify(other), maps.keys), /isn't signed by TrailGood/);
  await assert.rejects(opened("nonsense", maps.keys), /can't be read/);

  const { name } = maps.payload.regions[0].trails;
  const good = maps.files.get(name);
  maps.files.set(name, Buffer.concat([good.subarray(0, -1), Buffer.from([good.at(-1) ^ 1])]));
  const session = new Session({ storage: new Sent(), maps: new BrowserMaps({ keys: maps.keys }), save: () => {} });
  await session.start();
  assert.equal(session.problem, "A file came damaged, so it isn't used.");
  maps.files.set(name, good);
});
