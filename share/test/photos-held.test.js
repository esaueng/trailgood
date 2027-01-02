// What happens with a photo that is held: the module without a Worker. Every picture here is invented and shows nothing (jpeg.js). `pnpm test`.
import assert from "node:assert/strict";
import { after, before, beforeEach as first, mock, test } from "node:test";
import * as held from "../photos/held.js";
import { AT, witnessed } from "../photos/photo.js";
import { readPhoto } from "../photos/review.js";
import { block } from "../routes/review.js";
import { AT as ROUTES } from "../routes/route.js";
import { ACCOUNT, add, beforeEach, drawing, newStores, report, shaOf } from "./photos-storage.js";

const HOUR = 3_600_000;
const START = Date.parse("2027-02-03T10:00:00.000Z");
before(() => mock.timers.enable({ apis: ["Date"], now: START }));
first(() => mock.timers.setTime(START));
after(() => mock.timers.reset());
const fails = (code, work) => assert.rejects(work, (error) => error.code === code && error.name === "Error" && error.message.length > 10);

const arrived = new Date("2027-02-03T09:00:00Z");
/** One that the check holds. Gives its name. */
async function holdOne({ held: storage }, more = {}) {
  const [came, drawn] = [drawing(), drawing()];
  const photo = { id: shaOf(came).slice(0, 32), account: ACCOUNT, trail: "aspen-trail", at: [44.7601, -85.7402], month: "2026-12", asked: 1, sha256: shaOf(came), arrived, because: { child: "unsure", sexual: "yes" }, ...more };
  await held.hold(storage, photo, { came, drawn });
  return { name: `${photo.id}-${photo.sha256}`, photo, came, drawn };
}
const filesOf = ({ held: storage }, name) => [...storage.files.keys()].filter((key) => key.startsWith(`v1/${name}/`)).map((key) => key.slice(name.length + 4)).sort();
const saved = (storage, key) => JSON.parse(storage.files.get(key).saved);
/** Breaks off before each step, until there is none left. Gives how many there were. */
async function cutEverywhere(begin, work, check) {
  for (let at = 0; ; at += 1) {
    const world = await begin();
    let count = 0;
    beforeEach(world.stores, async () => {
      if (count++ >= at) throw new Error("Cut off");
    });
    await work(world).catch((error) => assert.equal(error.message, "Cut off"));
    beforeEach(world.stores);
    await check(world, at, count <= at);
    if (count <= at) return at;
  }
}

test("puts a photo away with everything, once, also where nothing may be written over", async () => {
  const stores = newStores();
  const { name, photo, came, drawn } = await holdOne(stores);
  assert.deepEqual(filesOf(stores, name), ["about.json", "came.jpg", "drawn.jpg"]);
  assert.deepEqual([stores.held.files.get(`v1/${name}/came.jpg`).saved, stores.held.files.get(`v1/${name}/drawn.jpg`).saved], [came, drawn]);
  const { sha256, ...rest } = photo;
  assert.deepEqual(saved(stores.held, `v1/${name}/about.json`), {
    format: 1, ...rest, arrived: arrived.toISOString(), held: new Date(START).toISOString(),
    files: { "came.jpg": { sha256, bytes: came.length }, "drawn.jpg": { sha256: shaOf(drawn), bytes: drawn.length } },
  });

  const { put } = stores.held;
  stores.held.put = async (key, ...more) => (stores.held.files.has(key) ? assert.fail("It is locked") : put(key, ...more));
  const files = new Map(stores.held.files);
  mock.timers.tick(HOUR);
  await held.hold(stores.held, photo, { came, drawn });
  assert.deepEqual(stores.held.files, files);
  // Another picture under the same ID is another one, and what isn't known is left out.
  await held.hold(stores.held, { ...photo, sha256: shaOf(drawn) }, { came: drawn });
  await held.hold(stores.held, { id: "1".repeat(32) }, {});
  assert.equal((await held.held(stores.held)).waiting, 3);
  mock.timers.setTime(START);
});

test("putting away can be cut off anywhere, is counted from the first file on, and is finished the next time", async () => {
  await cutEverywhere(async () => ({ stores: newStores() }), ({ stores }) => holdOne(stores), async ({ stores }) => {
    const { waiting } = await held.held(stores.held);
    assert.equal(waiting, stores.held.files.size ? 1 : 0);
    for (const row of await held.listHeld(stores.held)) assert.deepEqual([row.state, row.held], ["waiting", new Date(START).toISOString()]);
  });
  const [came, drawn] = [drawing(), drawing()];
  const photo = { id: "2".repeat(32), sha256: shaOf(came) };
  await cutEverywhere(async () => ({ stores: newStores() }), ({ stores }) => held.hold(stores.held, photo, { came, drawn }), async ({ stores }) => {
    await held.hold(stores.held, photo, { came, drawn });
    assert.equal(stores.held.files.size, 3);
  });
});

