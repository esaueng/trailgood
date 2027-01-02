// What a person does with routes: the modules for the review, without a Worker. `pnpm test`.
import assert from "node:assert/strict";
import { generateKeyPairSync, verify } from "node:crypto";
import { readFileSync, readdirSync } from "node:fs";
import { test } from "node:test";
import { compareRoute, Trails } from "../routes/compare.js";
import { ROUTE_KEYS } from "../routes/keys.js";
import { MemoryStorage } from "../routes/rest.js";
import * as review from "../routes/review.js";
import { AT, encode, lengthOf, message, toStore } from "../routes/route.js";
import { isSigned, signRoute } from "../routes/sign.js";
import { invented } from "./routes-world.js";
import { sent, way } from "./review-world.js";

const ACCOUNT = "a".repeat(64);
const pair = generateKeyPairSync("ed25519");
const KEYS = { test: Buffer.from(pair.publicKey.export({ format: "jwk" }).x, "base64url").toString("base64") };
const signer = { key: "test", privateKey: pair.privateKey.export({ format: "der", type: "pkcs8" }).toString("base64") };
const accountWith = (...routes) => JSON.stringify({ format: 1, sessions: [], routes: Object.fromEntries(routes.map(({ id }) => [id, null])), gone: [] });
const storageWith = (...routes) => new MemoryStorage({ [AT.account(ACCOUNT)]: accountWith(...routes), ...Object.fromEntries(routes.map((route) => [AT.route(route.id), toStore(route, ACCOUNT)])) });
const fails = (code, work) => assert.rejects(work, (error) => error.code === code && error.name === "Error" && error.message.length > 10);

test("approving publishes nothing, and signing is another step", async () => {
  const route = invented(1);
  const storage = storageWith(route);
  assert.deepEqual(await review.overview(storage), { waiting: [route.id], approved: [], published: [], reported: [], blocked: [], unreadable: 0 });
  const read = await review.readRoute(storage, route.id);
  assert.deepEqual([read.name, read.length, read.line, read.account, read.state], [route.name, route.length, route.line, ACCOUNT, "waiting"]);
  assert.deepEqual(read.places[1], [44.5019, -84.6998]);

  const signature = await signRoute(read, signer);
  await fails("state", review.publish(storage, read, signature, KEYS));
  await review.approve(storage, read);
  assert.deepEqual((await review.overview(storage)).approved, [route.id]);
  assert.equal(storage.files.has(AT.published(route.id)), false);

  const seen = [];
  const done = await review.signApproved(storage, signer, ({ name }) => seen.push(name) && false, KEYS);
  assert.deepEqual([done, seen], [{ signed: [], left: [route.id], unreadable: [] }, [route.name]]);
  // Only a clear yes.
  assert.deepEqual((await review.signApproved(storage, signer, () => "yes", KEYS)).signed, []);
  assert.deepEqual(await review.signApproved(storage, signer, () => true, KEYS), { signed: [route.id], left: [], unreadable: [] });
  assert.equal((await review.readRoute(storage, route.id)).state, "published");
  const { key, ed25519 } = JSON.parse(storage.files.get(AT.published(route.id)));
  const text = `TrailGood route 1\ntest\n${route.id}\n${route.length}\n${route.line}\n${route.name}`;
  assert.equal(key, "test");
  assert.ok(verify(null, Buffer.from(text), pair.publicKey, Buffer.from(ed25519, "base64")));
  // Again is as good.
  await review.publish(storage, read, signature, KEYS);
});

test("a route that isn't what was shown or approved is neither approved nor published", async () => {
  const route = invented(2);
  const storage = storageWith(route);
  const read = await review.readRoute(storage, route.id);
  for (const change of [{ name: "Other" }, { length: read.length + 1 }, { line: invented(3).line }]) await fails("changed", review.approve(storage, { ...read, ...change }));
  await review.approve(storage, read);
  storage.files.set(AT.route(route.id), toStore({ ...route, name: "Other" }, ACCOUNT));
  const other = await review.readRoute(storage, route.id);
  await fails("changed", review.publish(storage, other, await signRoute(other, signer), KEYS));
  await fails("changed", review.publish(storage, read, await signRoute(read, signer), KEYS));
});

test("only a route that its account lists is shown, approved and signed", async () => {
  const [route, other] = [invented(7), invented(8)];
  const ways = { "doesn't list it": [accountWith(other), "gone"], "isn't there": [undefined, "gone"], "can't be read": ["{", "unreadable"] };
  for (const [way, [text, code]] of Object.entries(ways)) {
    const storage = storageWith(route);
    const [key, good] = [AT.account(ACCOUNT), storage.files.get(AT.account(ACCOUNT))];
    const change = () => (text === undefined ? storage.files.delete(key) : storage.files.set(key, text));
    const read = await review.readRoute(storage, route.id);
    change();
    if (code === "gone") assert.equal(await review.readRoute(storage, route.id), null, way);
    else await fails(code, review.readRoute(storage, route.id));
    await fails(code, review.approve(storage, read));
    storage.files.set(key, good);
    await review.approve(storage, read);
    change();
    await fails(code, review.publish(storage, read, await signRoute(read, signer), KEYS));
    assert.deepEqual(await review.signApproved(storage, signer, () => true, KEYS), { signed: [], left: [], unreadable: code === "gone" ? [] : [route.id] }, way);
    assert.ok(!storage.files.has(AT.published(route.id)), way);
  }
  // What is published already can be taken down all the same.
  const storage = storageWith(route);
  storage.files.set(AT.published(route.id), '{"format":1}');
  storage.files.set(AT.account(ACCOUNT), "{");
  await review.takeDown(storage, route.id, "name");
  assert.equal((await review.readRoute(storage, route.id)).state, "refused");
});

