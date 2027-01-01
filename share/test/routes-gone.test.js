// Taking back a route and deleting an account, with something in between or cut off at every single step: `pnpm test`.
import assert from "node:assert/strict";
import { after, before, beforeEach, mock, test } from "node:test";
import { current } from "../routes/list.js";
import { AT } from "../routes/route.js";
import { publishing } from "../routes/service.js";
import { Storage } from "./routes-storage.js";
import { Apple, invented } from "./routes-world.js";

const MINUTE = 60_000;
const apple = new Apple();
const { fetch } = globalThis;
before(() => {
  // Nothing else can be asked, as the made-up Apple refuses it.
  globalThis.fetch = async (url, init) => apple.answer(new Request(url, init));
  mock.timers.enable({ apis: ["Date"], now: Date.now() });
});
after(() => {
  globalThis.fetch = fetch;
  mock.timers.reset();
});

let storage;
beforeEach(() => (storage = new Storage()));
/** The service itself, without the runtime around it. Like there, what breaks off is answered with 503. */
async function ask(method, path, body, session) {
  const text = body && JSON.stringify({ format: 1, ...body });
  const request = new Request(`https://share.trailgood.app/v1/${path}`, {
    method, body: text, headers: { ...(text && { "Content-Type": "application/json", "Content-Length": String(text.length) }), ...(session && { Authorization: `Bearer ${session}` }) },
  });
  const env = { ROUTES: storage, ACCOUNT_KEY: "5".repeat(64), LIMIT: { limit: async () => ({ success: true }) } };
  try {
    const answer = await publishing(request, `/v1/${path}`, env, { waitUntil() {} });
    return { status: answer.status, body: JSON.parse((await answer.text()) || "null") };
  } catch {
    return { status: 503, body: null };
  }
}
let turns = 0;
const proof = (person) => {
  const nonce = (turns += 1).toString(16).padStart(64, "0");
  return { token: apple.token(person, nonce), nonce };
};
const signIn = async () => ask("POST", "account/sign-in", proof("somebody"));
const remove = async () => ask("POST", "account/delete", proof("somebody"));
const signature = JSON.stringify({ format: 1, key: "routes-1", ed25519: `${"A".repeat(86)}==` });
/** Somebody with a route that waits and one that is on the list. */
async function begin() {
  storage = new Storage();
  const { session } = (await signIn()).body;
  const [waiting, published] = [invented(1), invented(2)];
  for (const route of [waiting, published]) assert.equal((await ask("POST", "routes", route, session)).status, 201);
  storage.set(AT.published(published.id), signature);
  assert.ok((await listed()).includes(published.id));
  return { session, account: session.split(".")[0], waiting: waiting.id, published: published.id };
}
const listed = async () => JSON.parse((await current(storage)).body).routes.map(({ id }) => id);
const names = () => [...storage.files.keys()].filter((key) => key !== AT.list && !key.startsWith("v1/nonces/")).sort();
const own = (account) => JSON.parse(storage.files.get(AT.account(account))?.saved ?? "null");
/** Does `between` before step `at` of `work`. Gives the steps that there were, or undefined when it came to `at`. */
async function atStep(at, work, between) {
  let count = 0;
  storage.before = async (...what) => {
    if (count++ !== at) return;
    storage.before = async () => {};
    await between(...what);
  };
  const result = await work();
  storage.before = async () => {};
  return { result, isOver: count <= at };
}
const cutOff = (at, work) => {
  let count = 0;
  storage.before = async () => {
    if (count++ >= at) throw new Error("Cut off");
  };
  return work().then((result) => ((storage.before = async () => {}), { result, isOver: count <= at }));
};
/** No route without an account that knows of it, and the other way round. */
function fits(account, step) {
  const routes = names().filter((key) => key.startsWith("v1/routes/")).map((key) => key.slice(10, -5));
  assert.deepEqual(Object.keys(own(account)?.routes ?? {}).sort(), routes, step);
}

