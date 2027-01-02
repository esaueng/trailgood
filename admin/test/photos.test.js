// The photos that hikers sent, through the real Worker and the modules that the service shares with it. All pictures are drawn in code.
import assert from "node:assert/strict";
import { after, before, beforeEach, test } from "node:test";
import { hold } from "../../share/photos/held.js";
import { bytesOf } from "../pages/picture.js";
import { accountOf, idOf, put } from "../try/photos.js";
import { draw } from "../try/pictures.js";
import { newKey, ORIGIN, PHOTO_BUCKETS, SECRETS, start, token } from "../try/world.js";

const key = newKey("one");
const said = [];
const asked = [];
const real = globalThis.fetch;
let site;
let bare;
let stores;
let picture;
before(async () => {
  const outside = (request) => {
    if (request.url === `https://${SECRETS.ACCESS_TEAM}/cdn-cgi/access/certs`) return Response.json({ keys: [key.jwk] });
    asked.push(request.url);
    return new Response("", { status: 500 });
  };
  [site, bare, picture] = await Promise.all([start({ said, outside, buckets: PHOTO_BUCKETS }), start({ said, outside }), draw("sign")]);
  const [photos, routes, held] = await Promise.all(Object.keys(PHOTO_BUCKETS).map((name) => site.getR2Bucket(name)));
  stores = { photos, routes, held };
});
after(() => Promise.all([site.dispose(), bare.dispose()]));
beforeEach(async () => {
  for (const bucket of Object.values(stores)) for (const { key: name } of (await bucket.list()).objects) await bucket.delete(name);
});

const HEADERS = { "Sec-Fetch-Site": "same-origin", Origin: ORIGIN, "Content-Type": "application/json" };
const signed = () => ({ "Cf-Access-Jwt-Assertion": token(key) });
const get = (path, on = site, headers = signed()) => on.dispatchFetch(ORIGIN + path, { headers: { "Sec-Fetch-Site": "same-origin", ...headers } });
const post = (path, body, { on = site, headers = {}, who = signed() } = {}) => on.dispatchFetch(ORIGIN + path, { method: "POST", headers: { ...HEADERS, ...who, ...headers }, body: JSON.stringify(body) });
const json = async (answer) => (await answer).json();
const add = (number, more) => put(stores, { number, picture, ...more });
const read = (id) => json(post("/api/photos/read", { id }));
const all = () => json(get("/api/photos"));

const READS = ["/api/photos", "/api/photos/count"];
const ASKS = ["read", "picture", "approve", "decline", "keep", "take-down", "block", "unblock"].map((name) => `/api/photos/${name}`);

test("nobody gets anything about photos without the lock, and no other website can ask", async () => {
  const { id } = await add(1, { open: [] });
  const photo = await read(id);
  const body = { id, photo, reason: "other", account: photo.account };
  const wrong = newKey("one");
  for (const who of [{}, { "Cf-Access-Jwt-Assertion": "a.b.c" }, { "Cf-Access-Jwt-Assertion": token(wrong) }]) {
    for (const path of READS) assert.equal((await get(path, site, who)).status, 403, path);
    for (const path of ASKS) assert.equal((await post(path, body, { who })).status, 403, path);
  }
  for (const path of ASKS) {
    assert.equal((await post(path, body, { headers: { Origin: "https://evil.example" } })).status, 403, path);
    assert.equal((await post(path, body, { headers: { "Sec-Fetch-Site": "cross-site" } })).status, 403, path);
    assert.equal((await post(path, body, { headers: { "Content-Type": "text/plain" } })).status, 415, path);
    assert.equal((await get(path)).status, 405, path);
    assert.equal((await get(`${path}/${id}`)).status, 404, path);
    assert.equal((await get(`${path}?id=${id}`)).status, 404, path);
  }
  assert.equal((await read(id)).state, "waiting");
});