test("only a key that the app knows signs", async () => {
  const route = invented(4);
  const storage = storageWith(route);
  const read = await review.readRoute(storage, route.id);
  await review.approve(storage, read);
  const other = generateKeyPairSync("ed25519").privateKey.export({ format: "der", type: "pkcs8" }).toString("base64");
  await fails("key", review.publish(storage, read, await signRoute(read, { key: "test", privateKey: other }), KEYS));
  await fails("key", review.publish(storage, read, await signRoute(read, { ...signer, key: "toString" }), KEYS));
  // Without other keys given, only ours counts, and this isn't it.
  await fails("key", review.publish(storage, read, await signRoute(read, signer)));
  const wrong = "bm90IGEga2V5";
  await assert.rejects(signRoute(read, { key: "test", privateKey: wrong }), (error) => error.code === "key" && !error.message.includes(wrong));
  const good = await signRoute(read, signer);
  for (const change of [{ id: "0".repeat(32) }, { name: "Other" }, { length: 1 }, { line: "??" }]) assert.equal(await isSigned({ ...read, ...change }, good, KEYS), false);
  assert.equal(await isSigned(read, good, KEYS), true);
  const key = await crypto.subtle.importKey("pkcs8", Buffer.from(signer.privateKey, "base64"), "Ed25519", false, ["sign"]);
  assert.deepEqual(await signRoute(read, { key: "test", privateKey: key }), good);
});

test("declines, takes down, blocks and settles, each only where it fits", async () => {
  const [one, two] = [invented(5), invented(6)];
  const storage = storageWith(one, two);
  await fails("reason", review.decline(storage, one.id, "because"));
  await fails("state", review.takeDown(storage, one.id, "name"));
  await review.decline(storage, one.id, "name");
  const declined = await review.readRoute(storage, one.id);
  assert.deepEqual([declined.state, declined.reason], ["refused", "name"]);
  await fails("state", review.approve(storage, declined));
  assert.deepEqual((await review.overview(storage)).waiting, [two.id]);

  const read = await review.readRoute(storage, two.id);
  await review.approve(storage, read);
  await review.block(storage, ACCOUNT);
  assert.deepEqual((await review.overview(storage)).blocked, [ACCOUNT]);
  await fails("blocked", review.approve(storage, read));
  await fails("blocked", review.publish(storage, read, await signRoute(read, signer), KEYS));
  await review.unblock(storage, ACCOUNT);
  await review.publish(storage, read, await signRoute(read, signer), KEYS);
  await fails("state", review.decline(storage, two.id, "name"));
  for (const reason of ["closed", "name"]) storage.files.set(AT.report(two.id, reason), '{"format":1}');
  assert.deepEqual((await review.overview(storage)).reported, [{ id: two.id, reasons: ["closed", "name"] }]);
  await review.settle(storage, two.id);
  assert.deepEqual((await review.overview(storage)).reported, []);
  await review.takeDown(storage, two.id, "other");
  assert.deepEqual((await review.overview(storage)).published, []);

  assert.equal(await review.readRoute(storage, "f".repeat(32)), null);
  assert.equal(await review.readRoute(storage, "../list"), null);
  await fails("gone", review.decline(storage, "f".repeat(32), "name"));
  for (const account of ["", "../x", undefined]) await fails("gone", review.block(storage, account));
  await fails("gone", review.settle(storage, "x"));
  storage.files.set(AT.route(one.id), '{"format":1}');
  storage.files.delete(AT.refused(one.id));
  await fails("unreadable", review.readRoute(storage, one.id));
});

// Trails in an invented bit of country, in m to the east and north.
const MAIN = way([0, 0], [1000, 0], [2000, 300]);
const trail = (id, line, more = {}) => ({ properties: { id, name: `The ${id}`, may_be_private: null, ...more }, geometry: { type: "LineString", coordinates: line } });
const shut = (status, more = {}, lines) => ({ access: { status, sections_placed: true, ...more }, sections: lines ? [{ kind: "closed", lines }] : [] });
const compared = (line, features, hikes = {}) => compareRoute({ line: encode(sent(line)) }, new Trails(features, { hikes }));
const none = { off: 0, closed: 0, private: 0 };
const counts = ({ off, closed, private: inDoubt }) => ({ off: off.length, closed: closed.length, private: inDoubt.length });

