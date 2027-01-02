// Sending a photo, taking it back, reporting it and deleting an account, with something in between or cut off at every single step: `pnpm test`.
import assert from "node:assert/strict";
import { after, before, mock, test } from "node:test";
import { clearHeld, handOver, listHeld } from "../photos/held.js";
import { AT } from "../photos/photo.js";
import { approve, decline, keep, readPhoto, takeDown } from "../photos/review.js";
import { block, unblock } from "../routes/review.js";
import { atStep, cutOff, everywhere, HOUR, isTidy, onlyApple, pretend, proof, SAYS } from "./photos-pretend.js";
import { shaOf } from "./photos-storage.js";

const { fetch } = globalThis;
before(() => {
  onlyApple();
  mock.timers.enable({ apis: ["Date"], now: Date.parse("2027-02-03T10:00:00Z") });
});
after(() => {
  globalThis.fetch = fetch;
  mock.timers.reset();
});
/** So long that nothing that was cut off belongs to anybody any more, and then the timer twice. */
async function settle(world, wait = 2 * HOUR) {
  mock.timers.tick(wait);
  await world.turn();
  mock.timers.tick(HOUR);
  await world.turn();
}
const accountOf = (session) => session.split(".")[0];

/** Somebody with a photo that is new, one that waits for a person, and one that is on the list. */
async function begin(more) {
  const world = pretend(more);
  const session = await world.signIn();
  const [published, waiting] = [world.photo(), world.photo()];
  for (const photo of [published, waiting]) assert.equal((await world.send(photo, session)).status, 201);
  await world.turn();
  await approve(world.stores, await readPhoto(world.stores, published.id));
  await world.turn();
  assert.deepEqual(world.listed(), [published.id]);
  const fresh = world.photo();
  assert.equal((await world.send(fresh, session)).status, 201);
  return { ...world, world, session, account: accountOf(session), published: published.id, waiting: waiting.id, fresh: fresh.id };
}
const KINDS = ["published", "waiting", "fresh"];

test("sending can be cut off anywhere: done again it is there once, and else nothing is left", async () => {
  for (const again of [true, false]) {
    const steps = await everywhere(() => begin(), async ({ world, session }, at) => {
      const photo = world.photo();
      const { result, isOver } = await cutOff(world, at, () => world.send(photo, session));
      assert.ok([201, 503].includes(result.status), String(result.status));
      if (again) assert.ok([200, 201].includes((await world.send(photo, session)).status));
      // Where the photo came but the answer didn't, it is there all the same.
      const isThere = world.stores.photos.files.has(AT.photo(photo.id));
      if (again) assert.ok(isThere);
      await settle(world);
      assert.equal(world.photosIn("photos").includes(photo.id), isThere);
      // What never came is listed by the account alone, and the app may send it again.
      if (!isThere) {
        assert.deepEqual(world.about(photo.id), []);
        // Where its picture was left over, that has just been taken away, and for a while nothing can come under the ID.
        const { status } = await world.send(photo, session);
        if (status === 503) {
          await settle(world);
          assert.equal((await world.send(photo, session)).status, 201);
        } else assert.equal(status, 201);
        await settle(world);
      }
      isTidy(world);
      return isOver;
    });
    assert.ok(steps > 8);
  }
});

test("taking back while it is being sent: it never stays", async () => {
  for (const which of ["takeBack", "remove", "block"]) {
    await everywhere(() => begin(), async ({ world, session, account }, at) => {
      const photo = world.photo();
      let said;
      const { result, isOver } = await atStep(world, at, () => world.send(photo, session), async () => {
        said = which === "takeBack" ? (await world.takeBack(photo.id, session)).status : which === "remove" ? (await world.remove()).status : void (await block(world.stores.routes, account));
      });
      if (isOver) return true;
      if (which === "takeBack") {
        assert.equal(said, 204);
        // Before anybody knew of it, there was nothing to take back.
        assert.ok([201, 410, 503].includes(result.status), String(result.status));
        if (result.status === 410) assert.ok(!world.stores.photos.files.has(AT.photo(photo.id)));
      } else if (which === "remove") {
        // The deletion says when it didn't work, and then the app tries again.
        if (said !== 200) assert.equal((await world.remove()).status, 200);
      }
      await settle(world);
      if (which !== "takeBack" || result.status !== 201) {
        assert.ok(!world.photosIn("photos").includes(photo.id));
        assert.ok(!world.listed().includes(photo.id));
      }
      if (which !== "takeBack") assert.deepEqual(world.photosIn("photos"), []);
      isTidy(world);
      return false;
    });
  }
});

