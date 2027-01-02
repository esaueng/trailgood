// The addresses for photos in Cloudflare's own runtime, set up as wrangler.jsonc will be: `pnpm test`.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { after, before, test } from "node:test";
import { handOver, held, listHeld, lookAtHeld, reportHeld } from "../photos/held.js";
import { AT, PHOTO } from "../photos/photo.js";
import { approve, overview, readPhoto, readPicture } from "../photos/review.js";
import { sent } from "../routes/answer.js";
import { block } from "../routes/review.js";
import { codes, END, frame, HIDDEN, JFIF, jpeg, scan, segment, table } from "./jpeg.js";
import { drawing } from "./photos-storage.js";
import { photosWorld } from "./photos-world.js";
import { Storage } from "./routes-storage.js";

let world;
before(async () => (world = await photosWorld()));
after(() => world.close());
const sha = (bytes) => createHash("sha256").update(bytes).digest("hex");
const base64 = (bytes) => Buffer.from(bytes).toString("base64");
/** So many bytes that are a JPEG, as large as the service takes them. */
const heavy = (size) => {
  const rest = size - jpeg().length;
  const noise = Buffer.alloc(rest, 0x5a);
  return new Uint8Array(Buffer.concat([Buffer.from([0xff, 0xd8]), JFIF, table(0), table(1), frame(1024, 768), codes, scan, noise, END]));
};

test("from the phone of one hiker to those of others, and back", async () => {
  const session = await world.signIn();
  const photo = world.photo();
  const [first, second] = [await world.send(photo, session), await world.send(photo, session)];
  assert.deepEqual([first.status, second.status, first.body], [201, 200, { format: 1 }]);
  assert.deepEqual((await world.standing(session)).photos, [{ id: photo.id, state: "waiting" }]);
  const { photos } = world.stores;
  // Only what was checked is stored, with the account and nothing else.
  assert.deepEqual(JSON.parse(await (await photos.get(AT.photo(photo.id))).text()), {
    format: 1, account: session.split(".")[0], trail: photo.trail, at: photo.at, month: photo.month, asked: 1, sha256: sha(Buffer.from(photo.picture, "base64")),
  });
  assert.equal((await world.ask("GET", "photos")).status, 503);
  await world.turn();
  assert.deepEqual(world.asked.at(-1), { sha256: sha(Buffer.from(photo.picture, "base64")), again: null });
  await world.turn();
  assert.deepEqual((await world.ask("GET", "photos")).body.photos, []);
  assert.equal((await world.ask("GET", `photos/picture/${photo.id}`)).status, 404);

  assert.deepEqual((await overview(world.stores)).waiting, [photo.id]);
  const shown = await readPhoto(world.stores, photo.id);
  const drawn = await readPicture(world.stores, photo.id);
  await approve(world.stores, shown);
  await world.turn();
  const list = await world.ask("GET", "photos");
  const { mark, number, photos: [entry, ...others] } = list.body;
  assert.match(mark, /^[0-9a-f]{16}$/);
  assert.ok(Number.isSafeInteger(number));
  assert.deepEqual([entry, others], [{ id: photo.id, trail: photo.trail, at: photo.at, month: photo.month, sha256: sha(drawn), bytes: drawn.length, width: shown.width, height: shown.height }, []]);
  const picture = await world.ask("GET", `photos/picture/${photo.id}`);
  assert.deepEqual([picture.status, [...picture.bytes]], [200, [...drawn]]);
  for (const [name, value] of Object.entries({ "Content-Type": "image/jpeg", "X-Content-Type-Options": "nosniff", "Cache-Control": "no-store", "Content-Length": String(drawn.length) })) assert.equal(picture.headers.get(name), value, name);
  for (const name of ["ETag", "Last-Modified", "Set-Cookie", "Access-Control-Allow-Origin"]) assert.equal(picture.headers.get(name), null, name);
  assert.deepEqual((await world.standing(session)).photos, [{ id: photo.id, state: "published" }]);

  const back = await world.takeBack(photo.id, session);
  assert.deepEqual([back.status, back.bytes.length], [204, 0]);
  const after = (await world.ask("GET", "photos")).body;
  assert.deepEqual([after.photos, after.number > number], [[], true]);
  assert.equal((await world.ask("GET", `photos/picture/${photo.id}`)).status, 404);
  assert.deepEqual((await world.files()).filter((key) => key.includes(photo.id)), [AT.check(photo.id)]);
  assert.equal((await world.send(photo, session)).error, "takenBack");
  assert.deepEqual((await world.standing(session)).photos, []);
});