test("says how many wait and since when, and lists them without a picture", async () => {
  const stores = newStores();
  assert.deepEqual(await held.held(stores.held), { waiting: 0, oldest: null, reported: 0, due: 0 });
  assert.deepEqual(await held.listHeld(stores.held), []);
  const first = await holdOne(stores);
  mock.timers.tick(HOUR);
  const second = await holdOne(stores, { because: { refused: true } });
  assert.deepEqual(await held.held(stores.held), { waiting: 2, oldest: new Date(START).toISOString(), reported: 0, due: 0 });
  const row = { name: first.name, state: "waiting", held: new Date(START).toISOString(), arrived: arrived.toISOString(), because: { child: "unsure", sexual: "yes" }, looked: null, pictures: ["came", "drawn"], report: null, reportedAt: null, until: null, destroyed: null };
  const [one, two, ...others] = await held.listHeld(stores.held);
  assert.deepEqual([one, two.name, two.because, others], [row, second.name, { refused: true }, []]);
  const known = await held.readHeld(stores.held, first.name);
  assert.deepEqual(known, {
    ...row, id: first.photo.id, account: ACCOUNT, trail: "aspen-trail", at: [44.7601, -85.7402], month: "2026-12", asked: 1,
    files: { "came.jpg": { sha256: shaOf(first.came), bytes: first.came.length }, "drawn.jpg": { sha256: shaOf(first.drawn), bytes: first.drawn.length } },
  });
  // None of that counts as looking.
  assert.equal(filesOf(stores, first.name).includes("looked.json"), false);
  for (const name of ["", "x", "../list", undefined, `${"0".repeat(32)}-unknown`, `${first.name}/`]) assert.equal(await held.readHeld(stores.held, name), null);
  mock.timers.setTime(START);
});

test("gives a picture without calling that a look, and writes down when a person first saw it clearly", async () => {
  const stores = newStores();
  const { name, came, drawn } = await holdOne(stores);
  assert.deepEqual(await held.lookAtHeld(stores.held, name, "drawn"), drawn);
  assert.deepEqual(await held.lookAtHeld(stores.held, name, "came"), came);
  assert.equal((await held.readHeld(stores.held, name)).looked, null);
  await fails("unseen", held.clearHeld(stores.held, name));
  mock.timers.tick(HOUR);
  await held.sawHeld(stores.held, name);
  const looked = new Date(START + HOUR).toISOString();
  mock.timers.tick(HOUR);
  await held.sawHeld(stores.held, name);
  assert.equal((await held.readHeld(stores.held, name)).looked, looked);
  for (const which of ["about", "constructor", undefined, "looked.json"]) assert.equal(await held.lookAtHeld(stores.held, name, which), null);
  for (const look of [held.lookAtHeld, held.sawHeld]) await fails("gone", look(stores.held, `${"0".repeat(32)}-unknown`, "drawn"));
  // Nobody has seen a picture that isn't there.
  await held.hold(stores.held, { id: "3".repeat(32) }, {});
  assert.equal(await held.lookAtHeld(stores.held, `${"3".repeat(32)}-unknown`, "drawn"), null);
  await fails("noPicture", held.sawHeld(stores.held, `${"3".repeat(32)}-unknown`));
  assert.equal((await held.readHeld(stores.held, `${"3".repeat(32)}-unknown`)).looked, null);
  mock.timers.setTime(START);

  // Whoever hears that it is noted can rely on that.
  await cutEverywhere(async () => {
    const stores = newStores();
    return { stores, ...(await holdOne(stores)), noted: [] };
  }, async ({ stores, name, noted }) => noted.push(await held.sawHeld(stores.held, name)), async ({ stores, name, noted }) => {
    if (noted.length) assert.ok((await held.readHeld(stores.held, name)).looked);
  });
});

test("one that was put away before the rest went isn't there a second time, and one without a picture can be settled", async () => {
  const stores = newStores();
  const { name, photo } = await holdOne(stores);
  await held.hold(stores.held, { id: photo.id }, {});
  assert.deepEqual((await held.listHeld(stores.held)).map((row) => row.name), [name]);
  await held.hold(stores.held, { id: "4".repeat(32), account: ACCOUNT }, {});
  const empty = `${"4".repeat(32)}-unknown`;
  assert.deepEqual([(await held.readHeld(stores.held, empty)).pictures, (await held.listHeld(stores.held)).map((row) => row.pictures).toSorted((a, b) => a.length - b.length)], [[], [[], ["came", "drawn"]]]);
  assert.equal(await held.lookAtHeld(stores.held, empty, "came"), null);
  await held.clearHeld(stores.held, empty);
  assert.deepEqual((await held.listHeld(stores.held)).map((row) => row.name), [name]);
});

