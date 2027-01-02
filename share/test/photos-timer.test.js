// What the Worker does with photos every five minutes, with a stand-in for the check, cut off at every single step and with two turns at once: `pnpm test`.
import assert from "node:assert/strict";
import { after, before, beforeEach, mock, test } from "node:test";
import { check } from "../photos/check.js";
import { REASONS } from "../photos/form.js";
import { clearHeld, listHeld, lookAtHeld, readHeld, reportHeld } from "../photos/held.js";
import { AT, PUBLISHED } from "../photos/photo.js";
import { approve, decline, overview, readPhoto } from "../photos/review.js";
import { LEASE } from "../photos/timer.js";
import { AT as ROUTES } from "../routes/route.js";
import { atStep, cutOff, DAY, everywhere, HOUR, isTidy, MINUTE, onlyApple, pretend, proof, SAYS, until } from "./photos-pretend.js";
import { add, drawing, report, setOwn, shaOf } from "./photos-storage.js";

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
const saved = ({ stores }, key) => JSON.parse(stores.photos.files.get(key).saved);
const cameOf = (photo) => new Uint8Array(Buffer.from(photo.picture, "base64"));

/** Somebody who has just sent a photo. */
async function begin(more) {
  const world = pretend(more);
  const session = await world.signIn();
  const photo = world.photo();
  assert.equal((await world.send(photo, session)).status, 201);
  return { ...world, world, session, account: session.split(".")[0], photo, id: photo.id };
}

test("what the check says decides what becomes of a photo", async () => {
  const stands = async ({ world, session }) => (await world.standing(session)).photos.map(({ state, reason }) => [state, reason]);
  for (const [outcome, state, files] of [
    ["person", ["waiting", undefined], ["checks", "photos", "pictures"]],
    ["refused", ["refused", "person"], []],
    ["held", ["refused", "other"], []],
    ["waits", ["waiting", undefined], ["checks", "photos", "received"]],
  ]) {
    const all = await begin({ says: SAYS[outcome] });
    const { world, id, stores, photo } = all;
    const sent = new Date().toISOString();
    await world.turn();
    assert.equal(world.asked[0].sha256, shaOf(cameOf(photo)));
    assert.deepEqual(await stands(all), [state], outcome);
    assert.deepEqual(world.about(id).map((key) => key.split("/")[1]).sort(), files, outcome);
    const held = await listHeld(stores.held);
    assert.equal(held.length, outcome === "held" ? 1 : 0);
    if (outcome === "held") {
      assert.deepEqual(held[0].because, { child: "unsure", sexual: "yes" });
      assert.deepEqual(await lookAtHeld(stores.held, held[0].name, "came"), cameOf(photo));
      assert.equal((await lookAtHeld(stores.held, held[0].name, "drawn")).length > 100, true);
      const known = await readHeld(stores.held, held[0].name);
      assert.deepEqual([known.account, known.trail, known.at, known.month, known.asked, known.arrived], [all.account, photo.trail, photo.at, photo.month, 1, sent]);
    }
    mock.timers.tick(5 * MINUTE);
    await world.turn();
    assert.deepEqual([await stands(all), world.listed()], [[state], []], outcome);
    assert.equal(world.asked.length, outcome === "waits" ? 2 : 1);
    isTidy(world);
  }
});

test("no photo is shown without a person, whatever the check or a file says, and no setting changes that", async () => {
  for (const setting of ["no", "No", "", "off", false, null, undefined]) {
    const { world, stores, session, id } = await begin({ says: () => ({ outcome: "person", reasons: [], photo: drawing() }) });
    world.env.EVERY_PHOTO_TO_A_PERSON = setting;
    for (let turn = 0; turn < 3; turn += 1) {
      await world.turn();
      mock.timers.tick(DAY);
    }
    assert.deepEqual([saved(world, AT.check(id)).outcome, world.listed(), (await world.standing(session)).photos[0].state], ["person", [], "waiting"]);
    assert.equal((await world.ask("GET", `photos/picture/${id}`)).status, 404);
    assert.deepEqual((await overview(stores)).waiting, [id]);
    await world.approve();
    await world.turn();
    assert.deepEqual(world.listed(), [id]);
    isTidy(world);
  }
  // Another word in the file of the check doesn't do it either, with a yes of a person to go with it or without.
  const world = pretend();
  const good = add(world.stores, { approved: true });
  for (const outcome of ["fine", "approved", "published", ""]) {
    for (const approved of [true, false]) {
      const id = add(world.stores, { approved, more: { outcome } });
      await world.turn();
      await world.turn();
      assert.ok(!world.listed().includes(id), outcome);
      assert.equal((await world.ask("GET", `photos/picture/${id}`)).status, 404);
      await assert.rejects(readPhoto(world.stores, id), { code: "unreadable" });
    }
  }
  assert.deepEqual(world.listed(), [good]);
});