test("says what is wrong, in the words of the contract, and stores nothing of it", async () => {
  const session = await world.signIn();
  const photo = world.photo();
  const before = await world.files();
  const wrong = async (change, status, error, more = {}) => {
    const said = await world.ask("POST", "photos", typeof change === "string" ? change : { ...photo, ...change }, { session, ...more });
    assert.deepEqual([said.status, said.error], [status, error], JSON.stringify(change).slice(0, 200));
  };
  await wrong("{", 400, "unreadable");
  await wrong("null", 400, "unreadable");
  await wrong({ format: 2 }, 400, "unreadable");
  await wrong({}, 400, "unreadable", { headers: { "Content-Type": "text/plain" } });
  for (const id of [undefined, "", "A".repeat(32), "a".repeat(31), 7, ["a".repeat(32)]]) await wrong({ id }, 400, "unreadable");
  for (const asked of [undefined, 0, 2, "1", true]) await wrong({ asked }, 409, "ask");
  for (const trail of [undefined, "", "Aspen", "a b", "a".repeat(101), "../x", 7, "a\n"]) await wrong({ trail }, 400, "place");
  for (const at of [undefined, [], [44.7601], [44.7601, -85.7402, 0], [44.76012, -85.7402], ["44.7601", -85.7402], [0, 0], [51.5, -0.1], [null, null], { 0: 44.76, 1: -85.74, length: 2 }]) await wrong({ at }, 400, "place");
  const next = new Date(Date.now() + 40 * 86_400_000).toISOString().slice(0, 7);
  for (const month of [undefined, "", "2014-12", "2026-13", "2026-1", "2026-12-24", next, 202612]) await wrong({ month }, 400, "place");

  const no = (bytes) => wrong({ picture: base64(bytes) }, 400, "picture");
  for (const picture of [undefined, "", 7, "no base64!", base64(drawing()).slice(0, -3), `data:image/jpeg;base64,${base64(drawing())}`, base64(drawing()).replace(/.$/, "-")]) await wrong({ picture }, 400, "picture");
  await no(Buffer.from("GIF89a"));
  for (const part of Object.values(HIDDEN)) await no(jpeg({ before: [JFIF, part] }));
  await no(jpeg({ after: [Buffer.from("PK")] }));
  await no(jpeg({ width: 1601 }));
  await no(jpeg({ height: 1601 }));
  await no(jpeg().slice(0, -30));
  await no(jpeg({ before: [segment(0xe0, Buffer.from("JFXX\0\x10"))] }));
  await no(heavy(1_000_001));
  await wrong({}, 401, "signIn", { session: undefined });
  await wrong({}, 401, "signIn", { session: `${session.slice(0, -1)}${session.endsWith("0") ? 1 : 0}` });
  assert.deepEqual(await world.files(), before);
  assert.deepEqual((await world.standing(session)).photos, []);

  for (const [method, path, allow] of [["PUT", "photos", "GET, POST"], ["GET", "photos/take-back", "POST"], ["DELETE", "photos/report", "POST"], ["POST", `photos/picture/${photo.id}`, "GET"]]) {
    const said = await world.ask(method, path);
    assert.deepEqual([said.status, said.headers.get("Allow")], [405, allow]);
  }
  for (const path of ["photos/", "photos/picture", "photos/picture/", `photos/picture/${photo.id}/`, `photos/picture/${photo.id.toUpperCase()}`, "photos?x=1", "photos/picture/../list"]) assert.equal((await world.ask("GET", path)).status, 404, path);
  for (const body of ["{", { id: "no" }, {}]) {
    assert.equal((await world.ask("POST", "photos/take-back", body, { session })).error, "unreadable");
    assert.equal((await world.ask("POST", "photos/report", typeof body === "string" ? body : { reason: "child", ...body })).error, "unreadable");
  }
  assert.equal((await world.ask("POST", "photos/report", { id: photo.id, reason: 7 })).error, "unreadable");
  assert.equal((await world.takeBack(photo.id)).error, "signIn");
  // A phone counts the months where it is, and that can be 14 hours ahead.
  const there = new Date(Date.now() + 13.9 * 3_600_000).toISOString().slice(0, 7);
  assert.equal((await world.send({ ...world.photo(), month: there, more: "ignored" }, session)).status, 201);
});

