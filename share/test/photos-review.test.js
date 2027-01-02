// What a person does with photos: the modules without a Worker. `pnpm test`.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { AT, PHOTO, REASONS, REPORTS } from "../photos/photo.js";
import * as heldModule from "../photos/held.js";
import * as review from "../photos/review.js";
import * as words from "../photos/words.js";
import { block, unblock } from "../routes/review.js";
import { AT as ROUTES } from "../routes/route.js";
import { ACCOUNT, add, newStores, report, setOwn, shaOf } from "./photos-storage.js";

const fails = (code, work) => assert.rejects(work, (error) => error.code === code && error.name === "Error" && error.message.length > 10);
const nothing = { waiting: [], published: [], reported: [], checking: 0, unreadable: 0 };
const saved = (stores, key) => JSON.parse(stores.photos.files.get(key).saved);

test("a photo waits for a person, and a yes is only a mark", async () => {
  const stores = newStores();
  assert.deepEqual(await review.overview(stores), nothing);
  const young = add(stores, { age: 1000, open: ["sexual", "trail"] });
  const old = add(stores, { age: 5000 });
  assert.deepEqual(await review.overview(stores), { ...nothing, waiting: [old, young] });
  const photo = await review.readPhoto(stores, young);
  const picture = await review.readPicture(stores, young);
  assert.deepEqual(photo, {
    id: young, trail: "aspen-trail", at: [44.7601, -85.7402], month: "2026-12", account: ACCOUNT, state: "waiting", open: ["sexual", "trail"], reports: [], settled: [],
    sha256: shaOf(picture), bytes: picture.length, width: photo.width, height: photo.height,
  });
  assert.ok(photo.width >= 1000 && photo.height >= 700 && photo.height < 800);

  await review.approve(stores, photo);
  assert.deepEqual(saved(stores, AT.approved(young)), { format: 1, sha256: photo.sha256 });
  assert.equal((await review.readPhoto(stores, young)).state, "published");
  assert.deepEqual(await review.overview(stores), { ...nothing, waiting: [old], published: [young] });
  // Again is as good.
  await review.approve(stores, photo);
});

test("nobody sees a photo before the check is done with it, or one that is held or refused by it", async () => {
  const stores = newStores();
  const ids = [null, "waits", "refused", "held"].map((outcome) => add(stores, { outcome }));
  for (const id of ids) {
    // Also when somebody has put a yes there.
    stores.photos.set(AT.approved(id), '{"format":1}');
    assert.equal(await review.readPhoto(stores, id), null);
    assert.equal(await review.readPicture(stores, id), null);
    await fails("gone", review.approve(stores, { id }));
    await fails("gone", review.decline(stores, id, "other"));
  }
  assert.deepEqual(await review.overview(stores), { ...nothing, checking: 2 });
});

test("says no to one that waits, and takes down one that is published or hidden", async () => {
  const stores = newStores();
  const [waiting, published, hidden] = [add(stores), add(stores, { approved: true }), add(stores, { approved: true })];
  report(stores, hidden, "person");
  await fails("reason", review.decline(stores, waiting, "because"));
  await fails("state", review.takeDown(stores, waiting, "other"));
  for (const id of [published, hidden]) await fails("state", review.decline(stores, id, "other"));
  // Only the one that was shown, when it says which.
  await fails("changed", review.decline(stores, waiting, "place", { sha256: "0".repeat(64) }));
  await fails("changed", review.takeDown(stores, published, "place", { sha256: "0".repeat(64) }));
  await review.decline(stores, waiting, "place", { sha256: (await review.readPhoto(stores, waiting)).sha256 });
  for (const id of [published, hidden]) await review.takeDown(stores, id, "home");
  for (const [id, reason] of [[waiting, "place"], [published, "home"], [hidden, "home"]]) {
    const photo = await review.readPhoto(stores, id);
    assert.deepEqual([photo.state, photo.reason], ["refused", reason]);
    await fails("state", review.approve(stores, photo));
  }
  assert.deepEqual(await review.overview(stores), nothing);
  await fails("gone", review.decline(stores, "f".repeat(32), "other"));
  for (const id of ["../list", "", undefined]) {
    assert.equal(await review.readPhoto(stores, id), null);
    await fails("gone", review.takeDown(stores, id, "other"));
  }
  // The app has a sentence for each of them, and "other" for those that it doesn't know.
  for (const reason of Object.keys(words.REASONS)) assert.ok(REASONS.includes(reason), reason);
});

