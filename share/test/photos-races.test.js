// Two things at once, and what breaks off in between: nothing that may be evidence is lost or asked about twice, and what a person settled stays so.
import assert from "node:assert/strict";
import { after, before, beforeEach, mock, test } from "node:test";
import { clearHeld, forgetHeld, handOver, listHeld, lookAtHeld, readHeld, reportHeld } from "../photos/held.js";
import { AT } from "../photos/photo.js";
import { approve, decline, keep, readPhoto, takeDown } from "../photos/review.js";
import { block, unblock } from "../routes/review.js";
import { chance, cutOff, DAY, first, HOUR, isTidy, onlyApple, pretend, SAYS, together } from "./photos-pretend.js";
import { ACCOUNT, add, drawing, report, setOwn, shaOf } from "./photos-storage.js";

const START = Date.parse("2027-02-03T10:00:00Z");
const { fetch } = globalThis;
before(() => {
  onlyApple();
  mock.timers.enable({ apis: ["Date"], now: START });
});
beforeEach(() => mock.timers.setTime(START));
after(() => {
  globalThis.fetch = fetch;
  mock.timers.reset();
});
const fails = (code, work) => assert.rejects(work, (error) => error.code === code);
async function begin(says) {
  const world = pretend({ says });
  const session = await world.signIn();
  const photo = world.photo();
  assert.equal((await world.send(photo, session)).status, 201);
  return { ...world, world, session, id: photo.id };
}
/** Later turns, each so late that nobody is at it any more. */
async function later(world, turns = 3) {
  for (let turn = 0; turn < turns; turn += 1) {
    mock.timers.tick(HOUR);
    await world.turn();
  }
}

test("1: one refusal is enough, also when what comes after it can't be written", async () => {
  const { world, stores, id } = await begin();
  world.says = () => (world.asked.length === 1 ? { outcome: "held", because: { refused: true }, photo: SAYS.held().photo } : SAYS.person());
  stores.photos.before = async (what, key) => {
    if (what === "put" && key === AT.picture(id)) throw new Error("Not now");
  };
  await world.turn();
  stores.photos.before = async () => {};
  await later(world);
  assert.equal(world.asked.length, 1);
  assert.equal((await listHeld(stores.held)).length, 1);
});

test("2: one that is taken back while the check looks is still put away later", async () => {
  const { world, stores, session, id } = await begin();
  world.says = async () => {
    assert.equal((await world.takeBack(id, session)).status, 204);
    return SAYS.held();
  };
  stores.held.before = async (what) => {
    if (what === "put") throw new Error("Not now");
  };
  await world.turn();
  await later(world);
  stores.held.before = async () => {};
  await later(world);
  assert.deepEqual([(await listHeld(stores.held)).map(({ pictures }) => pictures.includes("came")), world.about(id)], [[true], []]);
});

test("3: a report just before the deletion counts", async () => {
  const { world, stores, session, id } = await begin(() => ({ ...SAYS.person(), reasons: ["child"] }));
  await world.turn();
  await approve(stores, await readPhoto(stores, id));
  await world.turn();
  let status;
  stores.photos.before = async (what, keys) => {
    if (what !== "delete" || !String(keys).includes(AT.picture(id))) return;
    stores.photos.before = async () => {};
    ({ status } = await world.report(id, "intimate"));
  };
  assert.equal((await world.takeBack(id, session)).status, 204);
  assert.equal(status, 204);
  await later(world);
  assert.deepEqual([(await listHeld(stores.held)).map(({ pictures }) => pictures), world.about(id)], [[["drawn"]], []]);
});

test("4: what was reported isn't deleted by somebody who clears it at the same time", async () => {
  const { world, stores } = await begin(SAYS.held);
  await world.turn();
  const [{ name }] = await listHeld(stores.held);
  await lookAtHeld(stores.held, name, "drawn");
  let isReported;
  stores.held.before = async (what) => {
    if (what !== "delete") return;
    stores.held.before = async () => {};
    isReported = await reportHeld(stores, name, "123").then(() => true, () => false);
  };
  const isCleared = await clearHeld(stores.held, name).then(() => true, () => false);
  assert.notEqual(isReported, isCleared);
  const row = await readHeld(stores.held, name);
  if (isReported) assert.deepEqual([row.pictures, row.because], [["came", "drawn"], { child: "unsure", sexual: "yes" }]);
  else assert.equal(row, null);
});