test("deletes one only after somebody looked, and only if it isn't reported", async () => {
  const stores = newStores();
  const { name } = await holdOne(stores);
  const other = await holdOne(stores);
  await fails("unseen", held.clearHeld(stores.held, name));
  assert.equal(filesOf(stores, name).length, 3);
  await held.sawHeld(stores.held, name);
  await held.clearHeld(stores.held, name);
  // Only the decision is left, so that it doesn't come back.
  assert.deepEqual([filesOf(stores, name), await held.readHeld(stores.held, name), filesOf(stores, other.name).length], [["settled.json"], null, 3]);
  assert.deepEqual(saved(stores.held, `v1/${name}/settled.json`), { format: 1, cleared: true, at: new Date(START).toISOString() });
  assert.deepEqual((await held.listHeld(stores.held)).map((row) => row.name), [other.name]);
  await fails("gone", held.clearHeld(stores.held, name));
  await held.reportHeld(stores, other.name, "123");
  await held.sawHeld(stores.held, other.name);
  await fails("reported", held.clearHeld(stores.held, other.name));

  const begin = async () => {
    const stores = newStores();
    const one = await holdOne(stores);
    await held.sawHeld(stores.held, one.name);
    return { stores, ...one };
  };
  await cutEverywhere(begin, ({ stores, name }) => held.clearHeld(stores.held, name), async ({ stores, name }, _, isOver) => {
    const isSettled = stores.held.files.has(`v1/${name}/settled.json`);
    // From then on nobody sees it, and the Worker finishes the rest.
    assert.equal((await held.listHeld(stores.held)).length, isSettled ? 0 : 1);
    if (!isSettled) await held.clearHeld(stores.held, name);
    await held.tidyHeld(stores.held);
    assert.deepEqual([...stores.held.files.keys()], [`v1/${name}/settled.json`]);
    assert.ok(!isOver || isSettled);
  });
});

/** One that is held, and two photos that are still there of the same account. Another account has one too. */
async function withOthers() {
  const stores = newStores();
  const [waiting, published, stranger] = [add(stores, { outcome: null }), add(stores, { approved: true }), add(stores, { account: "b".repeat(64) })];
  report(stores, published, "child");
  return { stores, ...(await holdOne(stores)), waiting, published, stranger };
}
const OTHERS = ({ waiting, published }) => ["account.json", `approved/${published}.json`, `checks/${published}.json`, `photos/${published}.json`, `photos/${waiting}.json`, `pictures/${published}.jpg`, `received/${waiting}.jpg`, `reports/${published}/child.json`]
  .map((file) => `others/${file}`).sort();

test("a report keeps what is there of the account, and blocks it, also when nobody has looked", async () => {
  const all = await withOthers();
  const { stores, name, published, stranger } = all;
  for (const number of ["", "12a", "1".repeat(21), 123, undefined, " 1"]) await fails("number", held.reportHeld(stores, name, number));
  await fails("gone", held.reportHeld(stores, `${"0".repeat(32)}-unknown`, "1"));
  assert.equal(filesOf(stores, name).length, 3);

  await held.reportHeld(stores, name, "00123456789012345678");
  assert.deepEqual(filesOf(stores, name), ["about.json", "came.jpg", "drawn.jpg", "report.json", "settled.json", ...OTHERS(all)].sort());
  const { files } = stores.held;
  assert.equal(files.get(`v1/${name}/others/pictures/${published}.jpg`).etag, stores.photos.files.get(AT.picture(published)).etag);
  assert.equal(files.get(`v1/${name}/others/account.json`).etag, stores.routes.files.get(ROUTES.account(ACCOUNT)).etag);
  assert.ok(![...files.keys()].some((key) => key.includes(stranger)));
  assert.ok(stores.routes.files.has(ROUTES.blocked(ACCOUNT)) && !stores.routes.files.has(ROUTES.blocked("b".repeat(64))));
  const row = await held.readHeld(stores.held, name);
  assert.deepEqual([row.state, row.looked, row.report, row.reportedAt, row.until], ["reported", null, "00123456789012345678", "2027-02-03T10:00:00.000Z", "2028-02-03T10:00:00.000Z"]);
  assert.deepEqual(await held.held(stores.held), { waiting: 0, oldest: null, reported: 1, due: 0 });
  // Again is as good, and another number isn't.
  const before = new Map(files);
  mock.timers.tick(HOUR);
  await held.reportHeld(stores, name, "00123456789012345678");
  assert.deepEqual(files, before);
  await fails("reported", held.reportHeld(stores, name, "1"));
  mock.timers.setTime(START);
});

