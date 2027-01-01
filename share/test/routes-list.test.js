// How the list is made, with a storage that does one thing at a time and a clock that can be moved: `pnpm test`.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { test } from "node:test";
import { current, edit, takeOff } from "../routes/list.js";
import { AT, linesOf, listOf, toStore } from "../routes/route.js";
import { invented } from "./routes-world.js";

const ACCOUNT = "a".repeat(64);
/** As R2 does it. `before` is called before each request, to do something in between. */
class Storage {
  files = new Map();
  before = async () => {};
  #do = async (what, key, work) => {
    const before = this.before;
    await before(what, key);
    return work();
  };
  #isMet(key, onlyIf) {
    if (!onlyIf) return true;
    const there = this.files.get(key);
    return onlyIf instanceof Headers ? !there : there?.etag === onlyIf.etagMatches;
  }
  set(key, text, { age = 0, customMetadata } = {}) {
    const file = { key, etag: createHash("md5").update(text).digest("hex"), uploaded: new Date(Date.now() - age), customMetadata, saved: text };
    this.files.set(key, file);
    return file;
  }
  #object = (file, isWhole) => file && { ...file, ...(isWhole && { body: file.saved, text: async () => file.saved }) };
  get = (key, { onlyIf } = {}) => this.#do("get", key, () => this.#object(this.files.get(key), this.#isMet(key, onlyIf)) ?? null);
  head = (key) => this.#do("head", key, () => this.#object(this.files.get(key), false) ?? null);
  put = (key, text, { onlyIf, ...more } = {}) => this.#do("put", key, () => (this.#isMet(key, onlyIf) ? this.set(key, text, more) : null));
  delete = (keys) => this.#do("delete", keys, () => [keys].flat().forEach((key) => this.files.delete(key)));
  // Two at a time, so that there is always another page.
  list = ({ prefix, cursor }) => this.#do("list", prefix, () => {
    const all = [...this.files.values()].filter(({ key }) => key.startsWith(prefix)).sort((a, b) => (a.key < b.key ? -1 : 1));
    const rest = all.filter(({ key }) => !cursor || key > cursor);
    return { objects: rest.slice(0, 2), truncated: rest.length > 2, ...(rest.length > 2 && { cursor: rest[1].key }) };
  });
}
const signature = JSON.stringify({ format: 1, key: "routes-1", ed25519: `${"A".repeat(86)}==` });
const add = (storage, route, { account = ACCOUNT, isPublished = true } = {}) => {
  storage.set(AT.route(route.id), toStore(route, account), { customMetadata: { account } });
  const own = JSON.parse(storage.files.get(AT.account(account))?.saved ?? '{"format":1,"sessions":[],"routes":{},"gone":[]}');
  storage.set(AT.account(account), JSON.stringify({ ...own, routes: { ...own.routes, [route.id]: null } }));
  if (isPublished) storage.set(AT.published(route.id), signature);
  return route.id;
};
const idsOf = async (storage) => JSON.parse((await current(storage)).body).routes.map(({ id }) => id);
const HOUR = 3_600_000;
const age = (storage) => storage.set(AT.list, storage.files.get(AT.list).saved, { age: HOUR });

test("is only made anew when it is old", async () => {
  const storage = new Storage();
  const first = add(storage, invented(1));
  assert.deepEqual(await idsOf(storage), [first]);
  const second = add(storage, invented(2));
  assert.deepEqual(await idsOf(storage), [first]);
  age(storage);
  assert.deepEqual(await idsOf(storage), [first, second].sort());
});

test("of many who ask at once, one makes it and nobody waits for that", async () => {
  const storage = new Storage();
  for (let number = 0; number < 5; number += 1) add(storage, invented(number));
  await current(storage);
  add(storage, invented(5));
  age(storage);
  let listed = 0;
  storage.before = async (what, key) => void (listed += what === "list" && key === "v1/accounts/");
  await Promise.all(Array.from({ length: 10 }, () => current(storage)));
  assert.equal(listed, 1);
  assert.equal((await idsOf(storage)).length, 6);
});