test("nobody says no to what may be evidence, wherever that comes from", async () => {
  const { isLocked } = review;
  for (const [photo, so] of [
    [{}, false], [{ open: ["child"] }, false], [{ open: ["sexual"], reports: ["intimate"] }, false], [{ open: ["child"], reports: ["child", "person"], settled: ["hate"] }, false],
    [{ open: ["child", "sexual"] }, true], [{ open: ["child"], reports: ["intimate"] }, true], [{ open: ["sexual"], settled: ["child"] }, true],
    [{ reports: ["intimate"], settled: ["child"] }, true], [{ settled: ["child", "intimate"] }, true],
  ]) assert.equal(isLocked(photo), so, JSON.stringify(photo));

  for (const [open, reports, kept] of [[["child"], ["intimate"]], [["sexual"], ["child"]], [[], ["intimate", "child"]], [[], ["intimate", "child"], ["child"]], [["trail"], ["intimate", "child"], ["intimate", "child"]]]) {
    for (const damaged of [undefined, AT.photo, ...(open.length ? [] : [AT.check])]) {
      const stores = newStores();
      const id = add(stores, { approved: true, open });
      for (const reason of reports) report(stores, id, reason);
      if (kept) stores.photos.set(AT.kept(id), JSON.stringify({ format: 1, reasons: kept }));
      if (damaged) stores.photos.set(damaged(id), "{", { customMetadata: { account: ACCOUNT, outcome: "person" } });
      else {
        const photo = await review.readPhoto(stores, id);
        assert.deepEqual([photo.settled, photo.reports.toSorted((a, b) => reports.indexOf(a) - reports.indexOf(b)), isLocked(photo)], [kept ?? [], reports.filter((reason) => !kept?.includes(reason)), true]);
        await fails("state", review.decline(stores, id, "other"));
      }
      await fails("locked", review.takeDown(stores, id, "other"));
      assert.ok(!stores.photos.files.has(AT.refused(id)));
      // What was refused before the report came can't be refused for something else either.
      if (damaged) continue;
      stores.photos.set(AT.refused(id), '{"format":1,"reason":"place"}');
      await fails("locked", review.decline(stores, id, "other"));
    }
  }
});

test("another photo than the one that was shown is never approved or kept", async () => {
  const stores = newStores();
  const id = add(stores);
  const photo = await review.readPhoto(stores, id);
  for (const change of [{ sha256: "0".repeat(64) }, { trail: "other" }, { month: "2026-11" }, { at: [44.7601, -85.7403] }, { at: undefined }]) {
    await fails("changed", review.approve(stores, { ...photo, ...change }));
    await fails("changed", review.keep(stores, { ...photo, ...change }));
  }
  await fails("state", review.keep(stores, photo));
  // A yes to another picture is none.
  stores.photos.set(AT.approved(id), JSON.stringify({ format: 1, sha256: "0".repeat(64) }));
  assert.equal((await review.readPhoto(stores, id)).state, "waiting");
});

test("keeps a photo for the reports that were shown, and for no other", async () => {
  const stores = newStores();
  const id = add(stores, { approved: true });
  for (const reason of ["person", "place"]) report(stores, id, reason);
  const photo = await review.readPhoto(stores, id);
  assert.deepEqual([photo.state, photo.reports], ["hidden", ["person", "place"]]);
  assert.deepEqual(await review.overview(stores), { ...nothing, reported: [{ id, reasons: ["person", "place"] }] });
  await fails("state", review.approve(stores, photo));

  // Somebody reports it for something worse while the person looks.
  report(stores, id, "child");
  await fails("changed", review.keep(stores, photo));
  await fails("changed", review.approve(stores, photo));
  const again = await review.readPhoto(stores, id);
  assert.deepEqual([again.state, again.reports], ["hidden", ["child"]]);
  await review.keep(stores, again);
  assert.deepEqual(saved(stores, AT.kept(id)), { format: 1, reasons: ["child", "person", "place"] });
  assert.equal((await review.readPhoto(stores, id)).state, "published");
  // The same once more changes nothing, and a new one hides it again.
  report(stores, id, "person");
  assert.deepEqual((await review.overview(stores)).published, [id]);
  report(stores, id, "hate");
  assert.deepEqual((await review.overview(stores)).reported, [{ id, reasons: ["hate"] }]);
  await review.keep(stores, await review.readPhoto(stores, id));
  await review.keep(stores, await review.readPhoto(stores, id));
  assert.equal((await review.readPhoto(stores, id)).state, "published");
});

