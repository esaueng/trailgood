// How the list is made, with a storage that does one thing at a time and a clock that can be moved: `pnpm test`.
import assert from "node:assert/strict";
import { mock, test } from "node:test";
import { edit, takeOff } from "../routes/gone.js";
import { current } from "../routes/list.js";
import { AT, linesOf, listOf, numberOf, toStore } from "../routes/route.js";
import { Storage } from "./routes-storage.js";
import { invented } from "./routes-world.js";

const ACCOUNT = "a".repeat(64);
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
/** As if everything had last been looked at an hour ago. */
const OLD = { age: HOUR, customMetadata: { swept: String(Date.now() - HOUR) } };
const age = (storage) => storage.set(AT.list, storage.files.get(AT.list).saved, OLD);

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
  storage.before = async (what, key) => void (listed += what === "list" && key === "v1/blocked/");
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
    storage.set(AT.list, listOf([], "old", 1), OLD);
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

test("routes that are taken back all the time put nothing else off", async () => {
  mock.timers.enable({ apis: ["Date"], now: Date.now() });
  try {
    const storage = new Storage();
    const go = Array.from({ length: 6 }, (_, number) => add(storage, invented(number)));
    await current(storage);
    const [signed, refused] = [add(storage, invented(7)), add(storage, invented(8))];
    storage.set(AT.refused(refused), '{"format":1,"reason":"closed"}');
    const seen = [];
    for (const id of go) {
      mock.timers.tick(4 * 60_000);
      await storage.delete(AT.route(id));
      await takeOff(storage, new Set([id]));
      seen.push((await idsOf(storage)).includes(signed));
    }
    // After 4, 8, 12, … minutes.
    assert.deepEqual(seen, [false, false, true, true, true, true]);
    assert.ok(!storage.files.has(AT.route(refused)));
  } finally {
    mock.timers.reset();
  }
});

test("each list has a higher number than the one before, whatever the clock says", async () => {
  mock.timers.enable({ apis: ["Date"], now: Date.now() });
  try {
    const storage = new Storage();
    const numbers = [];
    const put = storage.put;
    storage.put = async (key, text, more) => {
      const done = await put(key, text, more);
      if (done && key === AT.list) numbers.push(numberOf(text));
      return done;
    };
    const ids = [1, 2, 3].map((number) => add(storage, invented(number)));
    await current(storage);
    assert.equal(numbers[0], Date.now());
    // Two at the same moment, and then one from before.
    await Promise.all(ids.slice(0, 2).map((id) => takeOff(storage, new Set([id]))));
    mock.timers.setTime(Date.now() - 2 * HOUR);
    await takeOff(storage, new Set([ids[2]]));
    await current(storage);
    assert.ok(numbers.length >= 6, String(numbers));
    assert.deepEqual(numbers, [...new Set(numbers)].sort((a, b) => a - b));
    assert.equal(JSON.parse(storage.files.get(AT.list).saved).number, numbers.at(-1));
    // A storage that is made anew goes on higher too, as these are milliseconds.
    mock.timers.setTime(Date.now() + 3 * HOUR);
    storage.files.clear();
    await current(storage);
    assert.ok(numbers.at(-1) > numbers.at(-3));
  } finally {
    mock.timers.reset();
  }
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
  // Without a list, such as when it was lost, nobody gets a part of it: phones would throw the other routes away.
  assert.deepEqual([await current(storage), await current(storage)], [null, null]);
  assert.deepEqual(await idsOf(storage), [...ids].sort());
  // One that is there gets longer with each turn.
  const more = Array.from({ length: 160 }, (_, number) => add(storage, invented(number % 50)));
  age(storage);
  assert.equal((await idsOf(storage)).length, 470);
  age(storage);
  assert.equal((await idsOf(storage)).length, 480);
  for (const id of ids.slice(0, 200)) storage.set(AT.refused(id), '{"format":1,"reason":"name"}');
  for (let turn = 0; turn < 3; turn += 1) {
    age(storage);
    await current(storage);
  }
  assert.deepEqual(await idsOf(storage), [...ids.slice(200), ...more].sort());
  const { routes } = JSON.parse(storage.files.get(AT.account(ACCOUNT)).saved);
  assert.equal(ids.slice(0, 200).every((id) => routes[id] === "name"), true);
  assert.ok(![...storage.files.keys()].some((key) => key.startsWith("v1/refused/")));
});

