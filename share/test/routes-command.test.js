// The review in a terminal, the key, and the storage over Cloudflare's API, each with something made up in place of the real one.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { test } from "node:test";
import { KEYS as TRAIL_KEYS } from "../review/maps.js";
import { Trails } from "../routes/compare.js";
import { invent } from "../routes/invented.js";
import { makeKey, privateKey, publicPart } from "../routes/keychain.js";
import { ROUTE_KEYS } from "../routes/keys.js";
import { RestStorage } from "../routes/rest.js";
import { overview, readRoute } from "../routes/review.js";
import { signRoute, isSigned } from "../routes/sign.js";
import { talk } from "../routes/talk.js";
import { invented } from "./routes-world.js";
import { way } from "./review-world.js";

const trail = (id, line, more = {}) => ({ properties: { id, name: `The ${id}`, may_be_private: null, ...more }, geometry: { type: "LineString", coordinates: line } });
/** Half a circle, so that whoever cuts across leaves it. */
const long = (north) => way(...Array.from({ length: 31 }, (_, step) => [700 * Math.cos((step * Math.PI) / 30), north + 700 * Math.sin((step * Math.PI) / 30)]));
const features = [trail("one", long(0)), trail("two", long(1000)), trail("three", long(2000)), trail("four", long(3000)), trail("shut", long(4000)), trail("doubt", long(5000), { may_be_private: "No record" })];
const trails = new Trails(features, { hikes: { shut: { access: { status: "closed", sections_placed: true }, sections: [] } } });

/** A talk in which a person gives these answers. */
async function told(setup, answers, more) {
  const said = [];
  await talk({ ...setup, trails, tell: (text) => said.push(text), ask: async (question) => (said.push(question), answers.shift() ?? ""), ...more });
  assert.deepEqual(answers, []);
  return said.join("\n");
}

test("a whole talk: keeps, approves, declines, blocks and signs", async () => {
  const setup = await invent(features, trails);
  const before = await overview(setup.storage);
  assert.deepEqual([before.waiting.length, before.reported.length], [5, 1]);
  const names = await Promise.all(before.waiting.map(async (id) => (await readRoute(setup.storage, id)).name));
  const answers = {
    "Evening loop": ["yes"], "CALL 555-0100 FOR CHEAP BOOTS": ["no", "no nonsense", "no name"], "Shortcut I found": ["yes", "what", "block"], "My favorite": ["no closed"], "Around the lake": [""],
  };
  const said = await told(setup, ["keep", ...names.flatMap((name) => answers[name])]);
  for (const text of ["5 routes wait, 0 approved, 1 published, 1 reported", "Reported for: danger", "on no trail we have", "on a closed trail (The shut)", "on land that may be private (The doubt)", "can't be published", "With one of these reasons: name,", "Not one of these", "Only unblocking it before that keeps them", "1 route signed"]) {
    assert.ok(said.includes(text), `${text}\n${said}`);
  }
  const after = await overview(setup.storage);
  assert.deepEqual([after.waiting.length, after.approved.length, after.published.length, after.reported.length, after.blocked.length], [2, 0, 2, 0, 1]);
});