test("nothing can come into an account that is being deleted", async () => {
  let steps = 0;
  let [late, no] = [0, 0];
  for (let isOver = false; !isOver; steps += 1) {
    const { account, waiting, published } = await begin();
    const other = invented(3);
    let answers = [];
    const done = await atStep(steps, remove, async () => {
      const second = await signIn();
      answers = [second.status, second.status === 200 ? (await ask("POST", "routes", other, second.body.session)).status : 0];
    });
    isOver = done.isOver;
    const step = `step ${steps}`;
    assert.equal(done.result.status, 200, step);
    fits(account, step);
    for (const id of [waiting, published]) assert.ok(!names().some((key) => key.includes(id)), step);
    assert.ok(!(await listed()).includes(published), step);
    if (isOver) continue;
    assert.ok([200, 503].includes(answers[0]), step);
    if (answers[0] === 503) no += 1;
    // It came first, and is deleted with the rest, or it is there.
    else if (storage.files.has(AT.route(other.id))) late += 1;
  }
  assert.ok(no > 10 && steps > no, `${no} of ${steps}`);
  assert.equal(late, 0);
  // Right after it, everything works again.
  const { session } = (await signIn()).body;
  assert.equal((await ask("POST", "routes", invented(4), session)).status, 201);
});

test("of two that delete the same account, only one does the last step", async () => {
  for (const pause of [0, 2 * MINUTE]) {
    for (let steps = 0, isOver = false; !isOver; steps += 1) {
      const { account } = await begin();
      const other = invented(3);
      let isLast = false;
      let status;
      const done = await atStep(steps, remove, async (what, key) => {
        isLast = what === "delete" && key === AT.account(account);
        // One request to the storage can't take longer than all of the deletion may.
        if (isLast && pause) return;
        mock.timers.tick(pause);
        await remove();
        const second = await signIn();
        status = second.status;
        if (status === 200) assert.equal((await ask("POST", "routes", other, second.body.session)).status, 201);
      });
      isOver = done.isOver;
      const step = `step ${steps}, ${pause} ms`;
      fits(account, step);
      // Whoever came back in between is still there.
      if (pause && status === 200 && !isOver && done.result.status === 503) assert.ok(own(account), step);
      if (own(account)?.deleting) assert.fail(step);
    }
  }
});

test("a deletion that was cut off is finished by the next try, the next sign-in or the next list", async () => {
  const ways = {
    "the next try": async () => assert.equal((await remove()).status, 200),
    "the next sign-in": async () => assert.equal((await signIn()).status, 200),
    "the next list": async () => (mock.timers.tick(10 * MINUTE), await listed()),
  };
  for (const [way, next] of Object.entries(ways)) {
    let marked = 0;
    for (let steps = 0, isOver = false; !isOver; steps += 1) {
      const { session, account, waiting, published } = await begin();
      ({ isOver } = await cutOff(steps, remove));
      const step = `step ${steps}, ${way}`;
      const isBegun = Boolean(own(account)?.deleting);
      marked += isBegun;
      if (isBegun) assert.deepEqual([(await signIn()).status, (await ask("GET", "account", undefined, session)).status], [503, 401], step);
      const isUntouched = own(account)?.sessions.length > 0;
      mock.timers.tick(MINUTE + 1);
      await next();
      fits(account, step);
      if (isUntouched && way !== "the next try") continue;
      assert.deepEqual(names(), way === "the next sign-in" ? [AT.account(account)] : [], step);
      mock.timers.tick(11 * MINUTE);
      assert.deepEqual(await listed(), [], step);
      for (const id of [waiting, published]) assert.ok(![...storage.files.values()].some(({ key, saved }) => key.includes(id) || (key !== AT.account(account) && saved.includes(id))), step);
    }
    assert.ok(marked > 10, `${marked} ${way}`);
  }
});

test("whoever finishes a deletion late leaves a new account alone", async () => {
  const late = {
    "the next sign-in": async () => (await signIn()).status,
    "the next list": async () => (await ask("GET", "routes")).status,
  };
  for (const [way, work] of Object.entries(late)) {
    for (const pause of [0, 2 * MINUTE]) {
      let back = 0;
      for (let steps = 0, isOver = false; !isOver; steps += 1) {
        // Cut off right after it was begun, with everything still there.
        let account;
        for (let at = 0; !own(account)?.deleting; at += 1) {
          ({ account } = await begin());
          await cutOff(at, remove);
        }
        mock.timers.tick(11 * MINUTE);
        const other = invented(3);
        let isLast = false;
        let status;
        const done = await atStep(steps, work, async (what, key) => {
          isLast = what === "delete" && key === AT.account(account);
          // As above: one request to the storage can't take longer than all of the deletion may.
          if (isLast && pause) return;
          mock.timers.tick(pause);
          // Somebody else finishes it, and the person is back with a route.
          const second = await signIn();
          status = second.status;
          if (status === 200) assert.equal((await ask("POST", "routes", other, second.body.session)).status, 201);
        });
        isOver = done.isOver;
        const step = `step ${steps}, ${pause} ms, ${way}`;
        fits(account, step);
        assert.ok(!own(account)?.deleting, step);
        if (status !== 200) continue;
        back += 1;
        assert.ok(own(account) && storage.files.has(AT.route(other.id)), step);
        assert.ok([200, 503].includes(done.result), step);
      }
      assert.ok(back > 0, `${way}, ${pause} ms`);
    }
  }
});

