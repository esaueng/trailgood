// Two things at once, and what breaks off in between: nothing that may be evidence is lost or asked about twice, and what a person settled stays so.
import assert from "node:assert/strict";
import { after, before, beforeEach, mock, test } from "node:test";
import { clearHeld, forgetHeld, handOver, listHeld, lookAtHeld, readHeld, reportHeld } from "../photos/held.js";
import { AT } from "../photos/photo.js";
import { approve, decline, keep, readPhoto, takeDown } from "../photos/review.js";
import { block, unblock } from "../routes/review.js";
import { atStep, chance, cutOff, DAY, first, HOUR, isTidy, MINUTE, onlyApple, pretend, SAYS, together } from "./photos-pretend.js";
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

test("6: a report that comes while the photo is deleted and nothing can be put away isn't lost", async () => {
  const { world, stores, session, id } = await begin(() => ({ ...SAYS.person(), reasons: ["child"] }));
  await world.turn();
  await approve(stores, await readPhoto(stores, id));
  await world.turn();
  const shut = async () => {
    throw new Error("Not now");
  };
  stores.photos.before = async (what, keys) => {
    if (what !== "delete" || !String(keys).includes(AT.picture(id))) return;
    stores.photos.before = async () => {};
    stores.held.before = shut;
    await world.report(id, "intimate");
  };
  assert.equal((await world.takeBack(id, session)).status, 204);
  await later(world);
  assert.deepEqual([world.listed(), (await world.ask("GET", `photos/picture/${id}`)).status], [[], 404]);
  stores.held.before = async () => {};
  await later(world);
  assert.deepEqual([(await listHeld(stores.held)).map(({ pictures }) => pictures), world.about(id)], [[["drawn"]], []]);
});

test("7: an ID that was held is used up, also for the same picture from somebody else", async () => {
  for (const isCleared of [true, false]) {
    const world = pretend({ says: SAYS.held });
    const { stores } = world;
    const photo = world.photo();
    await world.send(photo, await world.signIn("one"));
    await world.turn();
    const [{ name }] = await listHeld(stores.held);
    await lookAtHeld(stores.held, name, "came");
    if (isCleared) await clearHeld(stores.held, name);
    const session = await world.signIn("two");
    const said = await world.send(photo, session);
    assert.deepEqual([said.status, said.error], [409, "taken"]);
    assert.deepEqual((await world.standing(session)).photos, []);
    assert.equal((await world.send({ ...photo, id: "c".repeat(32) }, session)).status, 201);
    await later(world);
    assert.deepEqual([world.asked.length, (await listHeld(stores.held)).length], [2, isCleared ? 1 : 2]);
  }
});