test("without the storages photos aren't switched on, and nothing else breaks", async () => {
  for (const path of READS) assert.deepEqual(await json(get(path, bare)), { on: false });
  for (const path of ASKS) {
    const answer = await post(path, { id: idOf(1), account: accountOf(1), reason: "other", photo: { id: idOf(1), reports: [], sha256: "" } }, { on: bare });
    assert.deepEqual([answer.status, await answer.json()], [404, { problem: "Photos aren't switched on yet." }], path);
  }
  assert.equal((await get("/photos", bare)).status, 200);
  assert.deepEqual(await json(get("/api/lines/count", bare)), { waiting: 0 });
});

test("the list has IDs and numbers, and the first page only gets numbers", async () => {
  await Promise.all([add(1, { open: [] }), add(2, { open: ["plate"] }), add(3), add(4, { open: [], reports: ["hate", "other"] }), hold(stores.held, { id: idOf(8) }, {}), hold(stores.held, { id: idOf(9) }, {})]);
  const list = await all();
  assert.deepEqual(list.waiting.toSorted(), [idOf(1), idOf(2)].sort());
  assert.deepEqual(list.reported.map(({ id, reasons }) => [id, reasons.toSorted()]), [[idOf(4), ["hate", "other"]]]);
  assert.deepEqual([list.on, list.checking, list.held, list.unreadable], [true, 1, 2, 0]);
  assert.deepEqual(await json(get("/api/photos/count")), { on: true, waiting: 2, reported: 1 });
});

test("a picture comes as bytes that no browser takes for a page, and nothing keeps it", async () => {
  const { id, bytes } = await add(1, { open: [] });
  const answer = await post("/api/photos/picture", { id });
  assert.equal(answer.headers.get("Content-Type"), "application/octet-stream");
  assert.equal(answer.headers.get("X-Content-Type-Options"), "nosniff");
  assert.equal(answer.headers.get("Cache-Control"), "no-store");
  assert.equal(answer.headers.get("ETag"), null);
  assert.ok(Buffer.from(await answer.arrayBuffer()).equals(Buffer.from(bytes)));
});

test("the page uses only the bytes that were announced", async () => {
  const { id } = await add(1, { open: [] });
  const photo = await read(id);
  globalThis.fetch = (path, { method, body, headers }) => site.dispatchFetch(ORIGIN + path, { method, body, headers: { ...HEADERS, ...signed(), ...headers } });
  try {
    assert.equal((await bytesOf(photo)).byteLength, picture.bytes.length);
    await assert.rejects(bytesOf({ ...photo, sha256: "0".repeat(64) }), /damaged/);
    await assert.rejects(bytesOf({ ...photo, bytes: photo.bytes + 1 }), /damaged/);
  } finally {
    globalThis.fetch = real;
  }
});

test("one that may show a child and something sexual is never given out, and nobody decides about it", async () => {
  await Promise.all([add(1, { open: ["child", "sexual"] }), add(2, { open: ["child"], reports: ["intimate"] }), add(3, { open: ["sexual"], reports: ["child"] }), add(4, { open: [], reports: ["child", "intimate"] })]);
  for (const number of [1, 2, 3, 4]) {
    const id = idOf(number);
    const photo = await read(id);
    const answer = await post("/api/photos/picture", { id });
    assert.deepEqual([answer.status, await answer.json()], [409, { problem: "This photo may not be opened here.", code: "locked" }]);
    // Also when the page says that it was something else.
    for (const [path, body] of [["approve", { photo: { ...photo, open: [] } }], ["keep", { photo: { ...photo, open: [] } }], ["decline", { id, reason: "other" }], ["take-down", { id, reason: "other" }]]) {
      assert.equal((await post(`/api/photos/${path}`, body)).status, 409, path);
    }
    assert.equal((await read(id)).state, photo.state);
  }
});

