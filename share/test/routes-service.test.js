// Sending routes, taking them back, and the list that phones get: `pnpm test`.
import assert from "node:assert/strict";
import { generateKeyPairSync } from "node:crypto";
import { readFileSync } from "node:fs";
import { after, before, test } from "node:test";
import { approve, block, decline, publish, readRoute, takeDown, unblock } from "../routes/review.js";
import { decode, encode, isName, ROUTE, routeIn } from "../routes/route.js";
import { isSigned, signRoute } from "../routes/sign.js";
import { Storage } from "./routes-storage.js";
import { invented, world } from "./routes-world.js";

const pair = generateKeyPairSync("ed25519");
const KEYS = { test: Buffer.from(pair.publicKey.export({ format: "jwk" }).x, "base64url").toString("base64") };
const signer = { key: "test", privateKey: pair.privateKey.export({ format: "der", type: "pkcs8" }).toString("base64") };

let here;
before(async () => (here = await world()));
after(() => here.close());
/** As a person does it: with the real storage of the Worker. */
const release = async (id) => {
  const route = await readRoute(here.storage, id);
  await approve(here.storage, route);
  await publish(here.storage, route, await signRoute(route, signer), KEYS);
};
const stateOf = async (id, session) => (await here.standing(session)).routes.find((route) => route.id === id);
const isListed = async (id) => (await here.list()).some((route) => route.id === id);

test("the storage in the tests tells uploads apart as R2 does", async () => {
  const [text, folder] = ["{", "v1/uploads/"];
  const key = `${folder}a.json`;
  const answers = [];
  for (const storage of [here.storage, new Storage()]) {
    const first = await storage.put(key, text, { customMetadata: { account: "a" } });
    const [early, late] = [0, 1000].map((more) => new Date(first.uploaded.getTime() + more));
    const isWritten = async (onlyIf, name = key) => Boolean(await storage.put(name, text, { onlyIf, customMetadata: { account: "a" } }));
    const found = [
      await isWritten({ uploadedBefore: early }),
      await isWritten({ etagMatches: "0".repeat(32), uploadedBefore: late }),
      // The time doesn't count beside an ETag that fits.
      await isWritten({ etagMatches: first.etag, uploadedBefore: early }),
      await isWritten(new Headers({ "If-None-Match": "*" })),
      await isWritten({ etagMatches: first.etag }, `${folder}b.json`),
      await isWritten({ uploadedBefore: early }, `${folder}c.json`),
    ];
    const second = await storage.head(key);
    const { objects } = await storage.list({ prefix: key, include: ["customMetadata"] });
    const [bare] = (await storage.list({ prefix: key })).objects;
    answers.push([...found, second.etag === first.etag, second.version === first.version, objects.map(({ version, etag }) => [version === second.version, etag]), objects[0].customMetadata.account, bare.customMetadata?.account]);
    await storage.delete([key, `${folder}c.json`]);
  }
  assert.deepEqual(answers[0], [false, false, true, false, false, true, true, false, [[true, answers[0][8][0][1]]], "a", undefined]);
  assert.deepEqual(answers[1], answers[0]);
});

test("the app and the service understand the same", async () => {
  // The app has the same file in its tests.
  const example = JSON.parse(readFileSync(new URL("route-example.json", import.meta.url), "utf8"));
  const [{ key, ed25519, ...route }] = example.list.routes;
  assert.deepEqual(routeIn(route), route);
  assert.equal(encode(example.places), route.line);
  assert.deepEqual(decode(route.line), example.places);
  assert.ok(await isSigned(route, { key, ed25519 }, { [key]: example.publicKey }));
  assert.ok(!(await isSigned({ ...route, name: "Another" }, { key, ed25519 }, { [key]: example.publicKey })));
  assert.deepEqual(example.goodNames.filter((name) => !isName(name)), []);
  assert.deepEqual(example.badNames.filter(isName), []);
});

test("switched off, each address answers like one that doesn't exist", async () => {
  for (const isOn of ["off", "", "On"]) {
    const off = await world({ isOn });
    try {
      const bare = ({ status, text, headers }) => [status, text, [...headers].filter(([name]) => !["date", "cf-ray"].includes(name))];
      for (const method of ["GET", "POST", "DELETE"]) {
        const nothing = bare(await off.ask(method, "nothing-here"));
        for (const path of ["routes", "routes/take-back", "routes/report", "account", "account/sign-in", "account/delete"]) {
          assert.deepEqual(bare(await off.ask(method, path)), nothing, `${method} ${path}`);
        }
      }
      assert.equal((await off.ask("POST", "account/sign-in", off.proof("x"))).status, 404);
      // It isn't counted either.
      for (let turn = 0; turn < 25; turn += 1) assert.equal((await off.ask("GET", "routes", undefined, { from: "203.0.113.9" })).status, 404);
      assert.deepEqual([await off.files(), off.apple.said], [[], []]);
    } finally {
      await off.close();
    }
  }
});