test("a report that comes at any step of keeping or approving is never settled unseen", async () => {
  for (const what of ["keep", "approve"]) {
    for (let at = 0, isOver = false; !isOver; at += 1) {
      const stores = newStores();
      const id = add(stores, { approved: what === "keep" });
      if (what === "keep") report(stores, id, "person");
      const photo = await review.readPhoto(stores, id);
      let count = 0;
      const between = async () => void (count++ === at && report(stores, id, "child"));
      stores.photos.before = stores.routes.before = between;
      const done = await review[what](stores, photo).then(() => "done", ({ code }) => code);
      isOver = count <= at;
      if (isOver) report(stores, id, "child");
      stores.photos.before = stores.routes.before = async () => {};
      assert.ok(["done", "changed"].includes(done), `${what} ${at} ${done}`);
      if (what === "keep" && !isOver) assert.equal(done === "changed" || at === count - 1, true, `${at} of ${count}`);
      const now = await review.readPhoto(stores, id);
      if (stores.photos.files.has(AT.approved(id))) assert.deepEqual([now.state, now.reports.includes("child")], ["hidden", true], `${what} ${at}`);
    }
  }
});

test("each function looks at the account anew", async () => {
  const ways = {
    "doesn't list it": [(stores) => setOwn(stores, () => ({ photos: {} })), "gone"],
    "is from before photos": [(stores) => setOwn(stores, () => ({ photos: undefined, gonePhotos: undefined })), "gone"],
    "is being deleted": [(stores) => stores.routes.set(ROUTES.account(ACCOUNT), JSON.stringify({ format: 1, sessions: [], routes: {}, gone: [], deleting: { by: "x", at: 1 } }), { customMetadata: { deleting: "x" } }), "gone"],
    "isn't there": [(stores) => stores.routes.files.delete(ROUTES.account(ACCOUNT)), "gone"],
    "is blocked": [(stores) => block(stores.routes, ACCOUNT), "blocked"],
  };
  for (const [way, [change, code]] of Object.entries(ways)) {
    const stores = newStores();
    const [waiting, published, hidden] = [add(stores), add(stores, { approved: true }), add(stores, { approved: true })];
    report(stores, hidden, "person");
    const read = await Promise.all([waiting, published, hidden].map((id) => review.readPhoto(stores, id)));
    change(stores);
    for (const { id } of read) {
      if (code === "gone") assert.deepEqual([await review.readPhoto(stores, id), await review.readPicture(stores, id)], [null, null], way);
      else for (const look of [review.readPhoto, review.readPicture]) await fails(code, look(stores, id));
    }
    await fails(code, review.approve(stores, read[0]));
    await fails(code, review.decline(stores, waiting, "other"));
    await fails(code, review.takeDown(stores, published, "other"));
    await fails(code, review.keep(stores, read[2]));
    const { waiting: open, reported } = await review.overview(stores);
    assert.deepEqual([open, reported], [[], []], way);
    assert.ok(![...stores.photos.files.keys()].some((key) => /refused|kept/.test(key)), way);
    if (code !== "blocked") continue;
    await unblock(stores.routes, ACCOUNT);
    await review.approve(stores, read[0]);
  }
  // One that is being taken back, whatever its account says.
  const stores = newStores();
  const id = add(stores);
  stores.photos.set(AT.going(id), '{"format":1}');
  assert.equal(await review.readPhoto(stores, id), null);
  assert.deepEqual(await review.overview(stores), nothing);
});