test("a report that is cut off is finished by doing it again, and is never noted before the rest is kept", async () => {
  const steps = await cutEverywhere(withOthers, ({ stores, name }) => held.reportHeld(stores, name, "77"), async (all, at, isOver) => {
    const { stores, name } = all;
    const has = (file) => stores.held.files.has(`v1/${name}/${file}`);
    const isKept = OTHERS(all).every(has);
    const isBlocked = stores.routes.files.has(ROUTES.blocked(ACCOUNT));
    if (isBlocked) assert.ok(isKept, `step ${at}`);
    if (has("report.json")) assert.ok(isBlocked, `step ${at}`);
    // It waits until all is done. With its number, and nobody can clear it any more.
    const row = await held.readHeld(stores.held, name);
    assert.deepEqual([row.state, row.report], [has("report.json") ? "reported" : "waiting", has("settled.json") ? "77" : null], `step ${at}`);
    if (row.report) await fails("reported", held.clearHeld(stores.held, name));
    if (!isOver) await held.reportHeld(stores, name, "77");
    assert.ok(OTHERS(all).every(has) && has("report.json") && stores.routes.files.has(ROUTES.blocked(ACCOUNT)), `step ${at}`);
  });
  assert.ok(steps > 15, String(steps));
});

test("a report is noted also when the account is gone or damaged", async () => {
  const gone = await withOthers();
  gone.stores.routes.files.delete(ROUTES.account(ACCOUNT));
  await held.reportHeld(gone.stores, gone.name, "5");
  assert.ok(filesOf(gone.stores, gone.name).includes(`others/photos/${gone.published}.json`) && gone.stores.routes.files.has(ROUTES.blocked(ACCOUNT)));
  const damaged = await withOthers();
  damaged.stores.routes.set(ROUTES.account(ACCOUNT), "{");
  await held.reportHeld(damaged.stores, damaged.name, "5");
  assert.deepEqual(filesOf(damaged.stores, damaged.name).filter((file) => file.startsWith("others/")), OTHERS(damaged));
  // Nobody can tell whose it is. The report counts all the same, and the person hears that the rest wasn't done.
  const lost = await withOthers();
  lost.stores.held.set(`v1/${lost.name}/about.json`, "{");
  await fails("unreadable", held.reportHeld(lost.stores, lost.name, "5"));
  const row = await held.readHeld(lost.stores.held, lost.name);
  assert.deepEqual([row.state, row.report, row.held], ["reported", "5", new Date(START).toISOString()]);
});

/** Two alerts of one account. The first was still a photo like others when the second was reported, so that has copies of it too. */
async function withCopies() {
  const all = await withOthers();
  const { stores, published: id } = all;
  // As the service writes it, with the picture in it. The other one has none.
  stores.photos.set(AT.report(id, "child"), (await witnessed(stores.photos, id)).text);
  report(stores, id, "private");
  await held.reportHeld(stores, all.name, "9");
  const { sha256 } = saved(stores.photos, AT.photo(id));
  const [came, drawn] = [drawing(), stores.photos.files.get(AT.picture(id)).saved];
  const photo = { id, account: ACCOUNT, sha256, because: { person: true } };
  const name = await held.hold(stores.held, photo, { came, drawn });
  await held.reportHeld(stores, name, "10");
  return { ...all, other: all.name, name, photo, came, drawn };
}
/** As the Worker does it once the account is blocked. */
const deletePhoto = ({ stores, published: id }) => [...stores.photos.files.keys()].filter((key) => key.includes(id)).forEach((key) => stores.photos.files.delete(key));
/** All that is kept in which this picture is, also as text. */
const picturesOf = ({ stores, came, drawn }) =>
  [...stores.held.files.values()].filter(({ saved: what }) => (typeof what === "string" ? [what] : [what, new TextDecoder().decode(what)]).some((one) =>
    (typeof one === "string" ? [came, drawn].some((bytes) => one.includes(Buffer.from(bytes).toString("base64"))) : [came, drawn].some((bytes) => Buffer.compare(one, bytes) === 0)))).map(({ key }) => key).sort();