test("5: an alert that was cleared doesn't come back from what is left", async () => {
  const { world, stores, id } = await begin(SAYS.held);
  stores.photos.before = async (what) => {
    if (what === "delete") throw new Error("Cut off");
  };
  await world.turn();
  stores.photos.before = async () => {};
  const [{ name }] = await listHeld(stores.held);
  await lookAtHeld(stores.held, name, "drawn");
  await clearHeld(stores.held, name);
  await later(world);
  assert.deepEqual([await listHeld(stores.held), world.about(id)], [[], []]);
  await fails("gone", clearHeld(stores.held, name));
});

// From here on, all of it at the same time: step by step in any order, and each step can be the last one or fail.

const SECRET = "b".repeat(64);
const SESSION = `${ACCOUNT}.${SECRET}`;
/** Straight in the storage, as signing in takes long. */
function quick(says) {
  const world = pretend({ says });
  setOwn(world.stores, () => ({ sessions: [shaOf(SECRET)] }));
  return world;
}
const gone = (error) => assert.ok(["gone", "blocked", "state", "locked", "changed", "reported", "unseen"].includes(error.code) || error.message === "Cut off", error.stack);
const WAYS = {
  takeBack: (world, id) => world.takeBack(id, SESSION),
  block: async (world) => {
    await block(world.stores.routes, ACCOUNT).catch(gone);
    await world.turn();
  },
  turn: (world) => world.turn(),
};
/** So many orders by chance for each. RACES=20 tries 20 times as many. */
const MANY = 60 * (Number(process.env.RACES) || 1);
/** `go` gets in which order, and which steps break: none, all from one on, or some. */
async function inAnyOrder(name, count, go) {
  for (let seed = 1; seed <= MANY; seed += 1) {
    const next = chance(seed);
    const [kind, last, which, odds] = [seed % 3, Math.floor(next() * 50), Math.floor(next() * count), next() * 0.15];
    // Some go on with the same work for longer.
    const stays = next();
    let me = 0;
    const choose = (waiting) => {
      if (next() > stays) me = Math.floor(next() * count);
      const mine = waiting.filter((step) => step.me === me);
      const from = mine.length ? mine : waiting;
      return from[Math.floor(next() * from.length)];
    };
    const breaks = (step, before) => (kind === 1 ? step.me === which && before >= last : kind === 2 && next() < odds);
    mock.timers.setTime(START);
    try {
      await go(choose, breaks);
    } catch (error) {
      error = new Error(`${name}, seed ${seed}: ${error.message}`, { cause: error });
      throw error;
    }
  }
}
/** The step that decided that a photo goes. */
const closedAt = (steps, id) => steps.findIndex(({ what, key, isBroken }) => what === "put" && key === AT.check(id) && !isBroken);
const indexOf = (steps, me, what, part) => steps.findIndex((step) => step.me === me && step.what === what && step.key.includes(part) && !step.isBroken);

