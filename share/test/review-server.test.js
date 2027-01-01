// The page's own server, from the lines in a storage to what it hands out, and to whom.
import assert from "node:assert/strict";
import { mkdtempSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { request } from "node:http";
import { tmpdir } from "node:os";
import { after, afterEach, before, beforeEach, test } from "node:test";
import { LOOKED_AT, MARK } from "../hike.js";
import { dice, walk } from "../review/invented.js";
import { saveDraft } from "../review/draft.js";
import { Maps } from "../review/maps.js";
import { serve } from "../review/server.js";
import { Session } from "../review/session.js";
import { InMemory } from "../review/storage.js";
import { inStorage, mapServer, nameOf, way } from "./review-world.js";

const trail = way([-1500, 0], [1500, 0]);
const path = way([0, 0], [100, 300], [50, 700], [300, 1100]);
const lonely = way([-1000, -800], [-1000, -1800]);
const noisy = (line, seed) => walk(line, { random: dice(seed) });
const texts = () => Object.fromEntries([
  inStorage(noisy([...way([-900, 0]), ...path], 1)),
  // This one shows both places.
  inStorage(noisy([...way([900, 0]), ...path], 2), noisy(lonely, 3)),
  inStorage(noisy(trail, 4)),
  inStorage(noisy(way([500, 0], [500, 900]), 5)),
  MARK,
  LOOKED_AT,
  '{"format":2,"what":"something else"}',
].map((text, number) => [nameOf(number), text]));

let world;
let cache;
let storage;
let maps;
let session;
let server;
let host;
let secret;
before(async () => {
  world = await mapServer({ trails: [{ id: "long-trail", name: "Long Trail", line: trail }], roads: [{ kind: "minor_road", line: way([500, 0], [500, 900]) }] });
  cache = mkdtempSync(`${tmpdir()}/review-server-`);
});
after(async () => {
  await world.close();
  rmSync(cache, { recursive: true });
});

/** As a program that can send whatever it likes, not as a browser. */
const ask = (to, { method = "GET", headers = {}, body } = {}) =>
  new Promise((done, fail) => {
    const asked = request({ host: "127.0.0.1", port: host.split(":")[1], path: to, method, headers: { Host: host, ...headers } }, (response) => {
      const parts = [];
      response.on("data", (part) => parts.push(part)).on("end", () => done({ status: response.statusCode, headers: response.headers, text: Buffer.concat(parts).toString() }));
    });
    asked.on("error", fail).end(body);
  });
const mine = (more = {}) => ({ "TrailGood-Review": secret, ...more });
const get = async (to) => JSON.parse((await ask(to, { headers: mine() })).text);
const post = (to, body, headers = {}) => ask(to, { method: "POST", body: JSON.stringify(body), headers: mine({ Origin: `http://${host}`, "Content-Type": "application/json", ...headers }) });

let started;
const keep = (draft) => saveDraft(draft, `${cache}/drafts`);
beforeEach(async () => {
  storage = new InMemory(texts());
  maps = new Maps({ folder: cache, server: world.server, keys: world.keys });
  session = new Session({ storage, maps, save: keep });
  server = await serve(session);
  host = new URL(server.address).host;
  started = await ask(new URL(server.address).pathname);
  [, secret] = /name="secret" content="([0-9a-f]{64})"/.exec(started.text);
  await session.start();
  assert.equal(session.problem, null);
});
afterEach(async () => {
  await server.close();
  await maps.close();
});

test("shows what is on no map, those of several lines first, and only counts the rest", async () => {
  const overview = await get("/api/overview");
  assert.deepEqual([overview.waiting, overview.nothingNew.length, overview.unreadable, overview.places.length], [4, 2, 1, 2]);
  const [shared, alone] = overview.places;
  assert.deepEqual([shared.lines.length, shared.same, alone.lines.length], [2, 2, 1]);
  assert.equal(shared.near.name, "Long Trail");
  const detail = await get(`/api/places/${shared.id}`);
  assert.deepEqual([detail.stretches.length, detail.elsewhere, detail.near], [2, 1, [{ id: "long-trail", name: "Long Trail" }]]);
  // The page never hears the name of a line, nor where a line goes that has nothing new.
  const all = JSON.stringify([overview, detail, await get(`/api/places/${alone.id}`)]);
  for (let number = 0; number < 7; number += 1) assert.ok(!all.includes(nameOf(number)));
  const [[lat, lon]] = JSON.parse(texts()[nameOf(2)]).pieces[0].slice(150);
  assert.ok(!all.includes(`${lon},${lat}`));
});

test("answers only to its own address and its own page", async () => {
  const port = host.split(":")[1];
  for (const to of ["/", "/page.js", "/api/overview"]) {
    for (const headers of [{ Host: `localhost:${port}` }, { Host: "evil.example" }, { Host: `evil.example:${port}` }, { Host: "127.0.0.1" },
      { Origin: "https://evil.example" }, { Origin: "null" }, { Origin: `http://127.0.0.1:${Number(port) + 1}` }, { Origin: `http://localhost:${port}` },
      { "Sec-Fetch-Site": "cross-site" }, { "Sec-Fetch-Site": "same-site" }]) {
      const answer = await ask(to, { headers: mine(headers) });
      assert.deepEqual([answer.status, answer.text], [403, ""], `${to} ${JSON.stringify(headers)}`);
    }
  }
  const asking = await ask("/api/overview", { method: "OPTIONS", headers: { Origin: "https://evil.example", "Access-Control-Request-Headers": "trailgood-review" } });
  assert.equal(asking.status, 403);
  assert.equal(asking.headers["access-control-allow-origin"], undefined);
});

test("gives nothing about a line without the secret, which comes once", async () => {
  const [{ id }] = (await get("/api/overview")).places;
  for (const to of ["/api/overview", `/api/places/${id}`, "/api/tiles/here/15/1/1", "/api/attribution", "/api/what"]) {
    for (const wrong of [undefined, "", "0".repeat(64), secret.slice(1), secret.toUpperCase().replace(/^\d*/, "G")]) {
      assert.equal((await ask(to, { headers: wrong === undefined ? {} : { "TrailGood-Review": wrong } })).status, 403);
    }
  }
  assert.equal((await ask("/api/finish", { method: "POST", body: '{"lines":[1]}', headers: { Origin: `http://${host}`, "Content-Type": "application/json" } })).status, 403);
  // The address works once, and no other page has the secret.
  const again = await ask(new URL(server.address).pathname);
  assert.equal(again.status, 403);
  assert.ok(!server.address.includes(secret));
  for (const to of ["/", "/page.js", `/start/${"0".repeat(64)}`]) assert.ok(!(await ask(to)).text.includes(secret));
});

test("changes something only for a real request of the page", async () => {
  const { nothingNew } = await get("/api/overview");
  const body = JSON.stringify({ lines: nothingNew });
  const right = mine({ Origin: `http://${host}`, "Content-Type": "application/json" });
  for (const [method, headers] of [["GET", right], ["PUT", right], ["DELETE", right], ["POST", { ...right, Origin: undefined }], ["POST", { ...right, "Content-Type": "text/plain" }]]) {
    const some = Object.fromEntries(Object.entries(headers).filter(([, value]) => value));
    assert.ok([404, 405].includes((await ask("/api/finish", { method, body, headers: some })).status), method);
  }
  for (const lines of [undefined, [], [99], ["1"], nothingNew.concat(99), "all", [nameOf(1)]]) assert.equal((await post("/api/finish", { lines })).status, 400);
  assert.deepEqual(Object.fromEntries(storage.texts), texts());
  assert.equal((await post("/api/finish", " ".repeat(2 << 20))).status, 400);
});

test("nothing is kept, and nothing comes from outside", async () => {
  for (const { headers } of [started, await ask("/api/overview", { headers: mine() }), await ask("/page.js"), await ask("/nothing")]) {
    assert.equal(headers["cache-control"], "no-store");
    assert.equal(headers["referrer-policy"], "no-referrer");
    assert.equal(headers["set-cookie"], undefined);
    const rules = headers["content-security-policy"];
    assert.match(rules, /default-src 'none'/);
    assert.match(rules, /frame-ancestors 'none'/);
    assert.doesNotMatch(rules, /https?:|\*|unsafe/);
  }
  for (const file of ["page.js", "views.js", "parts.js", "map.js", "page.css", "views.css", "index.html"]) {
    const text = readFileSync(new URL(`../review/page/${file}`, import.meta.url), "utf8");
    assert.doesNotMatch(text.replaceAll('placeholder: "https://"', ""), /https?:\/\/|localStorage|indexedDB|document\.cookie|innerHTML|console\./, file);
  }
  for (const file of ["session.js", "server.js", "storage.js", "lines.js", "compare.js", "maps.js", "regions.js", "draft.js", "drawing.js", "data-rules.js"]) {
    assert.doesNotMatch(readFileSync(new URL(`../review/${file}`, import.meta.url), "utf8"), /console\./, file);
  }
  for (const to of ["/../package.json", "/%2e%2e/package.json", "/fonts/../style-light.json", "/fonts/Noto Sans Medium/../../x.pbf", "/review.js", "/constructor", "/%"]) {
    assert.ok([404, 500].includes((await ask(to.replaceAll(" ", "%20"))).status), to);
  }
  for (const to of ["/style-light.json", "/style-dark.json", "/national-park-bold.woff2", "/fonts/Noto%20Sans%20Medium/0-255.pbf", "/maplibre/maplibre-gl.mjs"]) assert.equal((await ask(to)).status, 200, to);
});

test("finishes what it was told, and what one line shows elsewhere goes too", async () => {
  const { places: [shared], nothingNew } = await get("/api/overview");
  assert.deepEqual(JSON.parse((await post("/api/finish", { lines: nothingNew })).text), { finished: 2, unsure: 0, left: 0, problems: [] });
  assert.deepEqual([2, 3].map((number) => storage.texts.get(nameOf(number))), [LOOKED_AT, LOOKED_AT]);
  // A mark that came in between stays.
  storage.texts.set(nameOf(0), MARK);
  assert.deepEqual(JSON.parse((await post("/api/finish", { lines: shared.lines })).text), { finished: 2, unsure: 0, left: 0, problems: [] });
  assert.deepEqual([0, 1].map((number) => storage.texts.get(nameOf(number))), [MARK, LOOKED_AT]);
  const now = await get("/api/overview");
  assert.deepEqual([now.waiting, now.places, now.nothingNew], [0, [], []]);
  assert.equal(storage.texts.get(nameOf(6)), texts()[nameOf(6)]);
});

test("says what is still there when only some could be finished", async () => {
  const { put } = storage;
  storage.put = async (name, text) => {
    if (name === nameOf(1)) throw new Error("words about 44.5");
    await put.call(storage, name, text);
  };
  const { places: [shared] } = await get("/api/overview");
  assert.deepEqual(JSON.parse((await post("/api/finish", { lines: shared.lines })).text), { finished: 1, unsure: 0, left: 1, problems: ["Something went wrong here."] });
  const now = await get("/api/overview");
  assert.equal(now.waiting, 3);
  assert.deepEqual(now.places.map(({ same }) => same), [1, 1]);
});

/**
 * A storage that says nothing any more about line 1 once it was asked to put a mark there. `isTaken` is whether the mark is there
 * all the same. Everything goes by the name, as several lines are finished at the same time.
 */
function losesLine1(isTaken) {
  const { get: read, put } = storage;
  const state = { isSilent: false };
  storage.put = async (name, text) => {
    if (name !== nameOf(1)) return put.call(storage, name, text);
    if (isTaken) await put.call(storage, name, text);
    state.isSilent = true;
    throw new Error("lost");
  };
  storage.get = async (name) => {
    if (name === nameOf(1) && state.isSilent) throw new Error("lost");
    return read.call(storage, name);
  };
  state.comeBack = () => Object.assign(storage, { get: read, put });
  return state;
}
const finishing = async (lines) => JSON.parse((await post("/api/finish", { lines })).text);
/** Finishes the two lines of the shared place, and nobody knows of one of them. */
async function untilUnsure() {
  const { places: [shared] } = await get("/api/overview");
  assert.deepEqual(await finishing(shared.lines), { finished: 1, unsure: 1, left: 0, problems: [] });
  const { waiting, unsure, places } = await get("/api/overview");
  assert.deepEqual([waiting, unsure.length, places], [2, 1, []]);
  return unsure;
}

test("what nobody knows stays so while the storage says nothing, also when the page is loaded again", async () => {
  for (const isTaken of [true, false]) {
    storage = new InMemory(texts());
    session = new Session({ storage, maps, save: keep });
    await session.start();
    const state = losesLine1(isTaken);
    const lines = session.overview().places[0].lines;
    assert.deepEqual(await session.finish(lines), { finished: 1, unsure: 1, left: 0, problems: [] });
    const { unsure } = session.overview();
    for (let again = 0; again < 2; again += 1) {
      assert.deepEqual(await session.finish(unsure), { finished: 0, unsure: 1, left: 0, problems: [] });
      const now = session.overview();
      assert.deepEqual([now.waiting, now.unsure, now.places], [2, unsure, []]);
    }
    state.comeBack();
    assert.deepEqual(await session.finish(unsure), { finished: 1, unsure: 0, left: 0, problems: [] });
    const now = session.overview();
    assert.deepEqual([now.waiting, now.unsure, now.places], [2, [], []]);
    assert.equal(storage.texts.get(nameOf(1)), LOOKED_AT);
  }
});

test("what nobody knows is finished when any mark is there, or nothing", async () => {
  for (const [what, leave] of [["the mark", () => {}], ["the hiker's", () => storage.texts.set(nameOf(1), MARK)], ["nothing", () => storage.texts.delete(nameOf(1))]]) {
    storage.texts = new Map(Object.entries(texts()));
    session = new Session({ storage, maps, save: keep });
    await session.start();
    const state = losesLine1(true);
    await session.finish(session.overview().places[0].lines);
    const { unsure } = session.overview();
    assert.equal(unsure.length, 1, what);
    state.comeBack();
    leave();
    const there = storage.texts.get(nameOf(1));
    assert.deepEqual(await session.finish(unsure), { finished: 1, unsure: 0, left: 0, problems: [] }, what);
    assert.deepEqual([session.overview().waiting, session.overview().unsure], [2, []], what);
    assert.equal(storage.texts.get(nameOf(1)), there, what);
  }
});

test("what nobody knows waits again once the storage says that it is still there", async () => {
  const state = losesLine1(false);
  const unsure = await untilUnsure();
  // It can be read again, but takes no mark.
  state.comeBack();
  const { put } = storage;
  storage.put = async () => {
    throw new Error("words about 44.5");
  };
  assert.deepEqual(await finishing(unsure), { finished: 0, unsure: 0, left: 1, problems: ["Something went wrong here."] });
  const now = await get("/api/overview");
  assert.deepEqual([now.waiting, now.unsure, now.places.flatMap(({ lines }) => [...new Set(lines)])], [3, [], [unsure[0], unsure[0]]]);
  storage.put = put;
  assert.deepEqual(await finishing(unsure), { finished: 1, unsure: 0, left: 0, problems: [] });
});

test("what nobody knows is left alone when something else is there", async () => {
  const state = losesLine1(false);
  const unsure = await untilUnsure();
  state.comeBack();
  const other = inStorage(noisy(lonely, 9));
  storage.texts.set(nameOf(1), other);
  assert.deepEqual(await finishing(unsure), { finished: 0, unsure: 0, left: 1, problems: ["What is there now isn't what was looked at, so it was left alone."] });
  assert.equal(storage.texts.get(nameOf(1)), other);
  assert.deepEqual([(await get("/api/overview")).waiting, (await get("/api/overview")).unsure], [3, []]);
});

test("a page that is loaded again finishes nothing at the same time as the one before", async () => {
  const { places: [shared] } = await get("/api/overview");
  const { put } = storage;
  let go;
  const held = new Promise((done) => (go = done));
  let isAsked;
  const asked = new Promise((done) => (isAsked = done));
  storage.put = async (name, text) => {
    isAsked();
    await held;
    await put.call(storage, name, text);
  };
  const first = post("/api/finish", { lines: shared.lines });
  await asked;
  // The page as it is now still has these lines, but not when it is their turn.
  assert.equal((await get("/api/overview")).waiting, 4);
  // Asked for right here, and not through the server, so that it surely comes before the first one is done.
  const second = assert.rejects(session.finish(shared.lines), /The lines have changed\. Look again\./);
  go();
  assert.deepEqual(JSON.parse((await first).text), { finished: 2, unsure: 0, left: 0, problems: [] });
  await second;
  assert.equal((await get("/api/overview")).waiting, 2);
});

test("places have a number of their own, and keep it when other lines are finished", async () => {
  // One hike with two paths from the same place, one that shares the first of them, and one elsewhere.
  const [north, south] = [way([0, 0], [0, 900]), way([0, 0], [700, -700])];
  const hikes = [inStorage(noisy(north, 1), noisy(south, 2)), inStorage(noisy(north, 3)), inStorage(noisy(lonely, 4))];
  // They begin at the same place to the last decimal.
  const [first] = JSON.parse(hikes[0]).pieces[0];
  hikes[0] = JSON.stringify({ format: 1, pieces: JSON.parse(hikes[0]).pieces.map((piece) => [first, ...piece.slice(1)]) });
  const some = new Session({ storage: new InMemory(Object.fromEntries(hikes.map((text, number) => [nameOf(number), text]))), maps, save: keep });
  await some.start();
  const before = some.overview().places;
  assert.equal(before.length, 3);
  assert.equal(new Set(before.map(({ id }) => id)).size, 3);
  const box = ({ bbox }) => bbox.map((side) => side.toFixed(3)).join();
  const [shared] = before;
  const [alone] = before.filter(({ lines }) => lines.length === 1 && !shared.lines.includes(lines[0]));
  const twin = before.find((place) => place !== shared && place !== alone);
  await some.finish(alone.lines);
  assert.deepEqual(some.overview().places.map(({ id }) => id).toSorted(), [shared.id, twin.id].toSorted());
  // The one that only the first hike shows keeps its number, and so does the shared one, with one line less.
  await some.finish(shared.lines.filter((line) => !twin.lines.includes(line)));
  const after = some.overview().places;
  assert.deepEqual(after.map(({ id }) => id).toSorted(), [shared.id, twin.id].toSorted());
  assert.equal(box(after.find(({ id }) => id === twin.id)), box(twin));
});

test("a file that is fetched later doesn't look like a start that never ends", async () => {
  const { name } = world.payload.attribution;
  const file = world.files.get(name);
  rmSync(`${cache}/${name}`, { force: true });
  world.files.delete(name);
  try {
    assert.equal((await ask("/api/attribution", { headers: mine() })).status, 400);
    assert.equal((await get("/api/overview")).places.length, 2);
  } finally {
    world.files.set(name, file);
  }
  assert.equal((await ask("/api/attribution", { headers: mine() })).text, "Invented");
  const { doing, places } = await get("/api/overview");
  assert.deepEqual([doing, places.length], [null, 2]);
});

test("a drawing has nothing of the lines, and only the drawing is written", async () => {
  const { places: [shared, alone] } = await get("/api/overview");
  const parts = [way([10, 20], [120, 310], [60, 690])];
  const drawing = { name: "Invented", accuracy: 20, alsoShown: null, corrects: null, parts, lines: shared.lines, note: "more" };
  const saved = JSON.parse((await post(`/api/places/${shared.id}/draft`, drawing)).text);
  const text = readFileSync(saved.path, "utf8");
  const file = JSON.parse(text);
  assert.deepEqual(Object.keys(file), ["type", "kind", "owner", "title", "dated", "accuracy", "source", "terms", "method", "also_shown", "corrects", "features"]);
  assert.equal(file.features.length, 1);
  assert.deepEqual(file.features[0].geometry.coordinates, parts[0].map((place) => place.map((degrees) => Number(degrees.toFixed(5)))));
  for (const line of Object.values(texts()).slice(0, 4)) {
    for (const [lat, lon] of JSON.parse(line).pieces.flat()) assert.ok(!text.includes(`[${lon},${lat}]`));
  }
  assert.doesNotMatch(text, /[0-9a-f]{64}|more/);
  // It finishes nothing by itself, and one line alone isn't enough.
  assert.deepEqual(Object.fromEntries(storage.texts), texts());
  const refused = await post(`/api/places/${alone.id}/draft`, drawing);
  assert.deepEqual([refused.status, refused.text.startsWith("One line alone")], [400, true]);
  // Only the maps and the drawing are on the disk.
  const written = readdirSync(cache, { recursive: true }).filter((name) => !/^(index-1\.json|(trails|basemap|attribution)-.*|drafts(\/invented(-\d+)?\.geojson)?)$/.test(name));
  assert.deepEqual(written, []);
});

test("without the map of a region nobody is told that something is new", async () => {
  const { name } = world.payload.regions[0].basemap;
  const file = world.files.get(name);
  world.files.delete(name);
  const empty = mkdtempSync(`${tmpdir()}/review-server-`);
  try {
    const other = new Session({ storage, maps: new Maps({ folder: empty, server: world.server, keys: world.keys }), save: keep });
    await other.start();
    const { places, nothingNew, uncompared, waiting } = other.overview();
    assert.deepEqual([places, nothingNew, waiting, uncompared.map(({ lines }) => lines)], [[], [], 4, [4]]);
  } finally {
    world.files.set(name, file);
    rmSync(empty, { recursive: true });
  }
});