test("a route that can't be read stops neither the talk nor the signing of the others", async () => {
  const setup = await invent(features, trails);
  const { waiting, reported } = await overview(setup.storage);
  const { approve } = await import("../routes/review.js");
  const names = new Map(await Promise.all(waiting.map(async (id) => [(await readRoute(setup.storage, id)).name, id])));
  const good = names.get("Evening loop");
  // In front of all others, whatever its ID is.
  const [waits, isApproved] = ["0".repeat(31) + "1", "0".repeat(31) + "2"];
  for (const id of [waits, isApproved, reported[0].id]) await setup.storage.put(`v1/routes/${id}.json`, "{");
  await setup.storage.put(`v1/approved/${isApproved}.json`, '{"format":1,"sha256":"x"}');
  await approve(setup.storage, await readRoute(setup.storage, good));
  const said = await told(setup, [...Array(waiting.length - 1).fill(""), "yes"]);
  assert.equal(said.match(/What is stored there isn't a route/g).length, 2);
  assert.ok(said.includes(`\n${waits}: What is stored there isn't a route.`) && said.includes(`\n${reported[0].id}: What is stored there isn't a route.`), said);
  // Apart from those that somebody left on purpose, with its ID and nothing of what is in it.
  assert.ok(said.includes(`1 route signed. On the list within 10 minutes.\n1 approved route can't be read, so not signed. To be mended or deleted in the storage:\n  ${isApproved}`), said);
  assert.equal((await setup.storage.get(`v1/routes/${waits}.json`).then((file) => file.text())), "{");
});

test("says how many files the service found damaged", async () => {
  const setup = await invent(features, trails);
  const { list } = setup.storage;
  for (const [unreadable, text] of [["1", "1 file in the storage is damaged"], ["2", "2 files in the storage are damaged"], [undefined, null], ["0", null], ["x", null]]) {
    setup.storage.list = async (how) => (how.prefix === "v1/list.json" ? { objects: [{ key: "v1/list.json", customMetadata: { swept: "1", unreadable } }], truncated: false } : list.call(setup.storage, how));
    const said = await told(setup, [], { isOnlySigning: true });
    assert.ok(text ? said.includes(text) : !said.includes("damaged"), said);
  }
});

test("says once that a damaged account was deleted", async () => {
  const setup = await invent(features, trails);
  await setup.storage.put("v1/damaged.json", '{"format":1}');
  assert.ok((await told(setup, [], { isOnlySigning: true })).includes("An account that couldn't be read was deleted"));
  assert.ok(!(await told(setup, [], { isOnlySigning: true })).includes("An account that couldn't be read"));
});

test("signing alone asks for each, and leaves out what was closed since", async () => {
  const setup = await invent(features, trails);
  const { waiting } = await overview(setup.storage);
  const { approve } = await import("../routes/review.js");
  for (const id of waiting) await approve(setup.storage, await readRoute(setup.storage, id));
  const said = await told(setup, ["yes", "y"], { isOnlySigning: true });
  assert.equal(said.match(/Not signed:/g).length, 3);
  assert.ok(said.includes("1 route signed, 4 left as they are"));
  assert.ok((await told(setup, [], { isOnlySigning: true, signer: null })).includes("no key for the signatures here"));
});

test("makes a key once, hands it on through a pipe only, and never replaces it", async () => {
  let kept = null;
  const asked = [];
  const keychain = async (words, input) => {
    asked.push(words.join(" "));
    if (words[0] === "-i") {
      kept = / -w (\S+)\n$/.exec(input)[1];
      return { status: 0, said: "" };
    }
    return kept ? { status: 0, said: `${kept}\n` } : { status: 44, said: "" };
  };
  assert.equal(await privateKey(keychain), null);
  const key = await makeKey(keychain);
  assert.ok(!asked.some((words) => words.includes(kept)));
  assert.equal(Buffer.from(key, "base64").length, 32);
  assert.equal(publicPart(await privateKey(keychain)), key);
  const route = invented(1);
  assert.ok(await isSigned(route, await signRoute(route, { key: "routes-1", privateKey: kept }), { "routes-1": key }));
  const before = kept;
  await assert.rejects(makeKey(keychain), /already/);
  assert.equal(kept, before);
  // Locked, or the person said no: that isn't "none".
  await assert.rejects(makeKey(async () => ({ status: 51, said: "" })), /doesn't give the key/);
  await assert.rejects(makeKey(async ([word]) => ({ status: word === "-i" ? 1 : 44, said: "" })), /didn't take the key/);
});

test("the app and the service know the same keys for routes, and none of them is for trails", () => {
  const swift = readFileSync(new URL("../../Packages/TrailKit/Sources/TrailKit/Library/LibraryInApp.swift", import.meta.url), "utf8");
  const [, list] = /forRoutes: \[SigningKey\] = \[([^\]]*)\]/.exec(swift);
  const keys = Object.fromEntries([...list.matchAll(/SigningKey\(id: "([^"]+)", base64: "([^"]+)"\)/g)].map(([, id, key]) => [id, key]));
  assert.deepEqual(keys, ROUTE_KEYS);
  for (const [id, key] of Object.entries(TRAIL_KEYS)) assert.ok(!Object.hasOwn(keys, id) && !Object.values(keys).includes(key));
});

test("Cloudflare's API in the shape of a binding", async () => {
  const objects = new Map();
  const more = new Map();
  const asked = [];
  const bucket = `/accounts/${"a".repeat(32)}/r2/buckets/trailgood-routes/objects`;
  const api = createServer(async (request, response) => {
    const url = new URL(request.url, "http://api");
    const parts = [];
    for await (const part of request) parts.push(part);
    asked.push(`${request.method} ${url.pathname}`);
    const say = (status, body) => response.writeHead(status).end(typeof body === "string" ? body : JSON.stringify(body));
    if (request.headers.authorization !== "Bearer good") return say(401, {});
    if (url.pathname === bucket) {
      const keys = [...objects.keys()].filter((key) => key.startsWith(url.searchParams.get("prefix"))).sort();
      const from = Number(url.searchParams.get("cursor") ?? 0);
      const isMore = from + 2 < keys.length;
      return say(200, { success: true, result: keys.slice(from, from + 2).map((key) => ({ key, custom_metadata: more.get(key) ?? {} })), result_info: { is_truncated: isMore, cursor: isMore ? String(from + 2) : "" } });
    }
    const key = url.pathname.slice(bucket.length + 1);
    if (request.method === "PUT") objects.set(key, Buffer.concat(parts).toString());
    if (request.method === "GET" || request.method === "DELETE") if (!objects.has(key)) return say(404, {});
    if (request.method === "DELETE") objects.delete(key);
    return say(200, request.method === "GET" ? objects.get(key) : { success: true });
  });
  await new Promise((ready) => api.listen(0, "127.0.0.1", ready));
  try {
    const storage = new RestStorage({ token: async () => "good", account: "a".repeat(32), api: `http://127.0.0.1:${api.address().port}` });
    const made = await invent(features, trails);
    for (const [key, text] of made.storage.files) await storage.put(key, text);
    assert.deepEqual(await overview(storage), await overview(made.storage));
    await storage.put("v1/list.json", "{}");
    more.set("v1/list.json", { swept: "1", unreadable: "3" });
    assert.equal((await overview(storage)).unreadable, 3);
    const said = await told({ ...made, storage }, ["down other", "", "", "", "", ""]);
    assert.ok(said.includes("It goes."));
    await storage.delete([...objects.keys(), "v1/nothing.json"]);
    assert.equal(objects.size, 0);
    assert.equal(await storage.get("v1/nothing.json"), null);
    await assert.rejects(storage.put("v1/list.json", "", { onlyIf: {} }), /only be done by the service/);
    assert.ok(asked.every((one) => one.split(" ")[1].startsWith(bucket)));
  } finally {
    api.close();
    api.closeAllConnections();
  }
});