test("a refusal is never lost and never asked about again, whatever happens at the same time", async () => {
  for (const [name, way] of [...Object.entries(WAYS), ["old", (world) => world.turn()]]) {
    const go = async (choose, breaks) => {
      const world = quick(() => (world.asked.length === 1 ? SAYS.held() : SAYS.person()));
      const id = add(world.stores, { outcome: null, age: name === "old" ? 30 * DAY + 1 : 0 });
      const { steps } = await together(world, [() => world.turn(), () => way(world, id)], choose, breaks);
      await later(world);
      const held = await listHeld(world.stores.held);
      assert.ok(world.asked.length <= 1, "asked twice");
      if (world.asked.length) assert.deepEqual(held.map(({ pictures }) => pictures.includes("came")), [true], "lost");
      else assert.ok(held.every(({ because }) => because.unanswered));
      isTidy(world);
      return steps.filter(({ me }) => me === 0).length;
    };
    await inAnyOrder(name, 2, go);
    if (!["takeBack", "turn"].includes(name)) continue;
    // One of them stops at each step, the other does a turn meanwhile, and that one is cut off at each step or not at all.
    for (let i = 0; i < 24; i += 1) {
      for (let last = 20; last < 60; last += 1) {
        mock.timers.setTime(START);
        const count = await go(first(i, 1000, [1, 0]), ({ me }, before) => me === 0 && before >= last);
        if (count <= last) break;
      }
    }
  }
});

test("a report is never lost to somebody who takes the photo away at the same time", async () => {
  const ways = { ...WAYS, takeDown: async (world, id) => (await takeDown(world.stores, id, "place").catch(gone), world.turn()) };
  for (const [name, way] of Object.entries(ways)) {
    const go = async (choose, breaks) => {
      const world = quick();
      const { stores } = world;
      const id = add(stores, { open: ["child"], approved: true });
      const { results, steps } = await together(world, [() => way(world, id), () => world.report(id, "intimate")], choose, breaks);
      const noted = indexOf(steps, 1, "put", "v1/reports/");
      const isNoted = noted >= 0;
      await later(world);
      const held = await listHeld(stores.held);
      const isGone = !world.about(id).length;
      const deleted = indexOf(steps, 0, "delete", AT.picture(id));
      if (held.length) {
        const [{ because, pictures }, ...others] = held;
        assert.equal(others.length, 0);
        // Cut off while it was put away by whoever came too late: the picture is there, and not why.
        if (because || !results[1].error && results[1].value.status === 204) assert.deepEqual(because, { child: "unsure", sexual: "reported", reports: ["intimate"] });
        // Only when the picture was gone before anybody reported it, or this was cut off before it could save it.
        if (!pictures.length) assert.ok(deleted >= 0 && closedAt(steps, id) < noted && (deleted < noted || results[1].value?.status !== 204 || deleted < indexOf(steps, 1, "get", AT.picture(id))), "the picture is lost");
      } else if (isGone && isNoted) {
        // Only when it was settled before that the photo goes, and either its picture was gone when this looked, or this was cut off and nobody heard a yes.
        assert.ok(closedAt(steps, id) >= 0 && closedAt(steps, id) < noted, "lost");
        // When it came for the picture, or went on without.
        const [looked] = [indexOf(steps, 1, "get", AT.picture(id)), steps.findIndex(({ me, key }, index) => index > noted && me === 1 && key === AT.list)].filter((index) => index >= 0);
        if (results[1].value?.status === 204) assert.ok(deleted >= 0 && steps.some(({ me, key }, index) => index > noted && me === 1 && key === AT.check(id)) && deleted < looked, "lost, and the phone was told that it is noted");
      }
      if (!isGone && isNoted) assert.deepEqual(world.listed(), []);
      isTidy(world);
      return steps.length;
    };
    await inAnyOrder(name, 2, go);
    if (name !== "takeBack") continue;
    for (let i = 0; i < 40; i += 1) for (const j of [1, 2, 3, 5, 8, 100]) await go(first(i, j));
  }
});