test("nobody gets another picture than the one that a person has said yes to", async () => {
  const { world, stores, id } = await begin({ approves: true });
  await world.turn();
  await world.turn();
  assert.equal((await world.ask("GET", `photos/picture/${id}`)).status, 200);
  const files = new Map(stores.photos.files);
  for (const [key, what] of [[AT.picture(id), drawing()], [AT.approved(id), JSON.stringify({ format: 1, sha256: shaOf(drawing()) })], [AT.approved(id), "{"], [AT.approved(id), "null"], [AT.approved(id)], [AT.picture(id)]]) {
    if (what) stores.photos.set(key, what);
    else stores.photos.files.delete(key);
    assert.deepEqual([world.listed(), (await world.ask("GET", `photos/picture/${id}`)).status], [[id], 404], key);
    stores.photos.files.set(key, files.get(key));
  }
  assert.equal((await world.ask("GET", `photos/picture/${id}`)).status, 200);
});

test("a turn that is cut off anywhere is finished by a later one, and a held photo is never lost", async () => {
  for (const [outcome, approves] of [["person"], ["person", true], ["refused"], ["held"]]) {
    const steps = await everywhere(() => begin({ says: SAYS[outcome], approves }), async ({ world, stores, session, id, photo }, at) => {
      const { isOver } = await cutOff(world, at, () => world.turn());
      // Nobody else is at it while this one may be.
      const asked = world.asked.length;
      await world.turn();
      const claimed = stores.photos.files.get(AT.check(id));
      if (claimed?.customMetadata.at) assert.equal(world.asked.length, asked);
      if (outcome === "held" && asked) {
        const isKept = (await listHeld(stores.held)).length === 1;
        assert.ok(isKept || stores.photos.files.has(AT.received(id)));
      }
      for (let turns = 0; turns < 3; turns += 1) {
        mock.timers.tick(11 * MINUTE);
        await world.turn();
      }
      assert.ok(world.asked.length <= 1);
      const own = world.own(session).photos[id];
      const held = await listHeld(stores.held);
      // Cut off while it was asked, when nobody can know what the answer was: then it counts as the worst.
      const isUnanswered = held[0]?.because.unanswered === true;
      assert.equal(own, isUnanswered ? "other" : { person: approves ? PUBLISHED : null, refused: "person", held: "other" }[outcome]);
      assert.equal(held.length, outcome === "held" || isUnanswered ? 1 : 0);
      if (!isUnanswered) assert.equal(world.asked.length, 1);
      if (held.length) {
        // The one that was drawn anew can be lost with what was cut off.
        assert.ok(held[0].pictures.includes("came"));
        assert.deepEqual(await lookAtHeld(stores.held, held[0].name, "came"), cameOf(photo));
      }
      isTidy(world);
      return isOver;
    });
    assert.ok(steps > 20);
  }
});

/** Counts what is asked of the storages, but for what says whose turn it is. */
function counted(stores) {
  const seen = [];
  for (const storage of Object.values(stores)) {
    storage.before = async (what, key) => {
      if (String(key) !== AT.turn) seen.push(`${what} ${key}`);
    };
  }
  return seen;
}
const turnIn = (stores) => JSON.parse(stores.photos.files.get(AT.turn).saved);

test("a turn that was cut off anywhere keeps all others away for 18 minutes, and then the next one goes on", async () => {
  await everywhere(() => begin(), async ({ world, stores, session, id }, at) => {
    const { isOver } = await cutOff(world, at, () => world.turn());
    const isTaken = Boolean(stores.photos.files.get(AT.turn) && turnIn(stores).by);
    // Before it had begun, or once it was all done, nobody has to wait.
    assert.equal(isTaken, at >= 2 && !isOver, `step ${at}`);
    if (isTaken) {
      for (const minutes of [0, 5, 5, 5, 3]) {
        mock.timers.tick(minutes * MINUTE);
        const seen = counted(stores);
        await world.turn();
        assert.deepEqual([seen, Boolean(turnIn(stores).by)], [[], true]);
      }
    }
    // The next time that Cloudflare calls it after that.
    mock.timers.tick(2 * MINUTE);
    const seen = counted(stores);
    await world.turn();
    assert.ok(seen.length);
    assert.deepEqual(turnIn(stores), { format: 1 });
    assert.ok(world.asked.length <= 1);
    mock.timers.tick(5 * MINUTE);
    await world.turn();
    const [{ state }] = (await world.standing(session)).photos;
    assert.ok(state === "waiting" || (await listHeld(stores.held)).length === 1, id);
    isTidy(world);
    return isOver;
  });
});

test("when nobody can tell whose turn it is, or write it down, a turn does nothing, and the next one tries", async () => {
  for (const which of ["get", "put"]) {
    const { world, stores } = await begin();
    const seen = [];
    stores.photos.before = async (what, key) => {
      if (key !== AT.turn) seen.push(key);
      else if (what === which) throw new Error("Not now");
    };
    stores.routes.before = stores.held.before = async (_, key) => void seen.push(key);
    await world.turn();
    await world.turn();
    assert.deepEqual([seen, world.asked.length, stores.photos.files.has(AT.turn)], [[], 0, false]);
    for (const storage of Object.values(stores)) storage.before = async () => {};
    await world.turn();
    assert.equal(world.asked.length, 1);
  }
});