test("a damaged file shows nothing, and keeps nobody from taking a photo down", async () => {
  const damages = {
    "the account": (stores) => stores.routes.set(ROUTES.account(ACCOUNT), "{"),
    "the photos in the account": (stores) => setOwn(stores, () => ({ photos: [] })),
    "the photo": (stores, id) => stores.photos.set(AT.photo(id), "{", { customMetadata: { account: ACCOUNT } }),
    "the check": (stores, id) => stores.photos.set(AT.check(id), '{"outcome":"person"}', { customMetadata: { outcome: "person" } }),
  };
  for (const [what, damage] of Object.entries(damages)) {
    const stores = newStores();
    const [waiting, published, hidden] = [add(stores), add(stores, { approved: true }), add(stores, { approved: true })];
    report(stores, hidden, "person");
    const [read, , reported] = await Promise.all([waiting, published, hidden].map((id) => review.readPhoto(stores, id)));
    for (const id of [waiting, published, hidden]) damage(stores, id);
    await fails("unreadable", review.readPhoto(stores, waiting));
    await fails("unreadable", review.approve(stores, read));
    await fails("unreadable", review.keep(stores, reported));
    await fails("unreadable", review.decline(stores, waiting, "other"));
    await fails("unreadable", review.takeDown(stores, waiting, "other"));
    assert.deepEqual((await review.overview(stores)).waiting, [waiting], what);
    for (const id of [published, hidden]) {
      await review.takeDown(stores, id, "home");
      assert.equal(saved(stores, AT.refused(id)).reason, "home", what);
    }
  }
  // Marks that can't be read: no yes, and nothing that was looked at.
  const stores = newStores();
  const [one, two] = [add(stores), add(stores, { approved: true })];
  report(stores, two, "person");
  for (const text of ["{", "null", "[]", ""]) {
    stores.photos.set(AT.approved(one), text);
    stores.photos.set(AT.kept(two), text);
    assert.equal((await review.readPhoto(stores, one)).state, "waiting");
    assert.equal((await review.readPhoto(stores, two)).state, "hidden");
  }
  await review.keep(stores, await review.readPhoto(stores, two));
  assert.equal((await review.readPhoto(stores, two)).state, "published");
});

test("the metadata isn't needed, so that Cloudflare's REST API will do too", async () => {
  const stores = newStores();
  const ids = [add(stores), add(stores, { approved: true }), add(stores, { outcome: null }), add(stores, { approved: true })];
  report(stores, ids[3], "person");
  const before = await review.overview(stores);
  const bare = Object.fromEntries(Object.entries(stores).map(([name, storage]) => [name, {
    get: async (key) => storage.get(key), put: async (key, what) => storage.put(key, what), delete: async (keys) => storage.delete(keys),
    list: async ({ prefix, cursor }) => {
      const page = await storage.list({ prefix, cursor });
      return { ...page, objects: page.objects.map(({ key }) => ({ key })) };
    },
  }]));
  assert.deepEqual(await review.overview(bare), before);
  assert.deepEqual([before.waiting, before.checking, before.reported.length], [[ids[0]], 1, 1]);
});

test("the modules for the review run anywhere, ask no server and log nothing", () => {
  const read = (name) => readFileSync(new URL(`../photos/${name}`, import.meta.url), "utf8");
  for (const name of ["review.js", "held.js", "photo.js", "picture.js", "form.js"]) for (const word of ["node:", "console.", "fetch(", "process.", "Buffer.", "cloudflare:"]) assert.ok(!read(name).includes(word), `${name}: ${word}`);
  // They need no more of a storage than this.
  assert.deepEqual([...new Set(read("review.js").match(/(?<=\b(?:photos|routes|storage)\.)\w+(?=\()/g))].sort(), ["get", "put"]);
  assert.ok(!/onlyIf|\.head\(/.test(read("review.js")));
  assert.deepEqual(Object.keys(review).sort(), ["approve", "decline", "isLocked", "keep", "overview", "readPhoto", "readPicture", "takeDown"]);
});

test("README.md says the same as the code", () => {
  const readme = readFileSync(new URL("../README.md", import.meta.url), "utf8");
  for (const name of [...Object.keys(review), ...Object.keys(heldModule)]) assert.ok(readme.includes(`\`${name}(`), name);
  const source = ["review.js", "held.js"].map((name) => readFileSync(new URL(`../photos/${name}`, import.meta.url), "utf8")).join("");
  for (const [, code] of source.matchAll(/new Problem\("([a-zA-Z]+)"/g)) assert.ok(readme.includes(`\`${code}\``), code);
  for (const reason of REPORTS) assert.ok(readme.slice(readme.indexOf("**Reasons for a report:**")).slice(0, 200).includes(`\`${reason}\``), reason);
  for (const word of [`${PHOTO.photos} for each account`, `${PHOTO.waiting} of them may wait`, `after **${PHOTO.patience / 86_400_000} days**`, "At most 100 new ones", "at most 20 photos in a turn and 3 at once"]) assert.ok(readme.includes(word), word);
});