test("a photo that waits is shown, or not used for a reason", async () => {
  const [one, two] = await Promise.all([add(1, { open: [] }), add(2, { open: ["plate"] })]);
  assert.equal((await post("/api/photos/approve", { photo: await read(one.id) })).status, 200);
  for (const reason of [undefined, "", "nonsense", 1]) assert.equal((await post("/api/photos/decline", { id: two.id, reason })).status, 400, String(reason));
  assert.equal((await post("/api/photos/decline", { id: two.id, reason: "plate" })).status, 200);
  assert.deepEqual((await all()).waiting, []);
  // A wrong yes can be taken back: it is looked at again, and taken down.
  await add(3, { open: [] });
  assert.equal((await post("/api/photos/approve", { photo: await read(idOf(3)) })).status, 200);
  assert.equal((await read(idOf(3))).state, "published");
  assert.equal((await post("/api/photos/take-down", { id: idOf(3), reason: "other" })).status, 200);
  // What is done is done.
  assert.equal((await post("/api/photos/approve", { photo: { ...(await read(one.id)), id: two.id } })).status, 409);
});

test("a reported photo is kept or taken down", async () => {
  const [one, two] = await Promise.all([add(1, { open: [], reports: ["person"] }), add(2, { open: [], reports: ["hate"] })]);
  // Each only in its own way.
  assert.equal((await post("/api/photos/approve", { photo: await read(one.id) })).status, 409);
  assert.equal((await post("/api/photos/keep", { photo: await read(one.id) })).status, 200);
  assert.equal((await post("/api/photos/take-down", { id: two.id, reason: "hate" })).status, 200);
  assert.deepEqual((await all()).reported, []);
});

test("a report that came while somebody looked isn't settled with the others", async () => {
  const { id } = await add(1, { open: [], reports: ["person"] });
  const shown = await read(id);
  await add(1, { open: [], reports: ["person", "violence"] });
  const answer = await post("/api/photos/keep", { photo: shown });
  assert.equal(answer.status, 409);
  assert.equal((await answer.json()).code, "changed");
  const now = await read(id);
  assert.equal(now.state, "hidden");
  assert.ok(now.reports.includes("violence"));
  assert.equal((await post("/api/photos/keep", { photo: now })).status, 200);
});

test("another picture than the one that was shown isn't shown to hikers", async () => {
  const { id } = await add(1, { open: [] });
  const answer = await post("/api/photos/approve", { photo: { ...(await read(id)), sha256: "0".repeat(64) } });
  assert.deepEqual([answer.status, (await answer.json()).code], [409, "changed"]);
  assert.deepEqual((await all()).waiting, [id]);
});

test("an account is blocked and unblocked, and no photo of it gets a yes", async () => {
  const { id } = await add(1, { open: [] });
  const photo = await read(id);
  assert.equal((await post("/api/photos/block", { account: photo.account })).status, 200);
  const answer = await post("/api/photos/approve", { photo });
  assert.ok([404, 409].includes(answer.status));
  assert.ok(["blocked", "gone"].includes((await answer.json()).code));
  assert.equal((await post("/api/photos/unblock", { account: photo.account })).status, 200);
  assert.equal((await post("/api/photos/approve", { photo })).status, 200);
});

test("what isn't there or isn't meant is said without quoting it", async () => {
  for (const path of ["read", "picture"]) {
    const answer = await post(`/api/photos/${path}`, { id: idOf(9) });
    assert.deepEqual([answer.status, (await answer.json()).code], [404, "gone"]);
  }
  for (const id of [undefined, "", "../list", idOf(1).toUpperCase(), `${idOf(1)}0`, [idOf(1)], { a: 1 }]) {
    for (const path of ["read", "picture", "decline", "take-down"]) {
      const answer = await post(`/api/photos/${path}`, { id, reason: "other" });
      assert.deepEqual([answer.status, await answer.json()], [400, { problem: "That isn't a photo." }], path);
    }
  }
  for (const photo of [undefined, null, "a", {}, { id: idOf(1) }]) for (const path of ["approve", "keep"]) assert.equal((await post(`/api/photos/${path}`, { photo })).status, 400);
  for (const account of [undefined, "", "../list", idOf(1), [accountOf(1)]]) for (const path of ["block", "unblock"]) assert.equal((await post(`/api/photos/${path}`, { account })).status, 400);
  assert.deepEqual((await stores.routes.list({ prefix: "v1/blocked/" })).objects, []);
});

test("nobody outside was asked, and nothing was written down", () => assert.deepEqual([asked, said], [[], []]));