test("whose turn it is can be damaged: that counts as taken, and runs out too", async () => {
  for (const text of ["", "{", "null", "[]", '{"format":2}', '{"format":1,"by":null}']) {
    const { world, stores } = await begin();
    stores.photos.set(AT.turn, text);
    mock.timers.tick(LEASE);
    await world.turn();
    assert.equal(world.asked.length, 0, text);
    mock.timers.tick(1);
    await world.turn();
    assert.deepEqual([world.asked.length, turnIn(stores)], [1, { format: 1 }], text);
  }
});

test("a turn is given back also when R2 refuses that at first, and never when it is somebody else's", async () => {
  const { world, stores } = await begin();
  let refused = 0;
  const refuse = (times) => async (what, key) => {
    if (what === "put" && key === AT.turn && turnIn(stores)?.by && refused++ < times) throw new Error("Too many writes of the same file");
  };
  await world.turn();
  stores.photos.before = refuse(2);
  await world.turn();
  assert.deepEqual([refused, turnIn(stores)], [3, { format: 1 }]);
  // That can't be, as nothing runs for so long. But should it, then it stays as it is.
  world.says = () => {
    stores.photos.set(AT.turn, '{"format":1,"by":"somebody else"}');
    return SAYS.person();
  };
  stores.photos.before = async () => {};
  await world.send(world.photo(), await world.signIn("another"));
  await world.turn();
  assert.equal(turnIn(stores).by, "somebody else");
});

test("while a turn that was cut off keeps the others away, whatever takes a photo away works at once", async () => {
  const world = pretend();
  const { stores } = world;
  const [session, other] = [await world.signIn(), await world.signIn("another")];
  const [id, more] = [0, 1].map(() => add(stores, { approved: true, account: session.split(".")[0] }));
  const theirs = add(stores, { approved: true, account: other.split(".")[0] });
  await world.turn();
  assert.equal(world.listed().length, 3);
  stores.photos.set(AT.turn, '{"format":1,"by":"cut off"}');
  const shown = async () => [(await world.list()).photos.map((one) => one.id).sort(), (await Promise.all([id, more, theirs].map((one) => world.ask("GET", `photos/picture/${one}`)))).map(({ status }) => status)];
  await world.report(id, "private");
  assert.deepEqual(await shown(), [[more, theirs].sort(), [404, 200, 200]]);
  await world.takeBack(more, session);
  assert.deepEqual([await shown(), world.about(more)], [[[theirs], [404, 404, 200]], []]);
  assert.equal((await world.remove("another")).status, 200);
  assert.deepEqual([await shown(), world.about(theirs)], [[[], [404, 404, 404]], []]);
  assert.equal(turnIn(stores).by, "cut off");
});

test("two turns at once never have the same photo looked at twice", async () => {
  await everywhere(async () => {
    const all = await begin();
    const more = [all.world.photo(), all.world.photo()];
    for (const photo of more) await all.world.send(photo, all.session);
    return all;
  }, async ({ world, stores }, at) => {
    const { isOver } = await atStep(world, at, () => world.turn(), () => world.turn());
    assert.equal(new Set(world.asked.map(({ sha256 }) => sha256)).size, 3);
    assert.equal(world.asked.length, 3);
    assert.equal((await overview(stores)).waiting.length, 3);
    isTidy(world);
    return isOver;
  });
  // Really at the same time.
  const { world } = await begin();
  await Promise.all([world.turn(), world.turn(), world.turn()]);
  assert.equal(world.asked.length, 1);
  await world.approve();
  await Promise.all([world.turn(), world.turn()]);
  assert.equal(world.listed().length, 1);
  isTidy(world);
});

test("a photo that is taken back while the check looks is gone, unless it has to be held", async () => {
  for (const outcome of ["person", "refused", "held", "waits"]) {
    for (const way of ["takeBack", "remove"]) {
      const { world, stores, session, id, photo } = await begin();
      world.says = async () => {
        assert.equal((await (way === "remove" ? world.remove() : world.takeBack(id, session))).status, way === "remove" ? 200 : 204);
        return SAYS[outcome]();
      };
      await world.turn();
      mock.timers.tick(HOUR);
      await world.turn();
      assert.deepEqual([world.about(id), world.listed()], [[], []], outcome);
      const held = await listHeld(stores.held);
      assert.equal(held.length, outcome === "held" ? 1 : 0);
      if (held.length) assert.deepEqual(await lookAtHeld(stores.held, held[0].name, "came"), cameOf(photo));
      isTidy(world);
    }
  }
  // And nobody gets to see one that was taken back before, or whose account is blocked, also when the rest of that was cut off.
  const { world, stores, id, account } = await begin();
  stores.photos.set(AT.going(id), '{"format":1}', { customMetadata: { account } });
  stores.photos.before = async (what) => {
    if (what === "delete") throw new Error("Not now");
  };
  await world.turn();
  assert.equal(world.asked.length, 0);
});