test("a route waits, is published once it is signed, and is gone when it is taken back", async () => {
  const session = await here.signIn("walker");
  const route = invented(1);
  assert.deepEqual([(await here.publish(route, session)).status, (await here.publish(route, session)).status], [201, 200]);
  assert.deepEqual(await stateOf(route.id, session), { id: route.id, name: route.name, state: "waiting" });
  assert.equal(await isListed(route.id), false);

  const read = await readRoute(here.storage, route.id);
  await approve(here.storage, read);
  // A yes alone publishes nothing, and the hiker isn't told of it.
  assert.equal(await isListed(route.id), false);
  assert.equal((await stateOf(route.id, session)).state, "waiting");

  await publish(here.storage, read, await signRoute(read, signer), KEYS);
  assert.equal((await stateOf(route.id, session)).state, "published");
  const listed = (await here.list()).find(({ id }) => id === route.id);
  assert.deepEqual(Object.keys(listed), ["id", "name", "length", "line", "key", "ed25519"]);
  assert.deepEqual([listed.name, listed.length, listed.line], [route.name, route.length, route.line]);
  assert.ok(await isSigned(listed, listed, KEYS));

  // At once, without the list getting old first.
  assert.equal((await here.takeBack(route.id, session)).status, 204);
  assert.ok(!(await here.ask("GET", "routes")).text.includes(route.id));
  assert.deepEqual(await here.standing(session), { format: 1, blocked: false, routes: [] });
  assert.ok(!(await here.files()).some((key) => key.includes(route.id)));
  const late = await here.publish(route, session);
  assert.deepEqual([late.status, late.error], [410, "takenBack"]);
  assert.equal((await here.takeBack(route.id, session)).status, 204);
});

test("the list says nothing about who or when", async () => {
  const session = await here.signIn("quiet");
  const route = invented(2);
  await here.publish({ ...route, author: "somebody", date: "2026-12-31", account: "x" }, session);
  await release(route.id);
  await here.list();
  const { text, headers } = await here.ask("GET", "routes");
  for (const what of [session.split(".")[0], "somebody", "2026-12", "author"]) assert.ok(!text.includes(what), what);
  assert.equal(headers.get("cache-control"), "no-store");
  for (const header of ["etag", "last-modified", "set-cookie"]) assert.equal(headers.get(header), null);
  const stored = JSON.parse(await (await here.storage.get(`v1/routes/${route.id}.json`)).text());
  assert.deepEqual(Object.keys(stored), ["format", "account", "name", "length", "line"]);
  // One line for each, as the service takes them out by line.
  assert.equal(text.split("\n").length, JSON.parse(text).routes.length + 2);
});

test("taken back before it came, it never comes", async () => {
  const session = await here.signIn("quick");
  const route = invented(3);
  assert.equal((await here.takeBack(route.id, session)).status, 204);
  assert.equal((await here.publish(route, session)).status, 410);
  // And when both come at once, one of them wins, but nothing stays that the hiker doesn't know of.
  for (let turn = 0; turn < 6; turn += 1) {
    const other = invented(4);
    const [sent] = await Promise.all([here.publish(other, session), here.takeBack(other.id, session)]);
    assert.ok([201, 410].includes(sent.status), String(sent.status));
    assert.ok(!(await here.files()).includes(`v1/routes/${other.id}.json`));
  }
});

test("nobody can take back, replace or see the route of somebody else", async () => {
  const [mine, other] = [await here.signIn("mine"), await here.signIn("other")];
  const route = invented(5);
  await here.publish(route, mine);
  await release(route.id);
  const no = await here.takeBack(route.id, other);
  assert.deepEqual([no.status, no.error], [403, "notYours"]);
  for (const sent of [route, { ...route, name: "Another name" }]) {
    const answer = await here.publish(sent, other);
    assert.deepEqual([answer.status, answer.error], [409, "taken"]);
  }
  assert.equal((await here.publish({ ...route, name: "Another name" }, mine)).error, "taken");
  assert.deepEqual((await here.standing(other)).routes, []);
  assert.equal((await stateOf(route.id, mine)).state, "published");
  assert.ok(await isListed(route.id));
});