test("where nothing is published, the list is empty and finished", async () => {
  const storage = new Storage();
  assert.deepEqual(await idsOf(storage), []);
  assert.equal(storage.files.get(AT.list).customMetadata.unfinished, undefined);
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

test("one file that isn't JSON keeps no other route from the hikers, and stays as it is", async () => {
  const OTHER = "b".repeat(64);
  const ways = {
    "a signature": (_, id) => AT.published(id),
    "a route": (_, id) => AT.route(id),
    "the account of a refused route": (storage, id) => (storage.set(AT.refused(id), '{"format":1,"reason":"name"}'), AT.account(OTHER)),
    "the account of a blocked one": (storage) => (storage.set(AT.blocked(OTHER), '{"format":1}'), AT.account(OTHER)),
    "the account of a deletion": (storage) => (storage.set(AT.going("c".repeat(32)), "{", { customMetadata: { account: OTHER } }), AT.account(OTHER)),
  };
  for (const [way, damage] of Object.entries(ways)) {
    for (const text of ["{", "", "null", "{}", "[]"]) {
      for (const isLost of [true, false]) {
        const step = `${way}, ${JSON.stringify(text)}, ${isLost ? "without" : "with"} a list`;
        const storage = new Storage();
        const before = add(storage, invented(1));
        await current(storage);
        const [fine, bad] = [add(storage, invented(2)), add(storage, invented(3), { account: OTHER })];
        const key = damage(storage, bad);
        const { saved, customMetadata } = storage.files.get(key);
        storage.set(key, text, { customMetadata });
        if (isLost) storage.files.delete(AT.list);
        else age(storage);
        const rest = [before, fine, ...(way === "the account of a deletion" ? [bad] : [])].sort();
        // Not once, and not for ever.
        for (let turn = 0; turn < 3; turn += 1) {
          assert.deepEqual(await idsOf(storage), rest, step);
          assert.equal(storage.files.get(key).saved, text, step);
          const isCounted = turn === 0 ? way !== "the account of a deletion" : ["a signature", "a route"].includes(way);
          assert.equal(storage.files.get(AT.list).customMetadata.unreadable, isCounted ? "1" : undefined, step);
          age(storage);
        }
        if (!["a signature", "a route"].includes(way)) continue;
        // Once it is mended, it comes by itself.
        storage.set(key, saved, { customMetadata });
        assert.deepEqual(await idsOf(storage), [before, fine, bad].sort(), step);
        assert.equal(storage.files.get(AT.list).customMetadata.unreadable, undefined, step);
      }
    }
  }
});

test("more blocked accounts than one turn can do lose nothing but their routes", async () => {
  const storage = new Storage();
  const accounts = Array.from({ length: 160 }, (_, number) => number.toString(16).padStart(64, "0"));
  for (const account of accounts) {
    add(storage, invented(1), { account });
    storage.set(AT.blocked(account), '{"format":1}');
  }
  const fine = add(storage, invented(2));
  assert.deepEqual(await idsOf(storage), [fine]);
  // Nothing of the last ten is half done.
  const marks = (folder) => [...storage.files.keys()].filter((key) => key.startsWith(`v1/${folder}/`)).length;
  assert.deepEqual([marks("routes"), marks("published")], [11, 11]);
  age(storage);
  assert.deepEqual(await idsOf(storage), [fine]);
  assert.deepEqual([marks("routes"), marks("published")], [1, 1]);
  for (const account of accounts) assert.deepEqual(JSON.parse(storage.files.get(AT.account(account)).saved).routes, {});
});

test("with a few thousand routes it is as large as README.md says", () => {
  const line = "abcdefgh".repeat(88);
  const lines = Array.from({ length: 3000 }, (_, number) => JSON.stringify({ ...invented(1), name: "Something, there and back", line, key: "routes-1", ed25519: "A".repeat(88), number }));
  const list = listOf(lines, "0".repeat(16), 1);
  assert.equal(linesOf(list).length, 3000);
  assert.ok(list.length > 2_500_000 && list.length < 3_100_000, String(list.length));
});