test("one that waits is looked at again with what the check has said, and isn't drawn a second time", async () => {
  const { world, id } = await begin();
  const drawn = drawing();
  const again = { name: shaOf(drawn), misses: 1 };
  world.says = () => ({ outcome: "waits", why: "model", photo: drawn, again });
  await world.turn();
  await world.turn();
  assert.equal(world.asked.length, 2);
  assert.deepEqual(world.asked[1], { sha256: shaOf(drawn), again });
  // Whatever isn't an answer changes nothing of that, and the photo is never shown to anybody.
  const no = [
    () => undefined, () => null, () => ({}), () => "person", () => ({ outcome: "person" }), () => ({ outcome: "fine", photo: drawing() }), () => ({ outcome: "person", reasons: [] }), () => ({ outcome: "person", reasons: ["nonsense"], photo: drawing() }),
    () => ({ outcome: "person", photo: drawing() }), () => ({ outcome: "person", reasons: [], photo: new Uint8Array(20) }), () => ({ outcome: "great", photo: drawing() }),
  ];
  for (const say of no) {
    world.says = say;
    const before = world.asked.length;
    await world.turn();
    assert.equal(world.asked.length, before + 1);
    assert.deepEqual(world.asked.at(-1), { sha256: shaOf(drawn), again });
    assert.deepEqual([saved(world, AT.check(id)).outcome, world.listed(), world.photosIn("received")], ["waits", [], [id]]);
  }
  world.says = SAYS.person;
  world.approves = true;
  await world.turn();
  await world.turn();
  assert.deepEqual(world.listed(), [id]);
});

test("the real check fits: what it says is taken as it is, and it gets back what it needs for the next try", async () => {
  const fine = { ...Object.fromEntries(REASONS.map((reason) => [reason, "no"])), trail: "yes" };
  let redrawn = 0;
  const real = (answers) => (picture, again) =>
    check(picture, {
      model: { most: 1, ask: async () => answers.shift() }, env: {}, again,
      redraw: async () => ((redrawn += 1), drawing()), spending: { reserve: async () => "2027-02", settle: async () => {} },
    });
  const none = { why: "model", cost: 0 };
  for (const [says, turns, redraws, state, held] of [
    [real([{ form: fine, cost: 1 }]), 1, 1, "waiting"],
    [real([{ form: { ...fine, plate: "yes" }, cost: 1 }]), 1, 1, "refused"],
    [real([none, none, none, none, none]), 5, 1, "waiting"],
    [real([none, none, none, { form: fine, cost: 1 }]), 4, 1, "waiting"],
    [real([{ why: "refused", cost: 0 }]), 1, 1, "refused", { refused: true }],
    [real([none, { form: { ...fine, child: "unsure", sexual: "unsure" }, cost: 1 }]), 2, 1, "refused", { child: "unsure", sexual: "unsure" }],
  ]) {
    redrawn = 0;
    const { world, stores, session } = await begin({ says });
    for (let turn = 0; turn < turns; turn += 1) await world.turn();
    assert.deepEqual([(await world.standing(session)).photos[0].state, redrawn], [state, redraws]);
    const rows = await listHeld(stores.held);
    assert.deepEqual(rows.map(({ because, pictures }) => [because, pictures]), held ? [[held, ["came", "drawn"]]] : []);
  }
});

test("when the call of the check fails, nobody knows what it would have said: it isn't asked again, and the turn ends", async () => {
  const { world, stores, session, id } = await begin();
  for (let index = 0; index < 9; index += 1) await world.send(world.photo(), session);
  world.says = () => {
    throw new Error("The connection was lost");
  };
  await world.turn();
  const asked = world.asked.length;
  assert.ok(asked <= 3, String(asked));
  world.says = SAYS.person;
  for (let turns = 0; turns < 3; turns += 1) {
    mock.timers.tick(6 * MINUTE);
    await world.turn();
  }
  assert.equal(world.asked.length, 10);
  assert.equal(new Set(world.asked.map(({ sha256 }) => sha256)).size, 10);
  const held = await listHeld(stores.held);
  assert.deepEqual(held.map(({ because, pictures }) => [because, pictures]), Array(asked).fill([{ unanswered: true }, ["came"]]));
  assert.equal((await overview(stores)).waiting.length, 10 - asked);
  assert.ok(id);
  isTidy(world);
  // Without a check nothing is begun.
  const other = await begin();
  other.env.CHECK = undefined;
  await other.world.turn();
  assert.deepEqual(other.world.about(other.id).map((key) => key.split("/")[1]).toSorted(), ["checks", "photos", "received"]);
});

