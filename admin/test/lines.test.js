// The modules of ../../share/review as the page runs them, through the real Worker: lines, maps in pieces, comparing, finishing, drawing.
// And `pnpm take` with what comes of it.
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { after, before, test } from "node:test";
import { isMark, MARK } from "../../share/hike.js";
import { Session } from "../../share/review/session.js";
import { inStorage, mapServer, nameOf, sent, way } from "../../share/test/review-world.js";
import { get } from "../pages/ask.js";
import { BrowserMaps } from "../pages/browser-maps.js";
import { askedFor } from "../pages/drawn.js";
import { opened } from "../pages/public-files.js";
import { Sent } from "../pages/sent.js";
import { take } from "../take.js";
import { newKey, ORIGIN, SECRETS, start, token } from "../try/world.js";

const key = newKey("one");
const real = globalThis.fetch;
const addresses = [];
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
      return range ? new Response(file.subarray(Number(range[1]), Number(range[2]) + 1), { status: 206 }) : new Response(file);
    },
  });
  [hikes, own] = await Promise.all([site.getR2Bucket("HIKES"), site.getR2Bucket("OWN")]);
  // As the browser would ask.
  globalThis.fetch = (path, options = {}) => {
    assert.ok(path.startsWith("/api/"));
    assert.equal(options.cache, "no-store");
    return site.dispatchFetch(ORIGIN + path, {
      method: options.method,
      body: options.body,
      headers: { ...options.headers, ...(options.method === "POST" && { Origin: ORIGIN }), "Sec-Fetch-Site": "same-origin", "Cf-Access-Jwt-Assertion": token(key) },
    });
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

test("a drawing goes from the page into a checkout of the trail data, once, and no sent line with it", async () => {
  await Promise.all([put(1, near(0)), put(2, near(4))]);
  const session = await begin();
  const drawn = { name: "2nd path", parts: [way([-600, 10], [600, 10])], accuracy: 15, alsoShown: null, corrects: null };
  const { id } = await session.saveDraft(session.overview().places[0].id, drawn);
  assert.match(id, /^[0-9a-f]{16}$/);

  const checkout = mkdtempSync(`${tmpdir()}/trailgood-take-`);
  // As `Cloudflare` of ../../share/review/storage.js gives them.
  const storage = {
    list: async () => (await own.list({ prefix: "drawings/" })).objects,
    get: async (one) => (await own.get(`drawings/${one}.json`))?.text() ?? null,
    put: async (one, text) => void (await own.put(`drawings/${one}.json`, text)),
  };
  try {
    await assert.rejects(take(storage, checkout), /isn't a checkout/);
    mkdirSync(`${checkout}/surveys`);
    mkdirSync(`${checkout}/hikes`);
    await own.put(`drawings/${"f".repeat(16)}.json`, JSON.stringify({ format: 1, state: "ready", draft: { kind: "field_report", features: [] } }));
    const told = [];
    const tell = (words) => told.push(words);
    assert.equal(await take(storage, checkout, { look: true, tell }), 1);
    assert.deepEqual(readdirSync(`${checkout}/surveys`), []);
    const before = await storage.get(id);
    assert.equal(await take(storage, checkout, { tell }), 1);
    assert.deepEqual(readdirSync(`${checkout}/surveys`), ["trail-2nd-path.geojson"]);
    assert.ok(told.includes("A drawing can't be read. Nothing was done with it."));
    const file = JSON.parse(readFileSync(`${checkout}/surveys/trail-2nd-path.geojson`));
    assert.equal(file.kind, "field_report");
    for (const number of [1, 2]) for (const [lat, lon] of JSON.parse(await textOf(number)).pieces[0]) assert.ok(!JSON.stringify(file).includes(`[${lon},${lat}]`));
    const taken = JSON.parse(await storage.get(id));
    assert.deepEqual([taken.state, taken.file], ["taken", "surveys/trail-2nd-path.geojson"]);
    assert.equal(await take(storage, checkout), 0);
    // Cut off before the mark: the same file, not a second one.
    await storage.put(id, before);
    assert.equal(await take(storage, checkout), 1);
    assert.equal(readdirSync(`${checkout}/surveys`).length, 1);
    writeFileSync(`${checkout}/surveys/trail-2nd-path.geojson`, "{}");
    await storage.put(id, before);
    await take(storage, checkout);
    assert.equal(readFileSync(`${checkout}/surveys/trail-2nd-path.geojson`, "utf8"), "{}");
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