test("a route on our trails is good, and says which they are", () => {
  const side = trail("side", way([1000, 0], [1000, 800]));
  const found = compared(way([100, 2], [1000, 0], [1000, 700]), [trail("main", MAIN), side, trail("far", way([0, 90], [2000, 90]))], { main: { access: { status: "unknown" } } });
  assert.deepEqual([found.isGood, counts(found)], [true, none]);
  assert.deepEqual(found.along.map(({ id, length }) => [id, Math.round(length / 50) * 50]), [["main", 900], ["side", 700]]);
});

test("a stretch on no trail is found, also a short one", () => {
  const found = compared(way([0, 0], [500, 0], [500, 60], [560, 60], [560, 0], [900, 0]), [trail("main", MAIN)]);
  assert.deepEqual([found.isGood, counts(found)], [false, { ...none, off: 1 }]);
  assert.ok(Math.abs(found.off[0].length - 156) < 12, String(found.off[0].length));
  assert.ok(Math.abs(found.off[0].places[0][0] - 44.5) < 0.001 && found.off[0].places[0][1] < -84);
  assert.equal(compared(way([0, 500], [900, 500]), [trail("main", MAIN)]).off.length, 1);
  // Nothing at all around it.
  assert.equal(compared(way([0, 500], [900, 500]), []).isGood, false);
});

test("a closed part is found, and one that only crosses isn't in the way", () => {
  const route = way([0, 0], [900, 0]);
  const main = trail("main", MAIN);
  const part = shut("partly_closed", {}, [way([300, 0], [400, 0])]);
  const found = compared(route, [main], { main: part });
  assert.deepEqual(counts(found), { ...none, closed: 1 });
  assert.ok(Math.abs(found.closed[0].length - 120) < 25, String(found.closed[0].length));
  assert.deepEqual(found.closed[0].trails, [{ id: "main", name: "The main" }]);
  assert.equal(compared(way([500, 0], [900, 0]), [main], { main: part }).isGood, true);
  assert.equal(compared(route, [main], { main: shut("closed") }).isGood, false);
  // Nobody knows where: all of it counts, as in the app.
  assert.equal(compared(route, [main], { main: shut("partly_closed") }).isGood, false);
  assert.equal(compared(way([500, 0], [900, 0]), [main], { main: { ...part, access: { ...part.access, sections_placed: false } } }).isGood, false);
  const across = trail("across", way([450, -300], [450, 300]));
  assert.equal(compared(route, [main, across], { across: shut("closed") }).isGood, true);
  // The same path in two hikes, one of which is closed.
  assert.equal(compared(route, [main, trail("twin", MAIN)], { twin: shut("closed") }).isGood, false);
});

test("land that may be private is found, unless another trail there is without doubt", () => {
  const route = way([0, 0], [900, 0]);
  const inDoubt = trail("main", MAIN, { may_be_private: "No record" });
  assert.deepEqual(counts(compared(route, [inDoubt])), { ...none, private: 1 });
  assert.equal(compared(route, [inDoubt, trail("twin", MAIN)]).isGood, true);
});

test("a route that was thinned by 3 m is still on its trail", () => {
  const wavy = way(...Array.from({ length: 200 }, (_, step) => [step * 10, 3 * Math.sin(step)]));
  assert.equal(compared(way([0, 0], [1990, 0]), [trail("wavy", wavy)]).isGood, true);
});

test("the modules for the review run anywhere, ask no server and log nothing", () => {
  const folder = new URL("../routes/", import.meta.url);
  const pure = ["compare.js", "keys.js", "problem.js", "review.js", "route.js", "sign.js"];
  for (const name of readdirSync(folder).filter((name) => name.endsWith(".js"))) {
    const text = readFileSync(new URL(name, folder), "utf8");
    if (pure.includes(name)) for (const word of ["node:", "console.", "fetch(", "process.", "Buffer", "Date"]) assert.ok(!text.includes(word), `${name}: ${word}`);
    if (["apple.js", "list.js", "service.js"].includes(name)) assert.ok(!text.includes("console."), name);
  }
  const needed = readFileSync(new URL("compare.js", folder), "utf8").match(/from "([^"]+)"/g);
  assert.deepEqual(needed, ['from "../review/compare.js"', 'from "./route.js"']);
  assert.ok(!/^import/m.test(readFileSync(new URL("../review/compare.js", import.meta.url), "utf8")));
});

test("README.md says the same as the code", () => {
  const readme = readFileSync(new URL("../README.md", import.meta.url), "utf8");
  for (const name of Object.keys(review)) assert.ok(readme.includes(`\`${name}(`), name);
  assert.ok(lengthOf([[44, -84], [44.01, -84]]) > 1111);
  assert.equal(new TextDecoder().decode(message({ id: "i", name: "n", length: 1, line: "l" }, "k")), "TrailGood route 1\nk\ni\n1\nl\nn");
  assert.deepEqual(Object.keys(ROUTE_KEYS), ["routes-1"]);
});