test("a check that never answers is given up, and isn't asked again", async () => {
  const { world, stores, id } = await begin();
  world.says = () => new Promise(() => {});
  mock.timers.reset();
  mock.timers.enable({ apis: ["Date", "setTimeout"], now: START });
  try {
    let isDone = false;
    const turn = world.turn().then(() => (isDone = true));
    await until(() => world.asked.length);
    for (let rounds = 0; rounds < 50; rounds += 1) await new Promise((done) => setImmediate(done));
    assert.deepEqual([world.asked.length, isDone], [1, false]);
    mock.timers.tick(120_000);
    await turn;
    assert.equal(saved(world, AT.check(id)).outcome, "waits");
    mock.timers.tick(11 * MINUTE);
    await world.turn();
    assert.deepEqual([world.asked.length, (await listHeld(stores.held)).map(({ because }) => because), world.about(id)], [1, [{ unanswered: true }], []]);
  } finally {
    mock.timers.reset();
    mock.timers.enable({ apis: ["Date"], now: START });
  }
});

test("a turn asks for 20 at most, those that wait the longest first, and stops when no other would fare better", async () => {
  const world = pretend({ says: () => ({ outcome: "waits", why: "model" }) });
  const ids = [];
  for (let index = 0; index < 25; index += 1) {
    ids.push(add(world.stores, { outcome: null }));
    mock.timers.tick(1000);
  }
  const shaAt = (id) => shaOf(world.stores.photos.files.get(AT.received(id)).saved);
  await world.turn();
  assert.deepEqual(new Set(world.asked.map(({ sha256 }) => sha256)), new Set(ids.slice(0, 20).map(shaAt)));
  mock.timers.tick(5 * MINUTE);
  world.asked.length = 0;
  // In which order they are begun: three at once can get to the check in any.
  const begun = new Set();
  world.stores.photos.before = async (what, key) => {
    if (what === "get" && String(key).startsWith("v1/photos/")) begun.add(key);
  };
  await world.turn();
  world.stores.photos.before = async () => {};
  assert.deepEqual(new Set([...begun].slice(0, 5)), new Set(ids.slice(20).map(AT.photo)));
  assert.ok(ids.slice(20).every((id) => world.asked.some(({ sha256 }) => sha256 === shaAt(id))));
  for (const [why, most] of [["off", 3], ["limit", 3], ["closed", 3], ["redraw", 20], ["form", 20]]) {
    world.asked.length = 0;
    world.says = () => ({ outcome: "waits", why });
    mock.timers.tick(5 * MINUTE);
    await world.turn();
    assert.ok(most === 20 ? world.asked.length === 20 : world.asked.length <= most, `${why}: ${world.asked.length}`);
  }
  // None is begun when a turn has taken long.
  world.asked.length = 0;
  world.says = () => (mock.timers.tick(100_000), { outcome: "waits", why: "model" });
  await world.turn();
  assert.ok(world.asked.length <= 4, String(world.asked.length));
});

test("one that never gets an outcome goes after 30 days, and one without its picture at once", async () => {
  const { world, session, id } = await begin({ says: SAYS.waits });
  for (const [days, state] of [[29, "waiting"], [0.99, "waiting"], [0.02, "refused"]]) {
    mock.timers.tick(days * DAY);
    await world.turn();
    assert.deepEqual((await world.standing(session)).photos, [{ id, state, ...(state === "refused" && { reason: "other" }) }]);
  }
  assert.deepEqual(world.about(id), []);
  // One that a person has to look at waits for as long as it takes.
  const [person, lost] = [await begin(), await begin({ says: SAYS.waits })];
  await person.world.turn();
  mock.timers.tick(90 * DAY);
  await person.world.turn();
  assert.deepEqual((await overview(person.stores)).waiting, [person.id]);
  lost.stores.photos.files.delete(AT.received(lost.id));
  await lost.world.turn();
  assert.deepEqual([(await lost.world.standing(lost.session)).photos[0].reason, lost.world.about(lost.id)], ["other", []]);
});

test("nothing comes in while a held photo waits too long, and what takes away goes on", async () => {
  const { world, stores, session, id } = await begin({ says: SAYS.held });
  const fine = world.photo();
  await world.turn();
  world.says = SAYS.person;
  world.approves = true;
  await world.send(fine, session);
  await world.turn();
  await world.turn();
  assert.deepEqual(world.listed(), [fine.id]);
  const [{ name }] = await listHeld(stores.held);
  assert.ok(name.startsWith(id));
  mock.timers.tick(71.9 * HOUR);
  const waiting = world.photo();
  assert.equal((await world.send(waiting, session)).status, 201);
  mock.timers.tick(0.2 * HOUR);
  const asked = world.asked.length;
  const no = await world.send(world.photo(), session);
  assert.deepEqual([no.status, no.error], [503, undefined]);
  await world.turn();
  assert.equal(world.asked.length, asked);
  // What is there stays, and goes when somebody wants that.
  assert.deepEqual((await world.list()).photos.map((photo) => photo.id), [fine.id]);
  assert.equal((await world.ask("GET", `photos/picture/${fine.id}`)).status, 200);
  assert.equal((await world.report(fine.id, "person")).status, 204);
  assert.deepEqual(world.listed(), []);
  assert.equal((await world.takeBack(fine.id, session)).status, 204);
  assert.deepEqual(world.about(fine.id), []);
  // Settled, and it all goes on by itself.
  await lookAtHeld(stores.held, name, "drawn");
  assert.equal((await world.send(world.photo(), session)).status, 503);
  await clearHeld(stores.held, name);
  await world.turn();
  assert.equal(world.asked.length, asked + 1);
  assert.equal((await world.send(world.photo(), session)).status, 201);

  // The same when nobody can tell.
  for (const broken of [undefined, { list: async () => assert.fail("Not there") }]) {
    const all = await begin();
    all.env.HELD = broken;
    assert.equal((await all.world.send(all.world.photo(), all.session)).status, 503);
    await all.world.turn();
    assert.equal(all.world.asked.length, 0);
    assert.equal((await all.world.takeBack(all.id, all.session)).status, 204);
    assert.deepEqual(all.world.about(all.id), []);
  }
});