test("the largest photo fits, also when a phone writes each slash as two letters", async () => {
  const session = await world.signIn("heavy");
  const bytes = heavy(1_000_000);
  const photo = world.photo({ bytes });
  const text = JSON.stringify({ format: 1, ...photo });
  assert.ok(text.length < 1_400_000);
  const said = await world.ask("POST", "photos", text, { session });
  assert.deepEqual([said.status, said.error], [201, undefined]);
  assert.equal((await world.stores.photos.head(AT.received(photo.id))).size, 1_000_000);
});

test("what is too long is refused, and isn't read any further, whatever is said about its length", async () => {
  // Without a connection: that can break when the answer comes before all is sent.
  for (const [length, most] of [[undefined, 1], ["1400001", 1], ["10", 8], ["1400000", 8]]) {
    let pulled = 0;
    const body = new ReadableStream({
      pull(controller) {
        pulled += 1;
        controller.enqueue(new Uint8Array(200_000).fill(32));
      },
    });
    const request = new Request("https://share.trailgood.app/v1/photos", { method: "POST", body, duplex: "half", headers: { "Content-Type": "application/json", ...(length && { "Content-Length": length }) } });
    await assert.rejects(sent(request, PHOTO.body), (error) => error.status === 413 && error.word === "tooLarge");
    // Some time for more, if somebody still wanted it. One is asked for before anybody reads, and one ahead.
    await new Promise((done) => setTimeout(done, 20));
    assert.ok(pulled <= most + 1, `${pulled} with ${length}`);
  }
});

test("a report takes a photo off at once, and answers the same for one that isn't there", async () => {
  const session = await world.signIn("reported");
  const [photo, waiting] = [world.photo(), world.photo()];
  for (const one of [photo, waiting]) await world.send(one, session);
  await world.turn();
  await approve(world.stores, await readPhoto(world.stores, photo.id));
  await world.turn();
  for (const [id, reason] of [["f".repeat(32), "child"], [waiting.id, "child"], [photo.id, "something new"]]) {
    const said = await world.report(id, reason);
    assert.deepEqual([said.status, said.bytes.length], [204, 0]);
  }
  assert.deepEqual((await world.files()).filter((key) => key.startsWith("v1/reports/")), [AT.report(photo.id, "other")]);
  assert.ok(!(await world.ask("GET", "photos")).body.photos.some(({ id }) => id === photo.id));
  assert.equal((await world.ask("GET", `photos/picture/${photo.id}`)).status, 404);
  const stands = Object.fromEntries((await world.standing(session)).photos.map(({ id, state }) => [id, state]));
  assert.deepEqual(stands, { [photo.id]: "hidden", [waiting.id]: "waiting" });
  await block(world.stores.routes, session.split(".")[0]);
  assert.deepEqual([(await world.send(world.photo(), session)).error, (await world.standing(session)).blocked], ["blocked", true]);
  await world.turn();
  assert.deepEqual((await world.standing(session)).photos, []);
});