test("when the police ask, each copy of that picture goes, and nothing else", async () => {
  const all = await withCopies();
  const { stores, name, other, published: id, photo, came, drawn } = all;
  const copies = [name, other].flatMap((one) => [`v1/${one}/others/pictures/${id}.jpg`, `v1/${one}/others/reports/${id}/child.json`]);
  assert.deepEqual(picturesOf(all), [...copies, `v1/${name}/came.jpg`, `v1/${name}/drawn.jpg`].sort());
  const before = new Map(stores.held.files);

  // Not while there is still one elsewhere, as it wouldn't be true. Whatever it is that is left.
  for (const key of [...stores.photos.files.keys()].filter((key) => key.includes(id))) {
    const one = await withCopies();
    for (const other of [...one.stores.photos.files.keys()]) if (other.includes(one.published) && other !== key.replace(id, one.published)) one.stores.photos.files.delete(other);
    await fails("later", held.destroyHeld(one.stores, one.name));
    assert.equal(one.stores.held.files.has(`v1/${one.name}/destroyed.json`), false, key);
  }
  assert.equal(await held.destroyHeld(stores, name).catch(({ code }) => code), "later");
  deletePhoto(all);
  await held.destroyHeld(stores, name);

  assert.deepEqual(picturesOf(all), []);
  // That somebody reported it, and for what, is still there. Only the picture is gone from it.
  const isPicture = (key) => key.endsWith(".jpg") && [...copies, `v1/${name}/came.jpg`, `v1/${name}/drawn.jpg`].includes(key);
  assert.deepEqual([...stores.held.files.keys()].sort(), [...before.keys()].filter((key) => !isPicture(key)).concat(`v1/${name}/destroyed.json`).sort());
  for (const [key, file] of stores.held.files) {
    const was = before.get(key)?.saved;
    if (!copies.includes(key)) assert.equal(file.saved, was ?? JSON.stringify({ format: 1, at: new Date(START), sha256: [came, drawn].map(shaOf) }), key);
    else {
      const { picture, ...rest } = JSON.parse(new TextDecoder().decode(was));
      assert.deepEqual([JSON.parse(file.saved), typeof picture], [rest, "string"]);
    }
  }
  const row = await held.readHeld(stores.held, name);
  assert.deepEqual([row.state, row.report, row.pictures, row.destroyed, row.files["came.jpg"].bytes], ["reported", "10", [], new Date(START).toISOString(), came.length]);
  assert.equal(await held.lookAtHeld(stores.held, name, "drawn"), null);
  // Not even when it is put away once more. And the other one still has its own.
  await held.hold(stores.held, photo, { came, drawn });
  assert.deepEqual((await held.readHeld(stores.held, name)).pictures, []);
  assert.deepEqual((await held.readHeld(stores.held, other)).pictures, ["came", "drawn"]);
  await fails("early", held.forgetHeld(stores.held, name));

  // Cut off anywhere, the Worker finishes it.
  await cutEverywhere(async () => {
    const world = await withCopies();
    deletePhoto(world);
    return world;
  }, (world) => held.destroyHeld(world.stores, world.name), async (world) => {
    const isSaid = world.stores.held.files.has(`v1/${world.name}/destroyed.json`);
    await held.tidyHeld(world.stores.held);
    assert.equal(picturesOf(world).length, isSaid ? 0 : 6);
    assert.ok(world.stores.held.files.has(`v1/${world.other}/others/reports/${world.published}/private.json`));
  });
});

test("another photo that once had the same ID is kept when one is destroyed", async () => {
  const { stores, name, published: id } = await withOthers();
  stores.photos.set(AT.report(id, "child"), (await witnessed(stores.photos, id)).text);
  await held.reportHeld(stores, name, "9");
  const before = new Map(stores.held.files);
  // Long after the first one was deleted, somebody else sends theirs under its ID.
  deletePhoto({ stores, published: id });
  const mine = await holdOne(stores, { id, account: "c".repeat(64) });
  await held.reportHeld(stores, mine.name, "10");
  // One that doesn't even say which photo it is from.
  const key = `v1/${name}/others/reports/${id}/intimate.json`;
  before.set(key, stores.held.set(key, JSON.stringify({ format: 1, photo: { id }, picture: Buffer.from(drawing()).toString("base64") })));
  await held.destroyHeld(stores, mine.name);
  await held.tidyHeld(stores.held);
  assert.deepEqual((await held.readHeld(stores.held, mine.name)).pictures, []);
  for (const [key, file] of before) assert.equal(stores.held.files.get(key), file, key);
});