test("a report to the CyberTipline blocks the account, and its photos go", async () => {
  const { world, stores, session, account } = await begin({ says: SAYS.held });
  await world.turn();
  world.says = SAYS.person;
  const other = world.photo();
  await world.send(other, session);
  await world.turn();
  const [{ name }] = await listHeld(stores.held);
  await reportHeld({ photos: stores.photos, routes: stores.routes, held: stores.held }, name, "123456");
  await world.turn();
  assert.deepEqual([world.photosIn("photos"), (await world.standing(session)).blocked], [[], true]);
  assert.ok(stores.held.files.has(`v1/${name}/others/pictures/${other.id}.jpg`));
  assert.equal(JSON.parse(Buffer.from(stores.held.files.get(`v1/${name}/others/account.json`).saved)).photos[other.id], null);
  assert.ok(stores.routes.files.has(ROUTES.blocked(account)));
  // Also when the person deletes their account then. What is held stays.
  const files = new Map(stores.held.files);
  assert.equal((await world.remove()).status, 200);
  mock.timers.tick(HOUR);
  await world.turn();
  assert.deepEqual(stores.held.files, files);
});

test("the list is only written when something changed, and its number always grows", async () => {
  const { world, stores, session, id } = await begin();
  await world.turn();
  const list = () => stores.photos.files.get(AT.list);
  const numbers = [(await world.list()).number];
  const before = list().version;
  await world.turn();
  await world.turn();
  assert.equal(list().version, before);
  // Whatever the clock says.
  mock.timers.setTime(START - 400 * DAY);
  await approve(stores, await readPhoto(stores, id));
  await world.turn();
  const said = await world.list();
  numbers.push(said.number);
  const check = saved(world, AT.check(id));
  const { trail, at, month } = saved(world, AT.photo(id));
  assert.deepEqual(said, { format: 1, mark: said.mark, number: said.number, photos: [{ id, trail, at, month, sha256: check.sha256, bytes: check.bytes, width: check.width, height: check.height }] });
  await world.report(id, "place");
  numbers.push((await world.list()).number);
  await world.takeBack(id, session);
  numbers.push((await world.list()).number);
  assert.deepEqual(numbers, [...new Set(numbers)].sort((a, b) => a - b));
  assert.ok(list().saved.startsWith('{"format":1,"mark":"'));
});

test("the newest month comes first, and a list isn't given out before all are on it", async () => {
  const world = pretend();
  const months = ["2026-12", "2025-07", "2027-01", "2026-02"];
  const ids = Array.from({ length: 230 }, (_, index) => add(world.stores, { approved: true, month: months[index % 4], account: (index % 7).toString().repeat(64) }));
  // A new storage, and phones that had another list before.
  const statuses = [(await world.ask("GET", "photos")).status];
  for (let turns = 0; turns < 3; turns += 1) {
    await world.turn();
    statuses.push((await world.ask("GET", "photos")).status);
  }
  assert.deepEqual(statuses, [503, 503, 503, 200]);
  const { photos } = await world.list();
  assert.deepEqual(new Set(photos.map(({ id }) => id)), new Set(ids));
  assert.deepEqual(photos, photos.toSorted((a, b) => (a.month === b.month ? (a.id < b.id ? -1 : 1) : a.month > b.month ? -1 : 1)));
  // More than a turn can add come bit by bit, and those that are there stay.
  for (let index = 0; index < 120; index += 1) add(world.stores, { approved: true, account: "8".repeat(64) });
  await world.turn();
  assert.equal((await world.list()).photos.length, 330);
  await world.turn();
  assert.equal((await world.list()).photos.length, 350);
});

