// The photos that hikers sent, through the real Worker and the modules that the service shares with it. All pictures are drawn in code.
import assert from "node:assert/strict";
import { after, before, beforeEach, test } from "node:test";
import { facts } from "../pages/alert-words.js";
import { bytesOf } from "../pages/picture.js";
import { picture as givePicture } from "../photos.js";
import { AT } from "../../share/photos/photo.js";
import { accountOf, alert, damage, idOf, list as listThem, put } from "../try/photos.js";
import { draw, square } from "../try/pictures.js";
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

const READS = ["/api/photos", "/api/photos/count", "/api/photos/published", "/api/held", "/api/held/count"];
const ASKS = ["read", "picture", "approve", "decline", "keep", "take-down", "block", "unblock"].map((name) => `/api/photos/${name}`).concat(["read", "look", "saw", "clear", "report", "destroy", "forget", "take"].map((name) => `/api/held/${name}`));

test("nobody gets anything about photos without the lock, and no other website can ask", async () => {
  const { id } = await add(1, { open: [] });
  const photo = await read(id);
  const body = { id, name: "a", number: "1", which: "drawn", photo, reason: "other", account: photo.account };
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
  for (const path of READS) assert.equal((await json(get(path, bare))).on, false);
  for (const path of ASKS) {
    const answer = await post(path, { id: idOf(1), account: accountOf(1), reason: "other", photo: { id: idOf(1), reports: [], sha256: "" } }, { on: bare });
    assert.deepEqual([answer.status, await answer.json()], [404, { problem: `${path.includes("held") ? "Alerts" : "Photos"} aren't switched on yet.` }], path);
  }
  assert.equal((await get("/photos", bare)).status, 200);
  assert.deepEqual(await json(get("/api/lines/count", bare)), { waiting: 0 });
});

test("the list has IDs and numbers, and the first page only gets numbers", async () => {
  await Promise.all([add(1, { open: [] }), add(2, { open: ["plate"] }), add(3), add(4, { open: [], reports: ["hate", "other"] }), alert(stores, { number: 8 })]);
  const list = await all();
  assert.deepEqual(list.waiting.toSorted(), [idOf(1), idOf(2)].sort());
  assert.deepEqual(list.reported.map(({ id, reasons }) => [id, reasons.toSorted()]), [[idOf(4), ["hate", "other"]]]);
  assert.deepEqual([list.on, list.checking, list.unreadable], [true, 1, 0]);
  assert.deepEqual(await json(get("/api/photos/count")), { on: true, waiting: 2, reported: 1 });
});

test("what hikers get now can be looked through, without a picture or an account", async () => {
  assert.deepEqual(await json(get("/api/photos/published")), { on: true, photos: [] });
  const [one, two] = [await add(1, { open: [], isPublished: true, month: "2026-10" }), await add(2, { open: [], isPublished: true, trail: "south" })];
  await add(3, { open: [] });
  await listThem(stores, [one, two]);
  assert.deepEqual((await json(get("/api/photos/published"))).photos, [
    { id: idOf(2), trail: "south", at: [44.5, -84.7], month: "2026-12" },
    { id: idOf(1), trail: "north", at: [44.5, -84.7], month: "2026-10" },
  ]);
  // Somebody wrote that it is theirs.
  const { sha256 } = await read(idOf(1));
  assert.equal((await post("/api/photos/take-down", { id: idOf(1), sha256, reason: "copyright" })).status, 200);
  assert.deepEqual(await (await stores.photos.get(AT.refused(idOf(1)))).json(), { format: 1, reason: "copyright" });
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
    for (const [path, body] of [["approve", { photo: { ...photo, open: [] } }], ["keep", { photo: { ...photo, open: [] } }], ["decline", { ...photo, reason: "other" }], ["take-down", { ...photo, reason: "other" }]]) {
      assert.equal((await post(`/api/photos/${path}`, body)).status, 409, path);
    }
    assert.equal((await read(id)).state, photo.state);
  }
});