test("a route that is taken back while the list is made never comes onto it", async () => {
  // At every single step of it.
  let steps = Infinity;
  for (let at = 0; at < steps; at += 1) {
    const storage = new Storage();
    const [stays, goes] = [add(storage, invented(1)), add(storage, invented(2))];
    storage.set(AT.list, listOf([], "old"), { age: HOUR });
    let count = 0;
    storage.before = async () => {
      if (count++ !== at) return;
      // As the service does it.
      storage.before = async () => {};
      await edit(storage, AT.account(ACCOUNT), (own) => ({ ...own, routes: { [stays]: null }, gone: [goes] }));
      await storage.delete(AT.route(goes));
      await takeOff(storage, new Set([goes]));
      await storage.delete(AT.published(goes));
    };
    await current(storage);
    if (count <= at) {
      steps = at;
      break;
    }
    assert.ok(!storage.files.get(AT.list).saved.includes(goes), `step ${at}`);
    age(storage);
    assert.deepEqual(await idsOf(storage), [stays], `step ${at}`);
  }
  assert.ok(steps > 15, String(steps));
});

test("cut off at any step, the next time puts it right, and the hiker learns why", async () => {
  let steps = Infinity;
  for (let at = 0; at < steps; at += 1) {
    const storage = new Storage();
    const [stays, refused] = [add(storage, invented(1)), add(storage, invented(2))];
    await current(storage);
    storage.set(AT.refused(refused), '{"format":1,"reason":"closed"}');
    storage.set(AT.report(refused, "closed"), '{"format":1}');
    age(storage);
    let count = 0;
    storage.before = async () => {
      if (count++ >= at) throw new Error("Cut off");
    };
    await current(storage).catch(() => {});
    if (count <= at) steps = at;
    storage.before = async () => {};
    age(storage);
    assert.deepEqual(await idsOf(storage), [stays], `step ${at}`);
    assert.deepEqual(JSON.parse(storage.files.get(AT.account(ACCOUNT)).saved).routes, { [stays]: null, [refused]: "closed" }, `step ${at}`);
    age(storage);
    await current(storage);
    assert.deepEqual([...storage.files.keys()].filter((key) => key.includes(refused)), [], `step ${at}`);
  }
  assert.ok(steps > 15, String(steps));
});

test("more than one turn can do is done in the next ones", async () => {
  const storage = new Storage();
  const ids = Array.from({ length: 320 }, (_, number) => add(storage, invented(number % 50)));
  assert.equal((await idsOf(storage)).length, 150);
  for (const id of ids.slice(0, 200)) storage.set(AT.refused(id), '{"format":1,"reason":"name"}');
  for (let turn = 0; turn < 3; turn += 1) {
    age(storage);
    await current(storage);
  }
  assert.deepEqual(await idsOf(storage), ids.slice(200).sort());
  const { routes } = JSON.parse(storage.files.get(AT.account(ACCOUNT)).saved);
  assert.equal(ids.slice(0, 200).every((id) => routes[id] === "name"), true);
  assert.ok(![...storage.files.keys()].some((key) => key.startsWith("v1/refused/")));
});

test("what belongs to nobody any more is thrown away, and old sign-ins too", async () => {
  const storage = new Storage();
  const fine = add(storage, invented(1));
  const orphan = add(storage, invented(2), { account: "b".repeat(64) });
  storage.files.delete(AT.account("b".repeat(64)));
  const gone = "c".repeat(32);
  for (const key of [AT.published(gone), AT.approved(gone), AT.report(gone, "name"), AT.refused("d".repeat(32))]) storage.set(key, '{"format":1}');
  storage.set(AT.nonce("old"), "{}", { age: 2 * HOUR });
  storage.set(AT.nonce("new"), "{}", { age: HOUR / 2 });
  assert.deepEqual(await idsOf(storage), [fine]);
  assert.ok(!storage.files.has(AT.route(orphan)));
  assert.deepEqual([...storage.files.keys()].sort(), [AT.account(ACCOUNT), AT.list, AT.nonce("new"), AT.published(fine), AT.route(fine)].sort());
});

test("a mark or a route that can't be read stops nothing", async () => {
  const storage = new Storage();
  const fine = add(storage, invented(1));
  const [one, two] = [add(storage, invented(2)), add(storage, invented(3))];
  storage.set(AT.published(one), '{"format":1,"key":"\\n","ed25519":"x"}');
  storage.set(AT.route(two), "{}", { customMetadata: { account: ACCOUNT } });
  assert.deepEqual(await idsOf(storage), [fine]);
});

test("with a few thousand routes it is as large as README.md says", () => {
  const line = "abcdefgh".repeat(88);
  const lines = Array.from({ length: 3000 }, (_, number) => JSON.stringify({ ...invented(1), name: "Something, there and back", line, key: "routes-1", ed25519: "A".repeat(88), number }));
  const list = listOf(lines, "0".repeat(16));
  assert.equal(linesOf(list).length, 3000);
  assert.ok(list.length > 2_500_000 && list.length < 3_100_000, String(list.length));
});