test("a route whose taking back was cut off goes by itself", async () => {
  for (const which of ["waiting", "published"]) {
    let gone = 0;
    for (let steps = 0, isOver = false; !isOver; steps += 1) {
      const all = await begin();
      const id = all[which];
      const rest = [all.waiting, all.published].filter((other) => other !== id);
      ({ isOver } = await cutOff(steps, () => ask("POST", "routes/take-back", { id }, all.session)));
      mock.timers.tick(11 * MINUTE);
      const list = await listed();
      const step = `step ${steps}, ${which}`;
      fits(all.account, step);
      const { routes, gone: known } = own(all.account);
      if (Object.hasOwn(routes, id)) {
        // So early that nothing was begun. The app hears that it didn't work, and tries again.
        assert.ok(storage.files.has(AT.route(id)) && gone === 0, step);
        continue;
      }
      gone += 1;
      assert.deepEqual([Object.keys(routes), known], [rest, [id]], step);
      assert.ok(!list.includes(id) && !names().some((key) => key.includes(id)), step);
    }
    assert.ok(gone > 5, String(gone));
  }
});

test("a route whose taking back was cut off goes also when the account can't be read", async () => {
  for (const which of ["waiting", "published"]) {
    for (const text of ["{", "null"]) {
      let gone = 0;
      for (let steps = 0, isOver = false; !isOver; steps += 1) {
        const all = await begin();
        const id = all[which];
        ({ isOver } = await cutOff(steps, () => ask("POST", "routes/take-back", { id }, all.session)));
        if (!storage.files.has(AT.going(id))) continue;
        const step = `step ${steps}, ${which}, ${text}`;
        gone += 1;
        const key = AT.account(all.account);
        const { saved } = storage.files.get(key);
        storage.set(key, text);
        const rest = which === "waiting" ? [all.published] : [];
        // It says so each time, and not only once.
        for (let turn = 0; turn < 3; turn += 1) {
          mock.timers.tick(11 * MINUTE);
          assert.deepEqual(await listed(), rest, step);
          assert.deepEqual(names().filter((name) => name.includes(id)), [AT.going(id)], step);
          assert.equal(storage.files.get(key).saved, text, step);
          assert.equal(storage.files.get(AT.list).customMetadata.unreadable, "1", step);
        }
        // Once it is mended, the account hears of it.
        storage.set(key, saved);
        mock.timers.tick(11 * MINUTE);
        assert.deepEqual(await listed(), rest, step);
        fits(all.account, step);
        assert.ok(own(all.account).gone.includes(id) && !names().some((name) => name.includes(id)), step);
        assert.equal(storage.files.get(AT.list).customMetadata.unreadable, undefined, step);
      }
      assert.ok(gone > 3, String(gone));
    }
  }
});

/** Somebody is back after the deletion, with a route that is on the list. */
async function back(id, step) {
  const { status, body } = await signIn();
  assert.equal(status, 200, step);
  assert.equal((await ask("POST", "routes", id, body.session)).status, 201, step);
  storage.set(AT.published(id.id), signature);
}
/** As if something else had written it. Then the metadata is gone too. */
const damage = (account, text, isAll) => {
  const key = AT.account(account);
  storage.set(key, text, isAll ? {} : { customMetadata: storage.files.get(key).customMetadata });
};