test("two send the same ID at once: one of them has it, and the other leaves nothing", async () => {
  for (const isSameAccount of [true, false]) {
    await everywhere(() => begin(), async ({ world, session }, at) => {
      const other = isSameAccount ? session : await world.signIn("another");
      const photo = world.photo();
      const second = { ...world.photo(), id: photo.id };
      let two;
      const { result: one, isOver } = await atStep(world, at, () => world.send(photo, session), async () => (two = await world.send(second, other)));
      if (isOver) return true;
      const statuses = [one.status, two.status];
      assert.ok(statuses.includes(201) && !statuses.every((status) => status === 201), statuses.join());
      await settle(world);
      const winner = one.status === 201 ? [photo, session] : [second, other];
      const stored = JSON.parse(world.stores.photos.files.get(AT.photo(photo.id)).saved);
      assert.equal(stored.account, accountOf(winner[1]));
      // And the check saw the picture of just that one.
      const sha256 = shaOf(Buffer.from(winner[0].picture, "base64"));
      assert.equal(stored.sha256, sha256);
      assert.ok(world.asked.some((each) => each.sha256 === sha256));
      assert.equal((await readPhoto(world.stores, photo.id)).state, "waiting");
      isTidy(world);
      return false;
    });
  }
});

test("taking back is finished by the timer wherever it is cut off, and off the list for good", async () => {
  for (const kind of KINDS) {
    await everywhere(() => begin(), async (all, at) => {
      const { world, session } = all;
      const id = all[kind];
      const number = (await world.list()).number;
      const { result, isOver } = await cutOff(world, at, () => world.takeBack(id, session));
      assert.ok([204, 503].includes(result.status));
      const isMarked = result.status === 204 || world.about(id).includes(AT.going(id)) || !world.photosIn("photos").includes(id);
      if (result.status === 204) {
        assert.ok(!world.listed().includes(id));
        assert.ok((await world.list()).number > number);
        assert.equal((await world.ask("GET", `photos/picture/${id}`)).status, 404);
      }
      await settle(world);
      if (isMarked) {
        assert.deepEqual([world.about(id), world.listed().includes(id)], [[], false]);
        assert.equal((await world.send({ ...world.photo(), id }, session)).status, 410);
      } else assert.equal((await world.takeBack(id, session)).status, 204);
      isTidy(world);
      assert.equal(world.photosIn("photos").length, 2);
      return isOver;
    });
  }
});

test("taking back, reporting, blocking and deleting come between any two steps of the timer, and hold", async () => {
  const acts = {
    takeBack: ({ world, session }, id) => world.takeBack(id, session),
    report: ({ world }, id) => world.report(id),
    remove: ({ world }) => world.remove(),
    block: ({ stores, account }) => block(stores.routes, account),
  };
  for (const [name, act] of Object.entries(acts)) {
    for (const kind of name === "report" ? ["published"] : name === "takeBack" ? ["next", "fresh", "published"] : ["next"]) {
      await everywhere(async () => {
        const all = await begin();
        // One that comes onto the list in this turn.
        await approve(all.stores, await readPhoto(all.stores, all.waiting));
        return { ...all, next: all.waiting };
      }, async (all, at) => {
        const { world } = all;
        const id = all[kind];
        const { isOver } = await atStep(world, at, () => world.turn(), () => act(all, id));
        if (isOver) return true;
        // At once, and not only with the next turn. Blocking is what the timer does.
        if (name !== "block") assert.ok(!world.listed().includes(id), "on the list");
        await settle(world);
        assert.ok(!world.listed().includes(id), "on the list later");
        if (name !== "report") assert.deepEqual(world.about(id), []);
        if (["remove", "block"].includes(name)) assert.deepEqual([world.listed(), world.photosIn("photos")], [[], []]);
        isTidy(world);
        return false;
      });
    }
  }
});