test("what is held and what may be evidence is kept apart, and everything else goes with the account", async () => {
  const session = await world.signIn("held");
  const usual = world.says;
  const [alert, locked, shown] = [world.photo(), world.photo(), world.photo()];
  world.says = () => ({ outcome: "held", because: { refused: true }, photo: drawing() });
  await world.send(alert, session);
  await world.turn();
  world.says = usual;
  for (const one of [locked, shown]) await world.send(one, session);
  await world.turn();
  await approve(world.stores, await readPhoto(world.stores, locked.id));
  await world.turn();
  for (const reason of ["child", "intimate"]) await world.report(locked.id, reason);
  await handOver({ ...world.stores }, shown.id, { looked: true });
  assert.equal((await world.ask("POST", "account/delete", world.proof("held"))).status, 200);
  assert.ok(![...(await world.files()).filter((key) => !key.startsWith("v1/checks/")), ...(await world.files(world.stores.routes))].some((key) => [alert.id, locked.id, shown.id, session.split(".")[0]].some((name) => key.includes(name))));
  const rows = await listHeld(world.stores.held);
  assert.deepEqual(Object.fromEntries(rows.map((row) => [row.name.slice(0, 32), [row.because, row.pictures, Boolean(row.looked)]])), {
    [alert.id]: [{ refused: true }, ["came", "drawn"], false],
    [locked.id]: [{ child: "reported", sexual: "reported", reports: ["intimate", "child"] }, ["drawn"], false],
    [shown.id]: [{ person: true }, ["drawn"], true],
  });
  const { name } = rows.find((row) => row.name.startsWith(alert.id));
  assert.deepEqual(base64(await lookAtHeld(world.stores.held, name, "came")), alert.picture);
  await reportHeld(world.stores, name, "1234567");
  const { waiting, reported } = await held(world.stores.held);
  assert.deepEqual([waiting, reported], [2, 1]);
});

test("pictures have a limit of their own, and so has everything else", async () => {
  const session = await world.signIn("often");
  const from = "2001:db8:abcd::7";
  const count = async (times, ...what) => {
    const statuses = [];
    for (let index = 0; index < times; index += 1) statuses.push((await world.ask(...what)).status);
    return statuses;
  };
  // It is counted by the minute of the clock. So all of this has to be in the same one.
  const left = 60_000 - (Date.now() % 60_000);
  if (left < 10_000) await new Promise((go) => setTimeout(go, left + 50));
  // A few at once, as no machine likes hundreds of new connections in one moment.
  const pictures = [];
  while (pictures.length < 310) {
    const some = Array.from({ length: Math.min(40, 310 - pictures.length) }, () => world.ask("GET", `photos/picture/${"e".repeat(32)}`, undefined, { from }));
    pictures.push(...(await Promise.all(some)));
  }
  assert.deepEqual([pictures.filter(({ status }) => status === 404).length, pictures.filter(({ status }) => status === 429).length], [300, 10]);
  // The list is counted by itself, and so nothing of that keeps anybody from taking a photo back.
  assert.ok((await count(22, "GET", "photos", undefined, { from })).includes(429));
  const backs = await count(21, "POST", "photos/take-back", { id: "e".repeat(32) }, { from, session });
  assert.deepEqual([backs[0], backs.at(-1)], [204, 429]);
});

test("the storage in memory of the other tests decides like R2", async () => {
  const [real, pretended] = [world.stores.held, new Storage()];
  const both = async (work) => {
    const [one, two] = [await work(real), await work(pretended)];
    assert.deepEqual(one, two);
    return one;
  };
  const key = "tests/one";
  const nothing = new Headers({ "If-None-Match": "*" });
  await both(async (storage) => Boolean(await storage.put(key, "a", { onlyIf: nothing })));
  await both(async (storage) => Boolean(await storage.put(key, "b", { onlyIf: nothing })));
  const etags = await Promise.all([real, pretended].map(async (storage) => (await storage.head(key)).etag));
  assert.equal(etags[0], etags[1]);
  for (const onlyIf of [{ etagMatches: etags[0] }, { etagMatches: "0".repeat(32) }, { etagDoesNotMatch: etags[0] }, { etagDoesNotMatch: "0".repeat(32) }, { etagDoesNotMatch: "" }]) {
    const has = await both(async (storage) => {
      const there = await storage.get(key, { onlyIf });
      return [Boolean(there), Boolean(there?.body), there?.etag, there?.size];
    });
    assert.equal(has[0], true);
  }
  await real.delete(key);
});

test("writes nothing down", () => assert.deepEqual(world.logged, []));