test("a deletion that was cut off is finished also when the account can't be read, and leaves a new one alone", async () => {
  for (const [text, isAll] of [["{", false], ["{", true], ["null", true]]) {
    let gone = 0;
    for (let steps = 0, isOver = false; !isOver; steps += 1) {
      const { account, published } = await begin();
      ({ isOver } = await cutOff(steps, remove));
      const isAsked = storage.files.has(AT.leaving(account)) || Boolean(storage.files.get(AT.account(account))?.customMetadata?.deleting);
      if (!isAsked || !storage.files.has(AT.account(account))) continue;
      const step = `step ${steps}, ${text}, ${isAll}`;
      // At the last step the mark is gone already, and with it all routes.
      const isLast = !storage.files.has(AT.leaving(account));
      damage(account, text, isAll);
      for (let turn = 0; turn < 3; turn += 1) {
        mock.timers.tick(11 * MINUTE);
        assert.deepEqual(await listed(), [], step);
        assert.ok(!names().some((name) => name.includes(published)), step);
        if (isLast && isAll) continue;
        // Nothing is left but that something was damaged, and not whose it was.
        assert.deepEqual(names(), [AT.damaged], step);
        assert.ok(![...storage.files.values()].some(({ key, saved }) => key.includes(account) || saved.includes(account)), step);
      }
      if (isLast && isAll) {
        assert.equal((await remove()).status, 200, step);
        assert.deepEqual(names(), [AT.damaged], step);
      }
      gone += 1;
      const other = invented(3);
      await back(other, step);
      for (let turn = 0; turn < 3; turn += 1) {
        mock.timers.tick(11 * MINUTE);
        assert.deepEqual(await listed(), [other.id], step);
        fits(account, step);
      }
    }
    assert.ok(gone > 10, String(gone));
  }
});

test("whoever finishes the deletion of a damaged account late leaves a new one alone", async () => {
  // The new account can be damaged as well, and nobody has asked for the deletion of that one.
  for (const [pause, isAgain] of [[0, false], [2 * MINUTE, false], [0, true], [2 * MINUTE, true]]) {
    let count = 0;
    for (let steps = 0, isOver = false; !isOver; steps += 1) {
      const { account } = await begin();
      // Right after it was asked for, with everything still there.
      storage.set(AT.leaving(account), '{"format":1}');
      damage(account, "{", true);
      mock.timers.tick(11 * MINUTE);
      const other = invented(3);
      let [isLast, isBack] = [false, false];
      const step = `step ${steps}, ${pause} ms, ${isAgain}`;
      const done = await atStep(steps, async () => (await ask("GET", "routes")).status, async (what, key) => {
        // As above: one request to the storage can't take longer than all of the deletion may.
        isLast = what === "delete" && key === AT.account(account);
        if (isLast && pause) return;
        mock.timers.tick(pause);
        if ((await remove()).status !== 200) return;
        await back(other, step);
        // Not with the same bytes as before: R2 tells two files apart by what is in them.
        if (isAgain) damage(account, "{{", true);
        isBack = true;
      });
      isOver = done.isOver;
      for (let turn = 0; turn < 3; turn += 1) {
        mock.timers.tick(11 * MINUTE);
        assert.deepEqual(await listed(), isBack ? [other.id] : [], step);
        if (!isAgain) fits(account, step);
      }
      count += isBack;
    }
    assert.ok(count > 5, String(count));
  }
});

test("a deletion can be asked for when the account can't be read", async () => {
  const { account } = await begin();
  damage(account, "{", true);
  assert.equal((await remove()).status, 200);
  assert.deepEqual([names(), await listed()], [[AT.damaged], []]);
});

test("a deletion that never began doesn't count against who is back", async () => {
  const ways = {
    "signed in again": async () => assert.equal((await signIn()).status, 200),
    "the next list": async () => (mock.timers.tick(11 * MINUTE), await listed()),
  };
  for (const [way, next] of Object.entries(ways)) {
    const { account, published } = await begin();
    storage.set(AT.leaving(account), '{"format":1}');
    await next();
    assert.ok(!storage.files.has(AT.leaving(account)), way);
    // Damaged later, it is only an account that can't be read.
    damage(account, "{", true);
    mock.timers.tick(11 * MINUTE);
    assert.deepEqual(await listed(), [published], way);
    assert.equal(storage.files.get(AT.account(account)).saved, "{", way);
  }
});

test("without a list the service says not now, and never that there are no routes", async () => {
  await begin();
  storage.files.delete(AT.list);
  const { put } = storage;
  storage.put = async () => {
    throw new Error("Not now");
  };
  assert.equal((await ask("GET", "routes")).status, 503);
  storage.put = put;
  assert.equal((await ask("GET", "routes")).body.routes.length, 1);
});