test("what a person hands over is never lost to somebody who takes the photo away, or says no to it", async () => {
  const ways = { ...WAYS, decline: async (world, id) => (await decline(world.stores, id, "place").catch(gone), world.turn()) };
  for (const [name, way] of Object.entries(ways)) {
    await inAnyOrder(name, 2, async (choose, breaks) => {
      const world = quick();
      const { stores } = world;
      const id = add(stores);
      const { results, steps } = await together(world, [() => way(world, id), () => handOver(stores, id, { looked: true })], choose, breaks);
      if (results[1].error) gone(results[1].error);
      await later(world);
      const held = await listHeld(stores.held);
      const noted = indexOf(steps, 1, "put", AT.handed(id));
      const isLate = closedAt(steps, id) >= 0 && closedAt(steps, id) < noted;
      // Cut off after it was closed by somebody else: the picture is there, and not why. The person hasn't heard that it worked.
      if (held.length && !(isLate && results[1].error && !held[0].because)) assert.deepEqual([held.length, held[0].because, Boolean(held[0].looked)], [1, { person: true }, true]);
      if (!results[1].error) assert.equal(held.length, 1);
      if (held.length && !held[0].pictures.length) assert.ok(indexOf(steps, 0, "delete", AT.picture(id)) >= 0);
      // Also when this was cut off: from when it is noted, whoever takes the photo away sees it.
      if (noted >= 0 && !held.length) assert.ok(isLate, "lost");
      isTidy(world);
    });
  }
});

/** An alert, and all of its photo is still there, as the rest was cut off. */
async function halfWay() {
  const world = quick(SAYS.held);
  const id = add(world.stores, { outcome: null });
  world.stores.photos.before = async (what) => {
    if (what === "delete") throw new Error("Cut off");
  };
  await world.turn();
  world.stores.photos.before = async () => {};
  const [{ name }] = await listHeld(world.stores.held);
  await lookAtHeld(world.stores.held, name, "drawn");
  assert.ok(world.about(id).length);
  return { world, stores: world.stores, id, name };
}

test("an alert is settled once: cleared for good or kept for a year, whoever else is at it", async () => {
  const go = async (choose, breaks, more = []) => {
    const { world, stores, id, name } = await halfWay();
    const works = [() => clearHeld(stores.held, name), () => reportHeld(stores, name, "42"), ...more.map((work) => () => work(world, id, name))];
    const { results } = await together(world, works, choose, breaks);
    for (const { error } of results) if (error) gone(error);
    const [isCleared, isReported] = results.map(({ error }) => !error);
    assert.ok(!(isCleared && isReported), "both");
    await later(world);
    const row = await readHeld(stores.held, name);
    if (isCleared) assert.equal(row, null, "it came back");
    if (isReported) assert.equal(row.state, "reported");
    if (row) {
      assert.deepEqual(row.pictures, ["came", "drawn"]);
      assert.deepEqual(row.because, { child: "unsure", sexual: "yes" });
      assert.ok(row.looked);
      // Whoever had a number can finish it, and before its year is over nothing deletes it.
      if (row.report) {
        await reportHeld(stores, name, "42");
        assert.ok(stores.routes.files.has(`v1/blocked/${ACCOUNT}.json`));
        await fails("reported", clearHeld(stores.held, name));
        await fails("early", forgetHeld(stores.held, name));
        await later(world);
        assert.deepEqual((await readHeld(stores.held, name)).pictures, ["came", "drawn"]);
      } else await clearHeld(stores.held, name);
    }
    await later(world);
    assert.deepEqual(world.about(id), []);
    assert.equal((await listHeld(stores.held)).length, row?.report ? 1 : 0);
    if (!row?.report) assert.deepEqual([...stores.held.files.keys()], [`v1/${name}/settled.json`]);
    assert.equal(world.asked.length, 1);
    isTidy(world);
  };
  for (let i = 0; i < 12; i += 1) for (let j = 1; j < 12; j += 1) await go(first(i, j));
  await inAnyOrder("clear and report", 2, go);
  await inAnyOrder("and a turn", 3, (choose, breaks) => go(choose, breaks, [(world) => world.turn()]));
  await inAnyOrder("and it is taken back", 3, (choose, breaks) => go(choose, breaks, [(world, id) => world.takeBack(id, SESSION)]));
  await inAnyOrder("and somebody looks", 3, (choose, breaks) => go(choose, breaks, [(world, _, name) => lookAtHeld(world.stores.held, name, "came")]));
});