test("deleting an account takes all its photos along, wherever it is cut off", async () => {
  const ready = async () => {
    const all = await begin();
    const { world, stores, session } = all;
    // Others: reported, refused but not yet carried out, and one that has to be held but couldn't be put away.
    const [reported, refused, held] = [world.photo(), world.photo(), world.photo()];
    for (const photo of [reported, refused]) await world.send(photo, session);
    await world.turn();
    await approve(stores, await readPhoto(stores, reported.id));
    await world.turn();
    await world.report(reported.id);
    await decline(stores, refused.id, "place");
    await world.send(held, session);
    world.says = SAYS.held;
    world.env.CHECK.check = async () => SAYS.held();
    stores.held.before = async (what) => {
      if (what === "put") throw new Error("Not now");
    };
    await world.turn();
    stores.held.before = async () => {};
    const other = await world.signIn("another");
    const theirs = world.photo();
    assert.equal((await world.send(theirs, other)).status, 201);
    return { ...all, held: held.id, theirs: theirs.id, other };
  };
  await everywhere(ready, async ({ world, held, theirs, account }, at) => {
    const isPending = () => world.stores.photos.files.get(AT.check(held))?.customMetadata.outcome === "held" || [...world.stores.held.files.keys()].some((key) => key.includes(held));
    assert.ok(isPending());
    const { result, isOver } = await cutOff(world, at, () => world.remove());
    assert.ok([200, 503].includes(result.status));
    const isBegun = result.status === 200 || world.stores.routes.files.get(`v1/accounts/${account}.json`)?.customMetadata?.deleting;
    world.env.CHECK.check = async () => SAYS.person();
    await settle(world);
    if (!isBegun) {
      const again = await world.remove();
      assert.equal(again.status, 200);
      await settle(world);
    }
    assert.deepEqual(world.photosIn("photos"), [theirs]);
    assert.equal(world.stores.routes.files.has(`v1/accounts/${account}.json`), false);
    // It is kept all the same, as the law may ask for it.
    const kept = [...world.stores.held.files.keys()].filter((key) => key.includes(held)).map((key) => key.split("/")[2]).sort();
    assert.deepEqual(kept, ["about.json", "came.jpg", "drawn.jpg"]);
    isTidy(world);
    return isOver;
  });
});

test("nothing can come into an account that is being deleted", async () => {
  await everywhere(() => begin(), async ({ world }, at) => {
    const late = world.photo();
    let sent = 0;
    const { result, isOver } = await atStep(world, at, () => world.remove(), async () => {
      const second = await world.ask("POST", "account/sign-in", proof());
      if (second.status === 200) sent = (await world.send(late, second.body.session)).status;
    });
    if (result.status === 503) assert.equal((await world.remove()).status, 200);
    await settle(world);
    isTidy(world);
    // It came first and went with the rest, or after that, into a new account.
    assert.ok(world.photosIn("photos").length <= 1);
    if (!isOver && sent === 0) assert.deepEqual(world.photosIn("photos"), []);
    return isOver;
  });
});

test("a report that is cut off is as good when it is sent again, and the timer knows of it too", async () => {
  await everywhere(() => begin(), async ({ world, published }, at) => {
    const { result, isOver } = await cutOff(world, at, () => world.report(published));
    assert.ok([204, 503].includes(result.status));
    const isNoted = world.photosIn("reports").includes(published);
    if (result.status === 204) assert.ok(isNoted && !world.listed().includes(published));
    if (at % 2) {
      await world.turn();
      assert.equal(world.listed().includes(published), !isNoted);
    }
    assert.equal((await world.report(published)).status, 204);
    assert.ok(!world.listed().includes(published));
    await settle(world);
    assert.ok(!world.listed().includes(published) && world.photosIn("photos").includes(published));
    isTidy(world);
    return isOver;
  });
});