test("a refused route is deleted, and the hiker reads why until they take it back", async () => {
  const session = await here.signIn("refused");
  const [waiting, published] = [invented(6), invented(7)];
  for (const route of [waiting, published]) await here.publish(route, session);
  await release(published.id);
  assert.ok(await isListed(published.id));
  await decline(here.storage, waiting.id, "name");
  await takeDown(here.storage, published.id, "closed");
  // At once, also before the service has carried it out.
  assert.deepEqual(await stateOf(waiting.id, session), { id: waiting.id, name: waiting.name, state: "refused", reason: "name" });
  assert.equal(await isListed(published.id), false);
  assert.deepEqual(await stateOf(waiting.id, session), { id: waiting.id, state: "refused", reason: "name" });
  assert.deepEqual(await stateOf(published.id, session), { id: published.id, state: "refused", reason: "closed" });
  assert.ok(!(await here.files()).some((key) => key.includes(waiting.id) || key.includes(published.id)));
  // The phone tries again, as it didn't hear the answer: it doesn't wait again.
  assert.equal((await here.publish(waiting, session)).status, 200);
  assert.equal((await stateOf(waiting.id, session)).state, "refused");
  await here.takeBack(waiting.id, session);
  assert.equal(await stateOf(waiting.id, session), undefined);
});

test("blocking an account takes all its routes away, and nobody else's", async () => {
  const [bad, good] = [await here.signIn("bad"), await here.signIn("good")];
  const [one, two, fine] = [invented(8), invented(9), invented(10)];
  await here.publish(one, bad);
  await here.publish(two, bad);
  await here.publish(fine, good);
  await release(one.id);
  await release(fine.id);
  await block(here.storage, bad.split(".")[0]);
  const ids = (await here.list()).map(({ id }) => id);
  assert.deepEqual([ids.includes(one.id), ids.includes(fine.id)], [false, true]);
  assert.ok(!(await here.files()).some((key) => key.includes(one.id) || key.includes(two.id)));
  assert.deepEqual(await here.standing(bad), { format: 1, blocked: true, routes: [] });
  assert.equal((await here.publish(invented(11), bad)).error, "blocked");
  // Taking back still works.
  assert.equal((await here.takeBack(two.id, bad)).status, 204);
});

test("a wrong block can be undone until the list is made the next time, and not after that", async () => {
  const session = await here.signIn("mistaken");
  const account = session.split(".")[0];
  const route = invented(16);
  await here.publish(route, session);
  await release(route.id);
  assert.ok(await isListed(route.id));
  await block(here.storage, account);
  // Still there for the phones: nothing is done before the list is made.
  assert.ok((await here.ask("GET", "routes")).text.includes(route.id));
  await unblock(here.storage, account);
  assert.ok(await isListed(route.id));
  assert.equal((await stateOf(route.id, session)).state, "published");

  await block(here.storage, account);
  assert.equal(await isListed(route.id), false);
  await unblock(here.storage, account);
  assert.equal(await isListed(route.id), false);
  assert.deepEqual(await here.standing(session), { format: 1, blocked: false, routes: [] });
  assert.ok(!(await here.files()).some((key) => key.includes(route.id)));
});

test("an account has at most so many routes", async () => {
  const session = await here.signIn("busy");
  const routes = Array.from({ length: ROUTE.routes }, (_, number) => invented(20 + number));
  for (const route of routes) assert.equal((await here.publish(route, session)).status, 201);
  const more = invented(50);
  const no = await here.publish(more, session);
  assert.deepEqual([no.status, no.error], [409, "tooMany"]);
  assert.equal((await here.publish(routes[0], session)).status, 200);
  await here.takeBack(routes[0].id, session);
  // Two at once, and one place.
  const both = await Promise.all([here.publish(more, session), here.publish(invented(51), session)]);
  assert.deepEqual(both.map(({ status }) => status).sort(), [201, 409]);
  assert.equal((await here.standing(session)).routes.length, ROUTE.routes);
});