test("a list that isn't finished is given to nobody, and the next one who asks goes on with it", async () => {
  // It breaks off at every single step, or somebody asks or takes another route back there.
  const ways = {
    "cut off": (at, work) => cutOff(at, work),
    "asked meanwhile": (at, work, { check }) => atStep(at, work, check),
    "taken back meanwhile": (at, work, { check, all }) => atStep(at, work, async () => {
      assert.equal((await ask("POST", "routes/take-back", { id: all.waiting }, all.session)).status, 204);
      await check();
    }),
  };
  for (const [way, go] of Object.entries(ways)) {
    let no = 0;
    for (let steps = 0, isOver = false; !isOver; steps += 1) {
      const all = await begin();
      // The list is lost while a route is published.
      storage.files.delete(AT.list);
      const step = `step ${steps}, ${way}`;
      const check = async () => {
        const { status, body } = await ask("GET", "routes");
        if (status === 503) no += 1;
        else assert.deepEqual([status, body.routes.map(({ id }) => id)], [200, [all.published]], step);
      };
      ({ isOver } = await go(steps, () => check(), { check, all }));
      await check();
      // Not after ten minutes.
      mock.timers.tick(MINUTE + 1);
      assert.deepEqual((await ask("GET", "routes")).body?.routes.map(({ id }) => id), [all.published], step);
    }
    assert.ok(no > 10, `${no} ${way}`);
  }
});

test("whoever is unblocked and publishes while the list is made keeps the new route", async () => {
  let [kept, went] = [0, 0];
  for (let steps = 0, isOver = false; !isOver; steps += 1) {
    const { session, account, waiting, published } = await begin();
    storage.set(AT.blocked(account), '{"format":1}');
    mock.timers.tick(11 * MINUTE);
    const other = invented(3);
    let [hasLooked, isEarly] = [false, false];
    const { head } = storage;
    storage.head = async (key) => {
      const there = await head(key);
      hasLooked ||= key === AT.blocked(account);
      return there;
    };
    ({ isOver } = await atStep(steps, listed, async () => {
      isEarly = !hasLooked;
      await storage.delete(AT.blocked(account));
      assert.equal((await ask("POST", "routes", other, session)).status, 201);
    }));
    const step = `step ${steps}`;
    for (let turn = 0; turn < 2; turn += 1) {
      fits(account, step);
      const { routes } = own(account);
      // Those from before are both gone or both there.
      assert.equal(Object.hasOwn(routes, waiting), Object.hasOwn(routes, published), step);
      if (!isOver) assert.ok(Object.hasOwn(routes, other.id), step);
      mock.timers.tick(11 * MINUTE);
      assert.equal((await listed()).includes(published), Object.hasOwn(routes, published), step);
    }
    if (isOver) continue;
    // Until the account has its turn, unblocking keeps them all.
    if (isEarly) assert.ok(Object.hasOwn(own(account).routes, published), step);
    if (Object.hasOwn(own(account).routes, published)) kept += 1;
    else went += 1;
    // And it can be taken back.
    assert.ok((await ask("GET", "account", undefined, session)).body.routes.some(({ id }) => id === other.id), step);
    assert.equal((await ask("POST", "routes/take-back", { id: other.id }, session)).status, 204);
    fits(account, step);
  }
  assert.ok(kept > 5 && went > 0, `${kept} ${went}`);
});

test("a mark that can't be read keeps nothing else from the hiker", async () => {
  const { session, waiting, published } = await begin();
  for (const text of ["{", "null", '{"format":1,"reason":"new"}']) {
    storage.set(AT.refused(waiting), text);
    const { status, body } = await ask("GET", "account", undefined, session);
    assert.equal(status, 200);
    assert.deepEqual(Object.fromEntries(body.routes.map(({ id, state, reason }) => [id, reason ?? state])), { [waiting]: "other", [published]: "published" });
  }
});

test("a mark of somebody else takes nothing away", async () => {
  const { account, published } = await begin();
  for (const customMetadata of [{ account: "b".repeat(64) }, undefined]) {
    storage.set(AT.going(published), '{"format":1}', { customMetadata });
    mock.timers.tick(11 * MINUTE);
    assert.deepEqual(await listed(), [published]);
    fits(account);
    assert.ok(!storage.files.has(AT.going(published)));
  }
});