test("a photo that a person has kept comes back, and only another report hides it again", async () => {
  const { world, stores, session, published } = await begin();
  const states = async () => (await world.standing(session)).photos.find(({ id }) => id === published).state;
  await world.report(published, "person");
  await world.report(published, "private");
  assert.deepEqual([await states(), world.listed()], ["hidden", []]);
  await world.turn();
  assert.deepEqual([await states(), world.listed()], ["hidden", []]);
  const shown = await readPhoto(stores, published);
  assert.deepEqual([shown.state, shown.reports], ["hidden", ["person", "private"]]);
  // One that comes while the person looks.
  await world.report(published, "violence");
  await assert.rejects(keep(stores, shown), (error) => error.code === "changed");
  await keep(stores, await readPhoto(stores, published));
  assert.equal(await states(), "published");
  await world.turn();
  assert.deepEqual(world.listed(), [published]);
  // The same again is nothing new, and is answered like any other.
  const { number } = await world.list();
  assert.equal((await world.report(published, "private")).status, 204);
  assert.deepEqual([world.listed(), (await world.list()).number], [[published], number]);
  await world.report(published, "copyright");
  assert.deepEqual([await states(), world.listed()], ["hidden", []]);
  await world.turn();
  await keep(stores, await readPhoto(stores, published));
  await world.turn();
  assert.deepEqual([await states(), world.listed()], ["published", [published]]);
  isTidy(world);

  // A report at any step of the person's answer: either that one is settled too by a later look, or it hides the photo.
  await everywhere(async () => {
    const all = await begin();
    await all.world.report(all.published, "person");
    return { ...all, photo: await readPhoto(all.stores, all.published) };
  }, async ({ world, stores, published, photo }, at) => {
    const { isOver } = await atStep(world, at, () => keep(stores, photo).catch((error) => assert.equal(error.code, "changed")), () => world.report(published, "hate"));
    await world.turn();
    assert.deepEqual(world.listed(), isOver ? [published] : []);
    return isOver;
  });
});

test("blocking takes all photos away, and after unblocking new ones may come", async () => {
  await everywhere(() => begin(), async ({ world, stores, session, account }, at) => {
    await block(stores.routes, account);
    assert.equal((await world.send(world.photo(), session)).error, "blocked");
    const { isOver } = await cutOff(world, at, () => world.turn());
    await settle(world);
    assert.deepEqual([world.photosIn("photos"), world.listed(), world.own(session).photos, world.asked.length], [[], [], {}, 2]);
    assert.deepEqual(await world.standing(session), { format: 1, blocked: true, routes: [], photos: [] });
    await unblock(stores.routes, account);
    const photo = world.photo();
    assert.equal((await world.send(photo, session)).status, 201);
    await settle(world);
    assert.equal((await readPhoto(stores, photo.id)).state, "waiting");
    isTidy(world);
    return isOver;
  });
  // Unblocked while the timer is at it: what was sent after that stays.
  await everywhere(async () => {
    const all = await begin();
    await block(all.stores.routes, all.account);
    return all;
  }, async ({ world, stores, session, account }, at) => {
    const photo = world.photo();
    let status;
    const { isOver } = await atStep(world, at, () => world.turn(), async () => {
      await unblock(stores.routes, account);
      ({ status } = await world.send(photo, session));
    });
    if (isOver) return true;
    assert.equal(status, 201);
    await settle(world);
    assert.ok(world.photosIn("photos").includes(photo.id));
    isTidy(world);
    return false;
  });
});

test("somebody else's photo, and one that never was", async () => {
  const { world, session, published } = await begin();
  const other = await world.signIn("another");
  assert.equal((await world.takeBack(published, other)).error, "notYours");
  assert.deepEqual(world.listed(), [published]);
  assert.equal((await world.takeBack("f".repeat(32), session)).status, 204);
  assert.deepEqual(world.about("f".repeat(32)), []);
  // It may still be on its way, and doesn't get in any more.
  assert.equal((await world.send({ ...world.photo(), id: "f".repeat(32) }, session)).error, "takenBack");
  assert.equal((await world.send({ ...world.photo(), id: "f".repeat(32) }, other)).status, 201);
});