test("8: unblocking and sending again while the photo is being deleted never leaves an account with a photo that isn't there", async () => {
  for (let step = 0, isOver = false; !isOver; step += 1) {
    const world = pretend();
    const session = await world.signIn();
    const [account] = session.split(".");
    const photo = world.photo();
    await world.send(photo, session);
    await world.turn();
    await block(world.stores.routes, account);
    let status;
    ({ isOver } = await atStep(world, step, () => world.turn(), async () => {
      await unblock(world.stores.routes, account);
      ({ status } = await world.send(photo, session));
    }));
    if (isOver) break;
    await later(world);
    isTidy(world);
    // What the app has heard is so. And where it was told to wait, it can send it then, or it is there again.
    if (status !== 200) assert.ok(status === 503 && [200, 201].includes((await world.send(photo, session)).status), `step ${step}: ${status}`);
    assert.deepEqual((await world.standing(session)).photos.map(({ id }) => id), [photo.id], `step ${step}`);
    isTidy(world);
  }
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
/** `go` gets in which order, and which steps break: none, all from one on, some, or all of the storage for held photos, also for a while after that. */
async function inAnyOrder(name, count, go) {
  for (let seed = 1; seed <= MANY; seed += 1) {
    const next = chance(seed);
    const [kind, last, which, odds] = [seed % 4, Math.floor(next() * 50), Math.floor(next() * count), next() * 0.15];
    // Some go on with the same work for longer.
    const stays = next();
    let me = 0;
    const choose = (waiting) => {
      if (next() > stays) me = Math.floor(next() * count);
      const mine = waiting.filter((step) => step.me === me);
      const from = mine.length ? mine : waiting;
      return from[Math.floor(next() * from.length)];
    };
    const breaks = (step, before) => (kind === 1 ? step.me === which && before >= last : kind === 2 ? next() < odds : kind === 3 && step.store === "held");
    breaks.isShut = kind === 3;
    mock.timers.setTime(START);
    try {
      await go(choose, breaks);
    } catch (error) {
      error = new Error(`${name}, seed ${seed}: ${error.message}`, { cause: error });
      throw error;
    }
  }
}
/** Later turns after that, the first ones without the storage for held photos if it broke. Nobody gets to see anything meanwhile that is taken away. */
async function afterwards(world, breaks) {
  if (breaks?.isShut) {
    world.stores.held.before = async () => {
      throw new Error("Cut off");
    };
    await later(world);
    world.stores.held.before = async () => {};
  }
  await later(world);
}
const indexOf = (steps, what, part) => steps.findIndex((step) => step.what === what && step.key.includes(part) && !step.isBroken);

test("a refusal is never lost and never asked about again, whatever happens at the same time", async () => {
  for (const [name, way] of [...Object.entries(WAYS), ["old", (world) => world.turn()]]) {
    const go = async (choose, breaks) => {
      const world = quick(() => (world.asked.length === 1 ? SAYS.held() : SAYS.person()));
      const id = add(world.stores, { outcome: null, age: name === "old" ? 30 * DAY + 1 : 0 });
      const { steps } = await together(world, [() => world.turn(), () => way(world, id)], choose, breaks);
      await afterwards(world, breaks);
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
  const all = [[["child"], ["intimate"]], [["sexual"], ["child"]], [[], ["child", "intimate"]]];
  for (const [name, way] of Object.entries(ways)) {
    for (const [open, reasons] of all) {
      const go = async (choose, breaks) => {
        const world = quick();
        const { stores } = world;
        const id = add(stores, { open, approved: true });
        const { results, steps } = await together(world, [() => way(world, id), ...reasons.map((reason) => () => world.report(id, reason))], choose, breaks);
        const noted = reasons.filter((reason) => indexOf(steps, "put", AT.report(id, reason)) >= 0);
        await afterwards(world, breaks);
        const held = await listHeld(stores.held);
        const isGone = !world.about(id).length;
        // From when it is noted it counts, whatever becomes of the photo and of whoever reports it. And one that nobody told otherwise is noted, or came when there was no picture any more.
        if (noted.length === reasons.length && isGone) {
          const [{ because, pictures }, ...others] = held;
          assert.deepEqual([others, pictures, because.sexual ?? because.child], [[], ["drawn"], open[0] === "sexual" ? "unsure" : "reported"]);
        }
        if (!noted.length) assert.equal(held.length, 0);
        if (!isGone && noted.length) assert.deepEqual(world.listed(), []);
        const deleted = indexOf(steps, "delete", AT.picture(id));
        for (const [index, reason] of reasons.entries()) if (results[index + 1].value?.status === 204 && !noted.includes(reason)) assert.ok(deleted >= 0, "the phone was told that it is noted");
        isTidy(world);
      };
      await inAnyOrder(`${name} and ${reasons}`, 1 + reasons.length, go);
      if (name !== "takeBack" || reasons.length > 1) continue;
      for (let i = 0; i < 40; i += 1) for (const j of [1, 2, 3, 5, 8, 100]) await go(first(i, j));
    }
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
      await afterwards(world, breaks);
      const held = (await listHeld(stores.held)).map(({ because, looked, pictures }) => [because, Boolean(looked), pictures]);
      // From when it is noted, also when the rest was cut off.
      const isNoted = indexOf(steps, "put", AT.handed(id)) >= 0;
      assert.deepEqual(held, isNoted ? [[{ person: true }, true, ["drawn"]]] : []);
      if (!results[1].error) assert.ok(isNoted);
      isTidy(world);
    });
  }
});

test("blocking, unblocking and sending again at any moment: what the app hears is so, and what may be evidence is put away", async () => {
  for (const isLocked of [false, true]) {
    await inAnyOrder(isLocked ? "evidence" : "any photo", 3, async (choose, breaks) => {
      const world = quick();
      const { stores } = world;
      const photo = world.photo();
      const { id } = photo;
      assert.equal((await world.send(photo, SESSION)).status, 201);
      world.says = () => ({ ...SAYS.person(), reasons: isLocked ? ["child", "sexual"] : [] });
      await world.turn();
      await block(stores.routes, ACCOUNT);
      const said = [];
      const again = async () => {
        await unblock(stores.routes, ACCOUNT);
        said.push((await world.send(photo, SESSION)).status);
        await block(stores.routes, ACCOUNT);
        await unblock(stores.routes, ACCOUNT);
        said.push((await world.send(photo, SESSION)).status);
      };
      const { results, steps } = await together(world, [() => world.turn(), again, () => world.turn()], choose, breaks);
      await unblock(stores.routes, ACCOUNT);
      await afterwards(world, breaks);
      isTidy(world);
      const isThere = world.about(id).length > 0;
      const shown = (await world.standing(SESSION)).photos.map((one) => one.id);
      assert.deepEqual(shown, isThere ? [id] : []);
      // Where nothing was cut off, the last thing that the app heard is how it is.
      if (!steps.some(({ isBroken, store }) => isBroken && store !== "held") && !results[1].error) assert.equal(isThere, [200, 201].includes(said.at(-1)), `${said}`);
      const held = await listHeld(stores.held);
      const isClosed = steps.some(({ what, key, isBroken }) => what === "put" && key === AT.check(id) && !isBroken);
      if (!isLocked) assert.equal(held.length, 0);
      else if (!isThere) assert.deepEqual([isClosed, held.map(({ pictures }) => pictures)], [true, [["drawn"]]]);
      // Then it can come again, but for one that was held.
      if (!isThere) assert.deepEqual((await world.send(photo, SESSION)).status, isLocked ? 409 : 201);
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
    await afterwards(world, breaks);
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
    await afterwards(world, breaks);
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
        await afterwards(world, breaks);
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
  assert.deepEqual([...seen].sort(), [200, 503]);
});

test("an ID stays taken for ten minutes after the last one that deleted its photo began with that", async () => {
  const world = quick();
  const { stores } = world;
  const photo = world.photo();
  const { id } = photo;
  await world.send(photo, SESSION);
  await world.turn();
  // For long it can't be deleted.
  stores.photos.before = async (what) => {
    if (what === "delete") throw new Error("Not now");
  };
  await block(stores.routes, ACCOUNT);
  await later(world);
  await unblock(stores.routes, ACCOUNT);
  assert.equal((await world.send(photo, SESSION)).status, 503);
  stores.photos.before = async () => {};
  for (const minutes of [0, 5]) {
    mock.timers.tick(minutes * MINUTE);
    await world.turn();
    assert.deepEqual([world.about(id), (await world.send(photo, SESSION)).status], [[], 503]);
  }
  mock.timers.tick(6 * MINUTE);
  await world.turn();
  assert.ok(!stores.photos.files.has(AT.check(id)));
  assert.equal((await world.send(photo, SESSION)).status, 201);
});

test("a photo that its account has forgotten isn't taken for a new one, also while the check is still at it", async () => {
  const world = pretend();
  const { stores } = world;
  const photo = world.photo();
  await world.send(photo, await world.signIn());
  let again;
  world.says = async () => {
    await world.remove();
    again = await world.signIn();
    assert.equal((await world.send(photo, again)).status, 503);
    assert.deepEqual((await world.standing(again)).photos, []);
    return SAYS.person();
  };
  await world.turn();
  await later(world);
  isTidy(world);
  assert.deepEqual([world.about(photo.id), await listHeld(stores.held)], [[], []]);
  // It went with the account, and that is taking it back.
  assert.equal((await world.send(photo, again)).error, "takenBack");
  assert.deepEqual((await world.standing(again)).photos, []);
});

test("nobody hears that they have taken a photo back when they were only blocked while they sent it", async () => {
  for (let step = 0, isOver = false; !isOver; step += 1) {
    const world = quick();
    const photo = world.photo();
    const { isOver: isEnd, result } = await atStep(world, step, () => world.send(photo, SESSION), async () => {
      await block(world.stores.routes, ACCOUNT);
      await world.turn();
      await unblock(world.stores.routes, ACCOUNT);
    });
    isOver = isEnd;
    assert.ok([201, 503].includes(result.status), `step ${step}: ${result.status}`);
    await later(world);
    isTidy(world);
    if (result.status === 201) assert.ok(world.about(photo.id).length, `step ${step}`);
  }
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