test("anybody can report a route, which changes nothing for others", async () => {
  const session = await here.signIn("reported");
  const [route, waiting] = [invented(12), invented(13)];
  await here.publish(route, session);
  await here.publish(waiting, session);
  await release(route.id);
  const report = (id, reason) => here.ask("POST", "routes/report", { id, reason });
  for (const [id, reason] of [[route.id, "closed"], [route.id, "closed"], [route.id, "a newer reason"], [waiting.id, "name"], ["f".repeat(32), "name"]]) {
    assert.equal((await report(id, reason)).status, 204);
  }
  const about = (await here.files()).filter((key) => key.startsWith("v1/reports/"));
  assert.deepEqual(about, [`v1/reports/${route.id}/closed.json`, `v1/reports/${route.id}/other.json`]);
  assert.equal(await (await here.storage.get(about[0])).text(), '{"format":1}');
  assert.ok(await isListed(route.id));
  for (const body of [{ id: "../list", reason: "name" }, { id: route.id }, { id: [route.id], reason: "name" }]) {
    assert.equal((await here.ask("POST", "routes/report", body)).error, "unreadable");
  }
});

test("refuses whatever isn't a route", async () => {
  const session = await here.signIn("careless");
  const good = invented(14);
  const places = decode(good.line);
  const bad = {
    unreadable: [{ id: "x" }, { id: good.id.toUpperCase() }, { id: undefined }, { id: [good.id] }],
    name: [
      "", " ", "a".repeat(81), "...", "a\nb", "a\u0000b", "a\u200bb", "a\u202eb", "a\u3164b", "a\ufe0fb", "see example.com", "https://x", "www.x", "me@x", "@me", "a  b", " a",
      "loop \u{1f600}", "Z\u0351\u0352\u0353algo", "a\u0308", "<b>", "a|b", "$5", null, 7, ["a"],
    ].map((name) => ({ name })),
    line: [
      { length: 399 }, { length: 2050.5 }, { length: "2050" }, { length: 1500 }, { length: 3000 }, { length: 200_000 }, { length: undefined },
      { line: "" }, { line: undefined }, { line: [[44, -84]] }, { line: `${good.line} ` }, { line: good.line.slice(0, -1) }, { line: encode(places.slice(0, 1)) },
      { line: encode(places.map(([lat, lon]) => [lat - 5, lon])) }, { line: encode([...places.slice(0, 20), places[19], places[20]]) },
      // Another spelling of the same number.
      { line: `${good.line.slice(0, -1)}${String.fromCharCode(good.line.charCodeAt(good.line.length - 1) + 32)}?` },
      { line: encode(Array.from({ length: 4001 }, (_, step) => [44.5 + (step % 2) * 1e-4, -84.7])), length: 45_000 },
    ],
  };
  for (const [word, changes] of Object.entries(bad)) {
    for (const change of changes) {
      const answer = await here.publish({ ...good, ...change }, session);
      assert.deepEqual([answer.status, answer.error], [400, word], JSON.stringify(change).slice(0, 80));
    }
  }
  const raw = async (body, headers) => {
    const { status, error } = await here.ask("POST", "routes", body, { session, headers });
    return [status, error];
  };
  assert.deepEqual(await raw("{"), [400, "unreadable"]);
  assert.deepEqual(await raw("null"), [400, "unreadable"]);
  assert.deepEqual(await raw(JSON.stringify({ ...good, format: 2 })), [400, "unreadable"]);
  assert.deepEqual(await raw(JSON.stringify(good), { "Content-Type": "text/plain" }), [400, "unreadable"]);
  assert.deepEqual(await raw(JSON.stringify({ ...good, format: 1, more: "x".repeat(ROUTE.body) })), [413, "tooLarge"]);
  assert.deepEqual((await here.standing(session)).routes, []);
  for (const name of ["Mt. Pleasant, 5 mi + back", "Ünïcode’s “loop”", "a".repeat(80), "森の道", "№ 7"]) {
    const answer = await here.publish(invented(15, { name }), session);
    assert.ok(name === "№ 7" ? answer.status === 400 : answer.status === 201, name);
  }
});

test("only those ways to ask, and not too often", async () => {
  assert.equal((await here.ask("DELETE", "routes")).headers.get("allow"), "GET, POST");
  assert.equal((await here.ask("GET", "account/delete")).status, 405);
  for (const path of ["routes/", "routes?x=1", "route", "account/sign-in/", "routes/constructor"]) assert.equal((await here.ask("GET", path)).status, 404);
  const from = "203.0.113.77";
  const statuses = [];
  for (let turn = 0; turn < 22; turn += 1) statuses.push((await here.ask("POST", "routes/report", { id: "0".repeat(32), reason: "name" }, { from })).status);
  assert.equal(statuses[0], 204);
  assert.equal(statuses.at(-1), 429);
  assert.equal((await here.ask("GET", "routes", undefined, { from })).status, 200);
});

test("nothing is logged", () => assert.deepEqual(here.logged, []));