test("each copy is known by its own picture, whatever else was kept beside it", async () => {
  // The report about the first alert broke off after it had copied a picture. Long after, the same account sent another photo under that ID.
  const { stores, name: other, published: id } = await withOthers();
  await held.reportHeld(stores, other, "9");
  for (const file of ["report.json", `others/photos/${id}.json`, `others/reports/${id}/child.json`]) stores.held.files.delete(`v1/${other}/${file}`);
  const old = stores.held.files.get(`v1/${other}/others/pictures/${id}.jpg`);
  deletePhoto({ stores, published: id });
  stores.routes.files.delete(ROUTES.blocked(ACCOUNT));
  add(stores, { id, approved: true });
  const drawn = stores.photos.files.get(AT.picture(id)).saved;
  const name = await held.handOver(stores, id, { looked: true });
  await held.reportHeld(stores, other, "9");
  await held.reportHeld(stores, name, "10");
  const copies = [name, other].map((one) => `v1/${one}/others/handed/${id}.json`);
  assert.ok(copies.every((key) => picturesOf({ stores, came: drawn, drawn }).includes(key)));
  deletePhoto({ stores, published: id });
  await held.destroyHeld(stores, name);
  assert.deepEqual(picturesOf({ stores, came: drawn, drawn }), []);
  assert.equal(stores.held.files.get(old.key), old);
  assert.ok(copies.every((key) => stores.held.files.has(key)));
});

test("a whole copy goes too when the picture itself was damaged after that, whenever that is reported", async () => {
  for (const isLate of [false, true]) {
    const { stores, name: other, published: id } = await withOthers();
    const drawn = stores.photos.files.get(AT.picture(id)).saved;
    await held.reportHeld(stores, other, "9");
    stores.routes.files.delete(ROUTES.blocked(ACCOUNT));
    stores.photos.set(AT.picture(id), drawn.slice(0, 50));
    const name = await held.handOver(stores, id);
    // Then all that the check said about it is gone before somebody reports it.
    if (isLate) deletePhoto({ stores, published: id });
    await held.reportHeld(stores, name, "10");
    deletePhoto({ stores, published: id });
    assert.equal(stores.held.files.has(`v1/${name}/others/checks/${id}.json`), !isLate);
    assert.deepEqual(picturesOf({ stores, came: drawn, drawn }), [`v1/${other}/others/pictures/${id}.jpg`]);
    await held.destroyHeld(stores, name);
    assert.deepEqual([picturesOf({ stores, came: drawn, drawn }), picturesOf({ stores, came: drawn.slice(0, 50), drawn: drawn.slice(0, 50) })], [[], []]);
  }
});

test("a copy is found by what is in it when nobody could tell which photo it is of", async () => {
  const { stores, name: other, published: id } = await withOthers();
  const { saved: drawn } = stores.photos.files.get(AT.picture(id));
  stores.photos.set(AT.photo(id), "{", { customMetadata: { account: ACCOUNT } });
  await held.reportHeld(stores, other, "9");
  stores.routes.files.delete(ROUTES.blocked(ACCOUNT));
  const name = await held.handOver(stores, id);
  await held.reportHeld(stores, name, "10");
  deletePhoto({ stores, published: id });
  assert.ok(picturesOf({ stores, came: drawn, drawn }).includes(`v1/${other}/others/pictures/${id}.jpg`));
  await held.destroyHeld(stores, name);
  assert.deepEqual(picturesOf({ stores, came: drawn, drawn }), []);
});

test("one that nobody can read goes too, as the picture can be in it", async () => {
  const all = await withCopies();
  const { stores, name, other, published: id } = all;
  for (const one of [name, other]) stores.held.set(`v1/${one}/others/reports/${id}/child.json`, `{"picture":"${Buffer.from(all.drawn).toString("base64")}`);
  // Then only the pictures themselves say what they are.
  stores.held.set(`v1/${name}/about.json`, "{");
  deletePhoto(all);
  await held.destroyHeld(stores, name);
  assert.deepEqual(picturesOf(all), []);
  assert.ok([name, other].every((one) => stores.held.files.has(`v1/${one}/others/reports/${id}/private.json`)));
});

test("a copy that was just being made when its picture was destroyed doesn't stay", async () => {
  /** Destroys it right before something is written. */
  const destroyBefore = (all, part) => {
    let isDone = false;
    beforeEach(all.stores, async (what, key) => {
      if (what !== "put" || !key.includes(part)) return;
      beforeEach(all.stores);
      deletePhoto(all);
      await held.destroyHeld(all.stores, all.name);
      isDone = true;
    });
    return () => assert.ok(isDone);
  };
  // Another report about the same account has read it already.
  const all = await withCopies();
  const { name: third } = await holdOne(all.stores);
  const isDone = destroyBefore(all, `v1/${third}/others/pictures/${all.published}`);
  await held.reportHeld(all.stores, third, "11");
  isDone();
  assert.deepEqual(picturesOf(all), []);
  assert.ok(all.stores.held.files.has(`v1/${third}/report.json`));

  // Or it is put away once more.
  const one = await withCopies();
  one.stores.held.files.delete(`v1/${one.name}/came.jpg`);
  const isOver = destroyBefore(one, `v1/${one.name}/came.jpg`);
  await held.hold(one.stores.held, one.photo, { came: one.came, drawn: one.drawn });
  isOver();
  assert.deepEqual(picturesOf(one), []);
});