/** Like `begin`, and then the published one is locked, in one of several ways. */
const LOCKS = {
  reported: async ({ world, published }) => {
    for (const reason of ["child", "intimate"]) await world.report(published, reason);
  },
  settled: async ({ world, stores, published }) => {
    await world.report(published, "child");
    await keep(stores, await readPhoto(stores, published));
    await world.turn();
    await world.report(published, "intimate");
    await keep(stores, await readPhoto(stores, published));
    await world.turn();
    assert.deepEqual(world.listed(), [published]);
  },
  open: async ({ world, stores, published }) => {
    const check = JSON.parse(stores.photos.files.get(AT.check(published)).saved);
    stores.photos.set(AT.check(published), JSON.stringify({ ...check, open: ["child", "trail"] }), { customMetadata: { outcome: "person" } });
    await world.report(published, "intimate");
  },
};
const BECAUSE = {
  reported: { child: "reported", sexual: "reported", reports: ["intimate", "child"] },
  settled: { child: "reported", sexual: "reported", reports: ["intimate", "child"] },
  open: { child: "unsure", sexual: "reported", reports: ["intimate"] },
};
const WAYS = {
  takeBack: ({ world, session }, id) => world.takeBack(id, session),
  remove: ({ world }) => world.remove(),
  block: ({ world, stores, account }) => block(stores.routes, account).then(() => world.turn()),
};

test("what may be evidence is put away before it is deleted, whoever wants it to go and wherever that is cut off", async () => {
  for (const [lock, make] of Object.entries(LOCKS)) {
    for (const [way, go] of Object.entries(WAYS)) {
      await everywhere(async () => {
        const all = await begin();
        await make(all);
        return { ...all, drawn: all.stores.photos.files.get(AT.picture(all.published)).saved };
      }, async (all, at) => {
        const { world, stores, published, drawn } = all;
        const { isOver } = await cutOff(world, at, () => go(all, published).catch((error) => assert.equal(error.message, "Cut off")));
        const check = async () => {
          const all = await listHeld(stores.held);
          assert.ok(stores.photos.files.has(AT.picture(published)) || all.length === 1, "lost");
          return all;
        };
        await check();
        await go(all, published).catch(() => {});
        await settle(world);
        const [row, ...others] = await check();
        assert.deepEqual([others, world.about(published), world.listed()], [[], [], []]);
        assert.deepEqual([row.because, row.looked, row.pictures, row.state], [BECAUSE[lock], null, ["drawn"], "waiting"]);
        assert.deepEqual(stores.held.files.get(`v1/${row.name}/drawn.jpg`).saved, drawn);
        isTidy(world);
        return isOver;
      });
    }
  }
});

test("what can't be put away stays, on no list, until it can", async () => {
  for (const go of Object.values(WAYS)) {
    const all = await begin();
    const { world, stores, published, account } = all;
    await LOCKS.settled(all);
    const broken = async () => {
      throw new Error("Not now");
    };
    stores.held.before = broken;
    await go(all, published);
    for (let turns = 0; turns < 3; turns += 1) {
      assert.ok(!world.listed().includes(published) && stores.photos.files.has(AT.picture(published)) && stores.photos.files.has(AT.photo(published)));
      await settle(world);
    }
    // Not even when somebody is unblocked meanwhile.
    await unblock(stores.routes, account);
    await settle(world);
    assert.ok(!world.listed().includes(published) && stores.photos.files.has(AT.picture(published)));
    stores.held.before = async () => {};
    await settle(world);
    assert.deepEqual([world.about(published), (await listHeld(stores.held)).length], [[], 1]);
    isTidy(world);
  }
});

test("one that was handed over and settled doesn't come back from what is left of it", async () => {
  const all = await begin();
  const { world, stores, session, published } = all;
  await LOCKS.reported(all);
  await handOver(stores, published, { looked: true });
  const [{ name }] = await listHeld(stores.held);
  await clearHeld(stores.held, name);
  await world.turn();
  assert.deepEqual([await listHeld(stores.held), world.about(published)], [[], []]);
  assert.deepEqual((await world.standing(session)).photos.find(({ id }) => id === published), { id: published, state: "refused", reason: "other" });
  // A no that came before the report doesn't keep it from being put away.
  const other = await begin();
  await takeDown(other.stores, other.published, "place");
  await LOCKS.reported(other);
  await other.world.turn();
  assert.deepEqual([(await listHeld(other.stores.held)).length, other.world.about(other.published)], [1, []]);
});