test("damaged files are left out, counted and never written over, and keep nobody else from anything", async () => {
  const damages = [
    ["photos", AT.photo, 1], ["checks", AT.check, 1], ["approved", AT.approved, 1], ["pictures", AT.picture, 1],
    // Then it is as if nobody had looked at the reports, and it is hidden.
    ["kept", AT.kept, 1],
  ];
  for (const text of ["", "{", "null", "[]", '{"format":2}', '{"format":1}']) {
    for (const [what, where, count] of damages) {
      for (const metadata of [true, false]) {
        const world = pretend();
        const [bad, good] = [add(world.stores, { approved: true, account: "c".repeat(64) }), add(world.stores, { approved: true })];
        if (what === "kept") report(world.stores, bad, "person");
        const before = world.stores.photos.files.get(where(bad));
        world.stores.photos.set(where(bad), text, { customMetadata: metadata ? before?.customMetadata : undefined });
        await world.turn();
        await world.turn();
        const name = `${what} ${JSON.stringify(text)} ${metadata}`;
        assert.deepEqual(world.listed(), [good], name);
        assert.equal(world.stores.photos.files.get(where(bad)).saved, text, name);
        assert.equal(world.state().unreadable, String(count), name);
        assert.equal((await overview(world.stores)).unreadable, count, name);
      }
    }
  }
  // An account that can't be read: what is on the list stays, nothing new comes, and nobody writes over it.
  for (const text of ["{", "[]", '{"format":1,"sessions":[],"routes":{},"gone":[],"photos":[]}', '{"format":1,"sessions":[],"routes":{},"gone":[],"photos":{},"gonePhotos":7}']) {
    const world = pretend();
    const [bad, good] = [add(world.stores, { approved: true, account: "c".repeat(64) }), add(world.stores, { approved: true })];
    await world.turn();
    assert.equal(world.listed().length, 2);
    const next = add(world.stores, { approved: true, account: "c".repeat(64) });
    world.stores.routes.set(ROUTES.account("c".repeat(64)), text);
    await world.turn();
    assert.deepEqual([new Set(world.listed()), world.state().unreadable], [new Set([bad, good]), "1"]);
    assert.ok(world.stores.photos.files.has(AT.photo(next)));
    // And it can still be reported, and refused.
    await world.report(bad, "person");
    assert.deepEqual(world.listed(), [good]);
    world.stores.photos.set(AT.refused(next), '{"format":1,"reason":"place"}');
    await world.turn();
    assert.ok(!world.stores.photos.files.has(AT.photo(next)));
    assert.equal(world.stores.routes.files.get(ROUTES.account("c".repeat(64))).saved, text);
  }
});

test("only what the account lists, the person saw and nobody took back gets onto the list", async () => {
  const world = pretend();
  const { stores } = world;
  const [fine, unlisted, other, unknown] = [add(stores, { approved: true }), add(stores, { approved: true }), add(stores), add(stores, { approved: true, account: "d".repeat(64) })];
  setOwn(stores, ({ photos }) => ({ photos: Object.fromEntries(Object.entries(photos).filter(([id]) => id !== unlisted)) }));
  stores.photos.set(AT.approved(other), JSON.stringify({ format: 1, sha256: "0".repeat(64) }));
  stores.routes.files.delete(ROUTES.account("d".repeat(64)));
  await world.turn();
  await world.turn();
  assert.deepEqual(world.listed(), [fine]);
  assert.deepEqual([world.about(unlisted), world.about(unknown)], [[], []]);
  assert.deepEqual((await overview(stores)).waiting, [other]);
  // What is left over of none: a picture from a sending that was cut off goes after an hour, and not before.
  stores.photos.set(AT.received("5".repeat(32)), drawing(), { age: 59 * MINUTE });
  for (const key of [AT.approved("6".repeat(32)), AT.report("6".repeat(32), "child"), AT.check("6".repeat(32)), AT.picture("6".repeat(32))]) stores.photos.set(key, "{}");
  await world.turn();
  assert.deepEqual([world.about("5".repeat(32)).length, world.about("6".repeat(32)).length], [1, 0]);
  mock.timers.tick(2 * MINUTE);
  await world.turn();
  assert.equal(world.about("5".repeat(32)).length, 0);
});

test("while it is closed nothing comes in and nobody gets a photo, and everything that takes away goes on", async () => {
  await everywhere(async () => {
    const all = await begin({ approves: true });
    const reviewed = all.world.photo();
    await all.world.turn();
    await all.world.turn();
    all.world.approves = false;
    await all.world.send(reviewed, all.session);
    await all.world.turn();
    await all.world.send(all.world.photo(), all.session);
    assert.deepEqual(all.world.listed(), [all.id]);
    return { ...all, number: (await all.world.list()).number, reviewed: reviewed.id };
  }, async ({ world, stores, env, session, id, number, reviewed }, at) => {
    env.PHOTOS = "closed";
    const asked = world.asked.length;
    // The list and the timer both may be cut off.
    const { isOver } = await cutOff(world, at, async () => (at % 2 ? world.list() : world.turn()));
    // The turn that was cut off has to run out before there is another one.
    mock.timers.tick(20 * MINUTE);
    const list = await world.list();
    assert.deepEqual([list.photos, list.number > number], [[], true]);
    assert.equal((await world.ask("GET", `photos/picture/${id}`)).status, 404);
    assert.equal((await world.send(world.photo(), session)).status, 503);
    await decline(stores, reviewed, "place");
    await world.turn();
    assert.equal(world.asked.length, asked);
    const { photos } = await world.standing(session);
    assert.deepEqual(photos.map(({ state }) => state).sort(), ["published", "refused", "waiting"]);
    assert.deepEqual(world.about(reviewed), []);
    assert.equal((await world.report(id, "person")).status, 204);
    assert.deepEqual((await overview(stores)).reported, [{ id, reasons: ["person"] }]);
    assert.deepEqual((await world.list()).photos, []);

    // Open again: nobody gets the empty list once it isn't the right one.
    const other = world.photo();
    env.PHOTOS = "on";
    assert.equal((await world.ask("GET", "photos")).status, 503);
    world.says = SAYS.person;
    world.approves = true;
    assert.equal((await world.send(other, session)).status, 201);
    await world.turn();
    await world.turn();
    const again = await world.list();
    assert.ok(again.number > list.number);
    assert.ok(again.photos.some((photo) => photo.id === other.id) && !again.photos.some((photo) => photo.id === id));
    env.PHOTOS = "closed";
    assert.equal((await world.takeBack(id, session)).status, 204);
    assert.deepEqual(world.about(id), []);
    assert.equal((await world.remove()).status, 200);
    mock.timers.tick(HOUR);
    await world.turn();
    assert.deepEqual(world.photosIn("photos"), []);
    isTidy(world);
    return isOver;
  });
});