test("a reported one is kept for a year, and then a person deletes it", async () => {
  const stores = newStores();
  const [{ name }, waiting] = [await holdOne(stores), await holdOne(stores)];
  await fails("state", held.forgetHeld(stores.held, name));
  await held.reportHeld(stores, name, "9");
  await fails("early", held.forgetHeld(stores.held, name));
  mock.timers.setTime(Date.parse("2028-02-03T09:59:59.999Z"));
  await fails("early", held.forgetHeld(stores.held, name));
  assert.equal((await held.held(stores.held)).due, 0);
  mock.timers.tick(1);
  assert.deepEqual([(await held.held(stores.held)).due, filesOf(stores, name).length > 0], [1, true]);
  await held.forgetHeld(stores.held, name);
  assert.deepEqual([filesOf(stores, name), filesOf(stores, waiting.name).length], [[], 3]);
  mock.timers.setTime(START);

  await cutEverywhere(async () => {
    mock.timers.setTime(START);
    const all = await withOthers();
    await held.reportHeld(all.stores, all.name, "9");
    mock.timers.setTime(Date.parse("2028-03-01"));
    return all;
  }, ({ stores, name }) => held.forgetHeld(stores.held, name), async ({ stores, name }, _, isOver) => {
    if (!isOver) await held.forgetHeld(stores.held, name).catch((error) => assert.equal(error.code, "gone"));
    if (stores.held.files.size === 1) return assert.ok(stores.held.files.has(`v1/${name}/settled.json`));
    assert.equal(stores.held.files.size, 0);
  });
  // A damaged note of the report still keeps it, for a year after it was written.
  mock.timers.setTime(START);
  const other = await holdOne(stores);
  for (const text of ["{", "null", "", '{"until":"soon"}']) {
    stores.held.set(`v1/${other.name}/settled.json`, text);
    await fails("early", held.forgetHeld(stores.held, other.name));
    await fails("reported", held.clearHeld(stores.held, other.name));
  }
});

test("an alert is overdue after 72 hours, until it is settled", async () => {
  const stores = newStores();
  assert.equal(await held.isOverdue(stores.held), false);
  const [one, two] = [await holdOne(stores), await holdOne(stores)];
  mock.timers.tick(72 * HOUR);
  assert.equal(await held.isOverdue(stores.held), false);
  mock.timers.tick(1);
  assert.equal(await held.isOverdue(stores.held), true);
  await held.reportHeld(stores, one.name, "1");
  assert.equal(await held.isOverdue(stores.held), true);
  await held.sawHeld(stores.held, two.name);
  assert.equal(await held.isOverdue(stores.held), true);
  await held.clearHeld(stores.held, two.name);
  assert.equal(await held.isOverdue(stores.held), false);
  stores.held.before = async () => {
    throw new Error("Not there");
  };
  await assert.rejects(held.isOverdue(stores.held), /Not there/);
  mock.timers.setTime(START);
});

test("a person hands over a photo that waits, is published or is hidden", async () => {
  for (const [which, how] of [["waiting", { looked: true }], ["published", undefined], ["published", { looked: false }], ["hidden", { looked: true }], ["hidden", { looked: "yes" }]]) {
    const looked = how?.looked === true;
    const begin = async () => {
      const stores = newStores();
      const id = add(stores, { approved: ["published", "hidden"].includes(which) });
      if (which === "hidden") report(stores, id, "child");
      return { stores, id, name: `${id}-${saved(stores.photos, AT.photo(id)).sha256}`, picture: stores.photos.files.get(AT.picture(id)).saved };
    };
    const check = async ({ stores, id, name, picture }) => {
      const row = await held.readHeld(stores.held, name);
      assert.deepEqual([row.state, row.because, row.account, row.looked, row.pictures, row.files], ["waiting", { person: true }, ACCOUNT, looked ? new Date(START).toISOString() : null, ["drawn"], { "drawn.jpg": { sha256: shaOf(picture), bytes: picture.length } }]);
      assert.deepEqual(stores.held.files.get(`v1/${name}/drawn.jpg`).saved, picture);
      assert.deepEqual(saved(stores.photos, AT.refused(id)), { format: 1, reason: "other" });
      assert.equal((await readPhoto(stores, id)).state, "refused");
    };
    await cutEverywhere(begin, ({ stores, id }) => held.handOver(stores, id, how), async (world, at, isOver) => {
      // It isn't refused, and so doesn't go, before it is kept.
      if (world.stores.photos.files.has(AT.refused(world.id))) await check(world);
      if (!isOver) await held.handOver(world.stores, world.id, how);
      await check(world);
    });
  }
});