test("a photo that waits is shown, or not used for a reason", async () => {
  const [one, two] = await Promise.all([add(1, { open: [] }), add(2, { open: ["plate"] })]);
  assert.equal((await post("/api/photos/approve", { photo: await read(one.id) })).status, 200);
  for (const reason of [undefined, "", "nonsense", 1]) assert.equal((await post("/api/photos/decline", { id: two.id, sha256: two.sha256, reason })).status, 400, String(reason));
  assert.equal((await post("/api/photos/decline", { id: two.id, sha256: two.sha256, reason: "plate" })).status, 200);
  assert.deepEqual((await all()).waiting, []);
  // A wrong yes can be taken back: it is looked at again, and taken down.
  const three = await add(3, { open: [] });
  assert.equal((await post("/api/photos/approve", { photo: await read(three.id) })).status, 200);
  assert.equal((await read(idOf(3))).state, "published");
  assert.equal((await post("/api/photos/take-down", { id: three.id, sha256: three.sha256, reason: "other" })).status, 200);
  // What is done is done.
  assert.equal((await post("/api/photos/approve", { photo: { ...(await read(one.id)), id: two.id } })).status, 409);
});

test("a reported photo is kept or taken down", async () => {
  const [one, two] = await Promise.all([add(1, { open: [], reports: ["person"] }), add(2, { open: [], reports: ["hate"] })]);
  // Each only in its own way.
  assert.equal((await post("/api/photos/approve", { photo: await read(one.id) })).status, 409);
  assert.equal((await post("/api/photos/keep", { photo: await read(one.id) })).status, 200);
  assert.equal((await post("/api/photos/take-down", { id: two.id, sha256: two.sha256, reason: "hate" })).status, 200);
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

test("nothing is decided about another picture than the one that was shown, also when it came under the same ID", async () => {
  const shown = await add(1, { open: [] });
  const { id } = shown;
  const before = await read(id);
  // Taken back, and another one was sent.
  const now = await add(1, { open: [], picture: await draw("hiker") });
  assert.notEqual(now.sha256, shown.sha256);
  for (const sha256 of [shown.sha256, undefined, "", "0".repeat(64), [now.sha256]]) {
    if (typeof sha256 === "string") assert.deepEqual(await codeOf(await post("/api/photos/approve", { photo: { ...before, sha256 } })), [409, "changed"]);
    assert.deepEqual(await codeOf(await post("/api/photos/decline", { id, sha256, reason: "other" })), [409, "changed"]);
    assert.equal((await held("take", { id, sha256, looked: true })).status, sha256 === undefined || sha256 === shown.sha256 || sha256 === "0".repeat(64) ? 409 : 400);
  }
  assert.deepEqual([(await all()).waiting, (await json(get("/api/held"))).alerts], [[id], []]);
  assert.equal((await post("/api/photos/approve", { photo: await read(id) })).status, 200);
  for (const sha256 of [shown.sha256, undefined]) assert.deepEqual(await codeOf(await post("/api/photos/take-down", { id, sha256, reason: "other" })), [409, "changed"]);
  assert.equal((await read(id)).state, "published");
  assert.equal((await post("/api/photos/take-down", { id, sha256: now.sha256, reason: "other" })).status, 200);
});

test("nobody has looked at a photo that came under the same ID, also when what the check said about it is damaged", async () => {
  const shown = await add(1, { open: [] });
  await add(1, { open: [], picture: await draw("hiker") });
  await damage(stores, shown.id);
  const { name } = await json(held("take", { id: shown.id, sha256: shown.sha256, looked: true }));
  assert.equal((await json(held("read", { name }))).looked, null);
  assert.deepEqual(await codeOf(await held("clear", { name })), [409, "unseen"]);
});

test("a published photo that came under the same ID isn't taken down instead, also when what the check said about it is damaged", async () => {
  const shown = await add(1, { open: [], isPublished: true });
  const now = await add(1, { open: [], isPublished: true, picture: await draw("hiker") });
  await damage(stores, now.id);
  assert.deepEqual(await codeOf(await post("/api/photos/take-down", { id: now.id, sha256: shown.sha256, reason: "other" })), [409, "changed"]);
  assert.equal(await stores.photos.head(AT.refused(now.id)), null);
  // The very one that was shown can go, and so can one that was never seen.
  assert.equal((await post("/api/photos/take-down", { id: now.id, sha256: now.sha256, reason: "other" })).status, 200);
  await stores.photos.delete(AT.refused(now.id));
  assert.equal((await post("/api/photos/take-down", { id: now.id, reason: "other" })).status, 200);
});

test("a report that comes while the picture is on its way keeps it from being given out", async () => {
  const { id } = await add(1, { open: ["child"], isPublished: true });
  // Right after the bytes were read, as the last moment in which it can come.
  const PHOTOS_STORE = {
    get: async (name) => {
      const there = await stores.photos.get(name);
      if (name === AT.picture(id)) await stores.photos.put(AT.report(id, "intimate"), '{"format":1}');
      return there;
    },
    head: (name) => stores.photos.head(name),
    list: (how) => stores.photos.list(how),
  };
  await assert.rejects(givePicture({ PHOTOS_STORE, ROUTES: stores.routes }, { id }), { status: 409, code: "locked" });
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

test("a damaged photo that hikers could get is taken down without showing it, and one that waits isn't touched", async () => {
  await Promise.all([add(1, { open: [], reports: ["private"] }), add(2, { open: [], isPublished: true }), add(3, { open: [] })]);
  for (const number of [1, 2, 3]) await damage(stores, idOf(number));
  assert.deepEqual((await all()).reported.map(({ id }) => id), [idOf(1)]);
  for (const number of [1, 2]) {
    const id = idOf(number);
    for (const path of ["read", "picture"]) assert.deepEqual(await codeOf(await post(`/api/photos/${path}`, { id })), [409, "unreadable"]);
    assert.deepEqual(await codeOf(await post("/api/photos/decline", { id, reason: "other" })), [409, "unreadable"]);
    assert.equal((await post("/api/photos/take-down", { id, reason: "nothing" })).status, 400);
    assert.equal((await post("/api/photos/take-down", { id, reason: "other" })).status, 200);
    assert.ok(await stores.photos.head(`v1/refused/${id}.json`));
  }
  assert.deepEqual(await codeOf(await post("/api/photos/take-down", { id: idOf(3), reason: "other" })), [409, "unreadable"]);
  assert.equal(await stores.photos.head(`v1/refused/${idOf(3)}.json`), null);
});

const held = (path, body) => post(`/api/held/${path}`, body);
const codeOf = async (answer) => [answer.status, (await answer.json()).code];
const because = { child: "unsure", sexual: "yes" };

test("alerts are listed without account, place or picture, and only numbers go to the first page", async () => {
  assert.deepEqual(await json(get("/api/held")), { on: true, alerts: [] });
  const name = await alert(stores, { number: 1, because });
  const { alerts } = await json(get("/api/held"));
  assert.deepEqual(alerts.map((one) => [one.name, one.state]), [[name, "waiting"]]);
  assert.ok(!JSON.stringify(alerts).includes(accountOf(51)) && !JSON.stringify(alerts).includes("44.5"));
  const count = await json(get("/api/held/count"));
  assert.deepEqual([count.on, count.waiting, count.reported, count.due], [true, 1, 0, 0]);
  assert.ok(!JSON.stringify(count).includes(name));
  const read = await json(held("read", { name }));
  assert.deepEqual([read.account, read.trail, read.at], [accountOf(51), "north", [44.5, -84.7]]);
});

test("an alert is deleted only after somebody has looked, and the picture is kept by nothing", async () => {
  const name = await alert(stores, { number: 1, because });
  assert.deepEqual(await codeOf(await held("clear", { name })), [409, "unseen"]);
  const answer = await held("look", { name, which: "drawn" });
  // The page has it, but it is still blurred. So nobody has looked.
  assert.equal((await json(held("read", { name }))).looked, null);
  assert.deepEqual(await codeOf(await held("clear", { name })), [409, "unseen"]);
  assert.equal((await held("saw", { name })).status, 200);
  assert.deepEqual([answer.headers.get("Content-Type"), answer.headers.get("Cache-Control"), answer.headers.get("ETag")], ["application/octet-stream", "no-store", null]);
  assert.ok(Buffer.from(await answer.arrayBuffer()).equals(Buffer.from(await square())));
  assert.ok((await json(held("read", { name }))).looked);
  assert.equal((await held("clear", { name })).status, 200);
  assert.deepEqual(await codeOf(await held("read", { name })), [404, "gone"]);
});

test("a reported alert blocks its account and is kept for its year, also when nobody has looked", async () => {
  const name = await alert(stores, { number: 1, because });
  for (const number of [undefined, "", "  ", 5, "<b>", "a\nb", "1".repeat(21)]) assert.equal((await held("report", { name, number })).status, 400, String(number));
  assert.equal((await json(held("read", { name }))).state, "waiting");
  const made = await json(held("report", { name, number: " 123456789 " }));
  assert.deepEqual([made.state, made.report, made.looked, made.isBlocked], ["reported", "123456789", null, true]);
  const days = (new Date(made.until) - Date.now()) / 86_400_000;
  assert.ok(days > 364 && days < 367);
  assert.ok(await stores.routes.head(`v1/blocked/${accountOf(51)}.json`));
  assert.deepEqual(await codeOf(await held("forget", { name })), [409, "early"]);
  assert.deepEqual(await codeOf(await held("clear", { name })), [409, "reported"]);
  assert.equal((await json(held("read", { name }))).state, "reported");
});

test("a photo of the review becomes an alert, also one that may not be opened there", async () => {
  const photos = await Promise.all([add(1, { open: [] }), add(2, { open: ["child", "sexual"] }), add(3, { open: [] })]);
  // Only a clear yes says that somebody looked. Whatever else comes doesn't.
  for (const [index, looked] of [true, undefined, "true"].entries()) {
    const { id, sha256 } = photos[index];
    const { name } = await json(held("take", { id, sha256, looked }));
    assert.ok(name.startsWith(id));
    const made = await json(held("read", { name }));
    assert.deepEqual([made.state, Boolean(made.looked), made.pictures], ["waiting", looked === true, ["drawn"]]);
    assert.equal((await held("clear", { name })).status, looked === true ? 200 : 409);
  }
  assert.deepEqual((await all()).waiting, []);
  assert.deepEqual(await codeOf(await held("take", { id: idOf(9) })), [404, "gone"]);
});

test("a report that was cut off still waits with its number, and is finished by sending it again", async () => {
  const name = await alert(stores, { number: 1, because });
  await held("report", { name, number: "7" });
  await Promise.all([stores.held.delete(`v1/${name}/report.json`), stores.routes.delete(`v1/blocked/${accountOf(51)}.json`)]);
  const cut = await json(held("read", { name }));
  assert.deepEqual([cut.state, cut.report], ["waiting", "7"]);
  assert.deepEqual((await json(get("/api/held"))).alerts.map((one) => [one.state, one.report]), [["waiting", "7"]]);
  assert.deepEqual(await codeOf(await held("report", { name, number: "8" })), [409, "reported"]);
  assert.deepEqual(await codeOf(await held("clear", { name })), [409, "reported"]);
  const made = await json(held("report", { name, number: "7" }));
  assert.deepEqual([made.state, made.isBlocked], ["reported", true]);
});

test("a report of a photo that is only just being put away isn't done yet, and says so", async () => {
  const name = await alert(stores, { number: 1, because });
  const about = await (await stores.held.get(`v1/${name}/about.json`)).text();
  await stores.held.delete(`v1/${name}/about.json`);
  assert.deepEqual(await codeOf(await held("report", { name, number: "7" })), [409, "unreadable"]);
  assert.deepEqual(await json(held("read", { name })).then(({ state, report }) => [state, report]), ["waiting", "7"]);
  await stores.held.put(`v1/${name}/about.json`, about);
  assert.equal((await json(held("report", { name, number: "7" }))).state, "reported");
});

test("an account that was unblocked after its report is shown as that, and can be blocked again", async () => {
  const name = await alert(stores, { number: 1, because });
  await held("report", { name, number: "7" });
  assert.equal((await post("/api/photos/unblock", { account: accountOf(51) })).status, 200);
  const { isBlocked, account } = await json(held("read", { name }));
  assert.equal(isBlocked, false);
  assert.equal((await post("/api/photos/block", { account })).status, 200);
  assert.equal((await json(held("read", { name }))).isBlocked, true);
});

test("an alert without any picture can be deleted, as nobody can look at it", async () => {
  const name = `${idOf(1)}-unknown`;
  await stores.held.put(`v1/${name}/about.json`, "{");
  assert.deepEqual((await json(get("/api/held"))).alerts[0].pictures, []);
  assert.equal((await held("clear", { name })).status, 200);
  assert.deepEqual((await json(get("/api/held"))).alerts, []);
});

test("a damaged photo that may be evidence isn't taken down, and can be handed over", async () => {
  await add(1, { open: [], reports: ["child", "intimate"] });
  await damage(stores, idOf(1));
  assert.deepEqual(await codeOf(await post("/api/photos/take-down", { id: idOf(1), reason: "other" })), [409, "locked"]);
  const { name } = await json(held("take", { id: idOf(1) }));
  assert.equal((await json(held("read", { name }))).looked, null);
});

test("a report is noted also when nobody knows the account, and one without a picture says so", async () => {
  const name = `${idOf(1)}-unknown`;
  await stores.held.put(`v1/${name}/about.json`, "{");
  assert.deepEqual(await codeOf(await held("look", { name, which: "came" })), [404, "noPicture"]);
  const made = await json(held("report", { name, number: "7" }));
  assert.deepEqual([made.state, made.isBlocked], ["reported", null]);
});

test("what was reported can be deleted once its year is over", async () => {
  const name = await alert(stores, { number: 1, because });
  await held("report", { name, number: "7" });
  await stores.held.put(`v1/${name}/settled.json`, JSON.stringify({ format: 1, number: "7", at: "2025-06-01T00:00:00.000Z", until: "2026-06-01T00:00:00.000Z" }));
  assert.equal((await json(get("/api/held/count"))).due, 1);
  assert.equal((await held("forget", { name })).status, 200);
  assert.deepEqual((await json(get("/api/held"))).alerts, []);
});

test("the picture of a reported one is destroyed when the police ask, and the rest is kept", async () => {
  const name = await alert(stores, { number: 1, because });
  assert.deepEqual(await codeOf(await held("destroy", { name })), [409, "state"]);
  await held("report", { name, number: "7" });
  // Not while the service still has the photo itself.
  const key = AT.picture(name.slice(0, 32));
  await stores.photos.put(key, "a picture");
  assert.deepEqual(await codeOf(await held("destroy", { name })), [409, "later"]);
  assert.equal((await json(held("read", { name }))).destroyed, null);
  await stores.photos.delete(key);
  assert.equal((await held("destroy", { name })).status, 200);
  const now = await json(held("read", { name }));
  assert.deepEqual([now.state, now.report, now.pictures, Boolean(now.destroyed), now.account], ["reported", "7", [], true, accountOf(51)]);
  assert.deepEqual(await codeOf(await held("look", { name, which: "drawn" })), [404, "noPicture"]);
  assert.match(facts(now), /^Our copies of it were destroyed, as the police asked: \w/m);
});

test("what isn't an alert is refused", async () => {
  const name = await alert(stores, { number: 1 });
  for (const wrong of [undefined, "", "../v1", `${name}/drawn.jpg`, idOf(1), [name]]) for (const path of ["read", "look", "saw", "clear", "report", "destroy", "forget"]) assert.equal((await held(path, { name: wrong, which: "drawn", number: "1" })).status, 400, path);
  for (const which of [undefined, "about", "../drawn", ["drawn"]]) assert.equal((await held("look", { name, which })).status, 400);
  assert.equal((await json(held("read", { name }))).looked ?? null, null);
});

test("nobody outside was asked, and nothing was written down", () => assert.deepEqual([asked, said], [[], []]));