test("switched off it is as if there were none, and nothing of photos is read", async () => {
  for (const word of ["off", "", "On", "true", undefined]) {
    const { world, env, session, id, stores } = await begin();
    env.PHOTOS = word;
    for (const storage of [stores.photos, stores.held]) storage.before = async () => assert.fail("Nobody may look");
    for (const [method, path, body] of [["GET", "photos"], ["POST", "photos", world.photo()], ["GET", `photos/picture/${id}`], ["POST", "photos/take-back", { id }], ["POST", "photos/report", { id, reason: "child" }], ["PUT", "photos"]]) {
      const said = await world.ask(method, path, body, session);
      const unknown = await world.ask(method, "nothing", body, session);
      assert.deepEqual([said.status, [...said.bytes], [...said.headers]], [404, [], [...unknown.headers]]);
    }
    assert.deepEqual(await world.standing(session), { format: 1, blocked: false, routes: [] });
    await world.turn();
    assert.equal(world.asked.length, 0);
    assert.equal((await world.remove()).status, 200);
  }
});

test("accounts from before there were photos go on working, with the switch on and off and on", async () => {
  const world = pretend({ word: "off" });
  const session = await world.signIn();
  const account = session.split(".")[0];
  assert.deepEqual(Object.keys(world.own(session)).sort(), ["format", "gone", "routes", "sessions"]);
  world.env.PHOTOS = "on";
  assert.deepEqual(await world.standing(session), { format: 1, blocked: false, routes: [], photos: [] });
  const photo = world.photo();
  assert.equal((await world.send(photo, session)).status, 201);
  await world.turn();
  world.env.PHOTOS = "off";
  // Somebody signs in on another phone meanwhile, and that loses nothing.
  const second = (await world.ask("POST", "account/sign-in", proof())).body.session;
  assert.deepEqual(world.own(second).photos, { [photo.id]: null });
  assert.deepEqual(await world.standing(second), { format: 1, blocked: false, routes: [] });
  world.env.PHOTOS = "on";
  assert.deepEqual((await world.standing(second)).photos, [{ id: photo.id, state: "waiting" }]);
  // And one that never had a photo can take one back, be blocked and be deleted.
  world.stores.routes.set(ROUTES.account(account), JSON.stringify({ format: 1, sessions: world.own(session).sessions, routes: {}, gone: [] }));
  assert.equal((await world.takeBack("f".repeat(32), second)).status, 204);
  await world.turn();
  assert.equal((await world.remove()).status, 200);
  mock.timers.tick(HOUR);
  await world.turn();
  isTidy(world);
  assert.deepEqual(world.photosIn("photos"), []);
});

test("an account has at most 100 photos, and 30 that wait", async () => {
  const { world, session, account, stores } = await begin();
  const ids = (count) => Array.from({ length: count }, (_, index) => (index + 1).toString(16).padStart(32, "0"));
  const fill = (waiting, decided) => setOwn(stores, () => ({ photos: Object.fromEntries([...ids(waiting).map((id) => [id, null]), ...ids(waiting + decided).slice(waiting).map((id, index) => [id, index % 2 ? PUBLISHED : "place"])]) }), account);
  for (const [waiting, decided, status] of [[29, 70, 201], [30, 0, 409], [0, 100, 409], [29, 71, 409], [0, 99, 201]]) {
    fill(waiting, decided);
    const said = await world.send(world.photo(), session);
    assert.deepEqual([said.status, said.error], [status, status === 409 ? "tooMany" : undefined], `${waiting}, ${decided}`);
  }
  // One that is there already is no other one.
  fill(0, 0);
  const photo = world.photo();
  assert.equal((await world.send(photo, session)).status, 201);
  const mine = world.own(session).photos;
  setOwn(stores, () => ({ photos: { ...mine, ...Object.fromEntries(ids(99).map((id) => [id, "place"])) } }), account);
  assert.equal((await world.send(photo, session)).status, 200);
  await world.takeBack(ids(1)[0], session);
  assert.equal((await world.send(world.photo(), session)).status, 201);
});