test("hands over also what would go by itself in a moment, and nothing that nobody could have seen", async () => {
  const stores = newStores();
  const ids = [add(stores), add(stores), add(stores)];
  await block(stores.routes, ACCOUNT);
  stores.photos.set(AT.going(ids[1]), '{"format":1}');
  stores.photos.set(AT.refused(ids[2]), '{"format":1,"reason":"place"}');
  for (const id of ids) await held.handOver(stores, id);
  assert.equal((await held.held(stores.held)).waiting, 3);
  // The hiker doesn't hear why.
  assert.equal(saved(stores.photos, AT.refused(ids[2])).reason, "other");
  for (const id of [add(stores, { outcome: null }), add(stores, { outcome: "waits" }), "f".repeat(32), "../list", undefined]) await fails("gone", held.handOver(stores, id));
  // A damaged photo has its account in the metadata.
  const damaged = add(stores);
  stores.photos.set(AT.photo(damaged), "{", { customMetadata: { account: ACCOUNT } });
  await held.handOver(stores, damaged);
  assert.equal((await held.readHeld(stores.held, `${damaged}-unknown`)).account, ACCOUNT);
});

test("handing over gives the name of the alert, and only takes the photo that was shown", async () => {
  const stores = newStores();
  const [id, other] = [add(stores), add(stores)];
  const sha256 = saved(stores.photos, AT.check(id)).sha256;
  await fails("changed", held.handOver(stores, id, { sha256: "0".repeat(64) }));
  assert.deepEqual([await held.listHeld(stores.held), stores.photos.files.has(AT.handed(id)), stores.photos.files.has(AT.refused(id))], [[], false, false]);
  // An older alert that begins with the same ID isn't meant.
  await held.hold(stores.held, { id, sha256: "1".repeat(64) }, { drawn: new Uint8Array([1]) });
  const name = await held.handOver(stores, id, { sha256 });
  assert.equal(name, `${id}-${saved(stores.photos, AT.photo(id)).sha256}`);
  assert.deepEqual((await held.readHeld(stores.held, name)).because, { person: true });
  assert.equal(await held.handOver(stores, other), `${other}-${saved(stores.photos, AT.photo(other)).sha256}`);
});

test("a look counts only for the very picture that is handed over", async () => {
  // Damaged: what the check said, the picture, or both. Nobody can tell then whether it is the one that was seen.
  for (const [damaged, looked] of [[[], true], [["check"], true], [["picture"], false], [["check", "picture"], false]]) {
    const stores = newStores();
    const id = add(stores);
    const { sha256 } = saved(stores.photos, AT.check(id));
    if (damaged.includes("check")) stores.photos.set(AT.check(id), "{", { customMetadata: { outcome: "person" } });
    if (damaged.includes("picture")) stores.photos.set(AT.picture(id), new Uint8Array([1, 2, 3]));
    const name = await held.handOver(stores, id, { looked: true, sha256 });
    assert.equal(Boolean((await held.readHeld(stores.held, name)).looked), looked, damaged.join());
  }
});

test("one that was just deleted is found by its picture, and not by its ID alone", async () => {
  const stores = newStores();
  const id = add(stores);
  const { sha256 } = saved(stores.photos, AT.check(id));
  await held.hold(stores.held, { id, sha256: "1".repeat(64) }, { drawn: new Uint8Array([1]) });
  const picture = stores.photos.files.get(AT.picture(id)).saved;
  // The Worker deletes it right after this has seen what the check said.
  const goes = (after) => (stores.photos.before = async (what, key) => {
    if (!after.done && key === AT.picture(id)) {
      after.done = true;
      for (const one of [AT.picture(id), AT.photo(id)]) stores.photos.files.delete(one);
    }
  });
  const files = new Map(stores.photos.files);
  goes({});
  await fails("gone", held.handOver(stores, id, { sha256 }));
  await held.hold(stores.held, { id, sha256: "2".repeat(64) }, { drawn: picture });
  for (const [key, file] of files) stores.photos.files.set(key, file);
  goes({});
  assert.equal(await held.handOver(stores, id, { sha256 }), `${id}-${"2".repeat(64)}`);
});

test("one that is handed over unseen can't be deleted until somebody has looked", async () => {
  const stores = newStores();
  const id = add(stores);
  await held.handOver(stores, id);
  const [{ name, looked }] = await held.listHeld(stores.held);
  assert.equal(looked, null);
  await fails("unseen", held.clearHeld(stores.held, name));
  // Handed over once more, by somebody who has seen it.
  await held.handOver(stores, id, { looked: true });
  await held.clearHeld(stores.held, name);
});