test("a picture that is written after its photo was deleted belongs to the alert that is there, also when that one was cleared", async () => {
  for (const isCleared of [false, true]) {
    const world = quick(SAYS.held);
    const { stores } = world;
    const id = add(stores, { outcome: null });
    await world.turn();
    const [{ name }] = await listHeld(stores.held);
    if (isCleared) {
      await lookAtHeld(stores.held, name, "came");
      await clearHeld(stores.held, name);
    }
    stores.photos.set(AT.picture(id), drawing());
    stores.photos.set(AT.check(id), JSON.stringify({ format: 1, outcome: "held", because: {}, closed: true }), { customMetadata: { outcome: "held", closed: "yes" } });
    stores.photos.set(AT.going(id), "{}", { customMetadata: { account: ACCOUNT } });
    await later(world);
    assert.deepEqual((await listHeld(stores.held)).map((row) => row.name), isCleared ? [] : [name]);
    assert.deepEqual(world.about(id), []);
  }
});

test("an alert that is cleared while the photo is still being put away is gone for good", async () => {
  const go = async (choose, breaks) => {
    const { world, stores, id, name } = await halfWay();
    const { results } = await together(world, [() => world.turn(), () => clearHeld(stores.held, name), () => world.turn()], choose, breaks);
    await later(world);
    if (results[1].error) {
      gone(results[1].error);
      if (await readHeld(stores.held, name)) await clearHeld(stores.held, name);
    }
    await later(world);
    assert.deepEqual([...stores.held.files.keys()], [`v1/${name}/settled.json`]);
    assert.deepEqual(world.about(id), []);
  };
  await inAnyOrder("turns", 3, go);
  for (let i = 0; i < 60; i += 1) for (const j of [1, 3, 4, 100]) await go(first(i, j));
});

test("a yes, or leaving a report, never brings back what is taken away", async () => {
  const yes = {
    approve: async ({ stores }, id) => approve(stores, await readPhoto(stores, id)),
    keep: async ({ stores }, id) => keep(stores, await readPhoto(stores, id)),
  };
  for (const [word, say] of Object.entries(yes)) {
    for (const [name, way] of Object.entries({ takeBack: WAYS.takeBack, block: WAYS.block })) {
      await inAnyOrder(`${word} and ${name}`, 2, async (choose, breaks) => {
        const world = quick();
        const id = add(world.stores, { approved: word === "keep" });
        // One report that is enough together with the one that a person leaves now.
        if (word === "keep") for (const reason of ["child", "intimate"]) report(world.stores, id, reason);
        const { results } = await together(world, [() => way(world, id), () => say(world, id)], choose, breaks);
        if (results[1].error) gone(results[1].error);
        if (name === "takeBack" && results[0].value?.status !== 204) await world.takeBack(id, SESSION);
        if (name === "block") await block(world.stores.routes, ACCOUNT);
        await later(world);
        assert.deepEqual([world.about(id), world.listed()], [[], []]);
        assert.equal((await listHeld(world.stores.held)).length, word === "keep" ? 1 : 0);
        isTidy(world);
      });
    }
  }
});

test("whoever closes a photo finds out that somebody is just asking about it, also without a mark that it is taken back", async () => {
  for (let last = 0, isOver = false; !isOver; last += 1) {
    mock.timers.setTime(START);
    const world = quick(() => (world.asked.length === 1 ? SAYS.held() : SAYS.person()));
    const id = add(world.stores, { outcome: null });
    const isCheck = ({ what, key }) => what === "put" && key === AT.check(id);
    // The first is about to ask. The second is about to close it, as it was blocked meanwhile. Then the first asks, and is cut off after some steps.
    let [phase, since] = [0, 0];
    const next = (waiting) => {
      const [one, two] = [0, 1].map((me) => waiting.find((step) => step.me === me));
      if (phase === 0 && one && isCheck(one)) phase = 1;
      if (phase === 1 && two && isCheck(two)) phase = 2;
      return (phase === 1 ? two : one) ?? waiting[0];
    };
    await together(world, [() => world.turn(), () => WAYS.block(world)], next, ({ me }) => phase === 2 && me === 0 && since++ > last);
    isOver = since <= last;
    assert.equal(phase, 2);
    await later(world);
    // None when it was cut off right before. Nobody can tell that apart, so it is put away too.
    assert.ok(world.asked.length <= 1);
    assert.deepEqual([(await listHeld(world.stores.held)).map(({ pictures }) => pictures.includes("came")), world.about(id)], [[true], []], `cut off after ${last}`);
  }
});

test("the same photo can come again after unblocking, and nothing of the old one counts for it", async () => {
  const seen = new Set();
  for (let step = 0, isOver = false; !isOver; step += 1) {
    const world = pretend();
    const { stores } = world;
    const session = await world.signIn();
    const photo = world.photo();
    const { id } = photo;
    await world.send(photo, session);
    await world.turn();
    await approve(stores, await readPhoto(stores, id));
    await world.report(id, "private");
    await keep(stores, await readPhoto(stores, id));
    await world.report(id, "other");
    await block(stores.routes, session.split(".")[0]);
    ({ isOver } = await cutOff(world, step, () => world.turn()));
    await unblock(stores.routes, session.split(".")[0]);
    const { status } = await world.send(photo, session);
    seen.add(status);
    if (status === 200) {
      // Nothing was done yet, so it is still the old one.
      assert.equal((await readPhoto(stores, id)).state, "hidden", `step ${step}`);
      await later(world);
      assert.equal((await readPhoto(stores, id)).state, "hidden", `step ${step}`);
      continue;
    }
    if (status === 503) {
      await later(world);
      assert.equal((await world.send(photo, session)).status, 201, `step ${step}`);
    } else assert.equal(status, 201);
    assert.deepEqual(world.about(id).sort(), [AT.photo(id), AT.received(id)], `step ${step}`);
  }
  assert.deepEqual([...seen].sort(), [200, 201, 503]);
});

test("a photo that was handed over can't be refused any more, and the hiker hears nothing else", async () => {
  const world = quick();
  const { stores } = world;
  const id = add(stores);
  stores.held.before = async (what) => {
    if (what === "put") throw new Error("Not now");
  };
  await assert.rejects(handOver(stores, id, { looked: true }));
  await fails("locked", decline(stores, id, "place"));
  assert.equal((await readPhoto(stores, id)).state, "refused");
  assert.deepEqual((await world.standing(SESSION)).photos, [{ id, state: "refused", reason: "other" }]);
  await later(world);
  assert.ok(world.about(id).includes(AT.picture(id)));
  stores.held.before = async () => {};
  await later(world);
  const [alert, ...others] = await listHeld(stores.held);
  assert.deepEqual([others, alert.because, alert.pictures, Boolean(alert.looked), world.about(id)], [[], { person: true }, ["drawn"], true, []]);
});

test("a report counts also when what was decided can't be read, or the alert isn't all there yet", async () => {
  const { stores, name } = await halfWay();
  const at = (file) => `v1/${name}/${file}`;
  const about = stores.held.files.get(at("about.json")).saved;
  stores.held.files.delete(at("about.json"));
  stores.held.set(at("settled.json"), "{");
  await fails("reported", clearHeld(stores.held, name));
  await fails("unreadable", reportHeld(stores, name, "42"));
  assert.deepEqual([(await readHeld(stores.held, name)).state, (await readHeld(stores.held, name)).report], ["waiting", "42"]);
  await fails("reported", clearHeld(stores.held, name));
  stores.held.set(at("about.json"), about);
  await reportHeld(stores, name, "42");
  assert.equal((await readHeld(stores.held, name)).state, "reported");
});

test("only what was no refusal is asked about again when its picture can't be written", async () => {
  const world = quick();
  const id = add(world.stores, { outcome: null });
  world.stores.photos.before = async (what, key) => {
    if (what === "put" && key === AT.picture(id)) throw new Error("Not now");
  };
  await world.turn();
  assert.equal(await readPhoto(world.stores, id), null);
  world.stores.photos.before = async () => {};
  await later(world, 1);
  assert.deepEqual([world.asked.length, (await readPhoto(world.stores, id)).state], [2, "waiting"]);
});
