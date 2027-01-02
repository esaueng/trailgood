// Taking back a route and deleting an account, with something in between or cut off at every single step: `pnpm test`.
import assert from "node:assert/strict";
import { after, before, beforeEach, mock, test } from "node:test";
import { current } from "../routes/list.js";
import { approve, publish, readRoute, signApproved } from "../routes/review.js";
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
    // It deletes only what it has looked at. When somebody else has changed the account since, the app hears that it didn't work, and tries again.
    if (done.result.status === 503) {
      assert.equal(answers[0], 200, step);
      assert.equal((await remove()).status, 200, step);
    } else assert.equal(done.result.status, 200, step);
    fits(account, step);
    for (const id of [waiting, published]) assert.ok(!names().some((key) => key.includes(id)), step);
    assert.ok(!(await listed()).includes(published), step);
    if (isOver) continue;
    assert.ok([200, 503].includes(answers[0]), step);
    if (answers[0] === 503) no += 1;
    // It came first, and is deleted with the rest, or it is there.
    else if (storage.files.has(AT.route(other.id))) late += 1;
  }
  assert.ok(no > 5 && steps > no, `${no} of ${steps}`);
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
    assert.ok(marked > 5, `${marked} ${way}`);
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

test("a route that comes while it is being taken back goes with that, or the account still knows of it", async () => {
  let [gone, kept] = [0, 0];
  for (let steps = 0, isOver = false; !isOver; steps += 1) {
    for (let at = 0, isWhole = false; !isWhole; at += 1) {
      const { session, account } = await begin();
      const late = invented(3);
      let count = 0;
      // It comes before step `steps` of the taking back, and that is cut off at `at`.
      storage.before = async () => {
        const step = count++;
        if (step === steps) {
          const { before } = storage;
          storage.before = async () => {};
          await ask("POST", "routes", late, session);
          storage.before = before;
        }
        if (step >= at) throw new Error("Cut off");
      };
      await ask("POST", "routes/take-back", { id: late.id }, session);
      storage.before = async () => {};
      isOver = count <= steps;
      isWhole = count <= at;
      mock.timers.tick(11 * MINUTE);
      await listed();
      const step = `step ${steps}, cut off at ${at}`;
      fits(account, step);
      assert.ok(!storage.files.has(AT.going(late.id)), step);
      if (storage.files.has(AT.route(late.id))) kept += 1;
      else if (own(account).gone.includes(late.id)) gone += 1;
    }
  }
  assert.ok(gone > 5 && kept > 0, `${gone} ${kept}`);
});

test("a route that its account doesn't list is never used", async () => {
  const takeBack = async ({ session }, id) => assert.equal((await ask("POST", "routes/take-back", { id }, session)).status, 204);
  const comeBack = async () => assert.deepEqual([(await remove()).status, (await signIn()).status], [200, 200]);
  let mended;
  const spoil = ({ account }) => {
    mended = storage.files.get(AT.account(account)).saved;
    damage(account, "{", true);
  };
  // Between two steps of sending it, which then breaks off at any later one.
  const ways = {
    "taken back": takeBack,
    "the account deleted and made again": comeBack,
    "taken back, and the account can't be read": async (all, id) => (await takeBack(all, id), spoil(all)),
    "made again, and the account can't be read": async (all) => (await comeBack(), spoil(all)),
  };
  for (const [way, between] of Object.entries(ways)) {
    let left = 0;
    for (let steps = 0, isOver = false; !isOver; steps += 1) {
      for (let at = steps, isWhole = false; !isWhole; at += 1) {
        const all = await begin();
        const late = invented(3);
        const step = `step ${steps}, cut off at ${at}, ${way}`;
        let count = 0;
        mended = undefined;
        storage.before = async () => {
          const now = count++;
          if (now === steps) {
            const { before } = storage;
            storage.before = async () => {};
            await between(all, late.id);
            storage.before = before;
          }
          if (now >= at) throw new Error("Cut off");
        };
        await ask("POST", "routes", late, all.session);
        storage.before = async () => {};
        isOver = count <= steps;
        isWhole = count <= at;
        if (isOver || !storage.files.has(AT.route(late.id))) continue;
        left += 1;
        for (const isApproved of [false, true]) {
          const files = new Map(storage.files);
          if (isApproved) storage.set(AT.approved(late.id), '{"format":1}');
          const others = way.startsWith("taken back") ? [all.published] : [];
          if (mended) {
            await assert.rejects(readRoute(storage, late.id), { code: "unreadable" }, step);
            assert.deepEqual(await signApproved(storage, null, () => true), { signed: [], left: [], unreadable: isApproved ? [late.id] : [] }, step);
            mock.timers.tick(11 * MINUTE);
            assert.deepEqual(await listed(), others, step);
            storage.set(AT.account(all.account), mended);
          }
          assert.equal(await readRoute(storage, late.id), null, step);
          assert.deepEqual(await signApproved(storage, null, () => true), { signed: [], left: [], unreadable: [] }, step);
          mock.timers.tick(11 * MINUTE);
          assert.deepEqual(await listed(), others, step);
          assert.ok(!names().some((name) => name.includes(late.id)), step);
          fits(all.account, step);
          storage.files = files;
        }
      }
    }
    assert.ok(left > 0, `${left} ${way}`);
  }
});

test("a list that is made while a route is being sent doesn't take it away", async () => {
  // At every step of sending it, and the other way round.
  const turns = { "the list meanwhile": [(send) => send(), () => listed()], "sent meanwhile": [() => listed(), (send) => send()] };
  for (const [way, [work, between]] of Object.entries(turns)) {
    for (let steps = 0, isOver = false; !isOver; steps += 1) {
      const { session, account } = await begin();
      const late = invented(3);
      const step = `step ${steps}, ${way}`;
      const send = async () => assert.equal((await ask("POST", "routes", late, session)).status, 201, step);
      if (way === "sent meanwhile") mock.timers.tick(11 * MINUTE);
      ({ isOver } = await atStep(steps, () => work(send), async () => {
        if (way !== "sent meanwhile") mock.timers.tick(11 * MINUTE);
        await between(send);
      }));
      if (isOver && way === "sent meanwhile") continue;
      for (let turn = 0; turn < 2; turn += 1) {
        assert.ok(storage.files.has(AT.route(late.id)), step);
        fits(account, step);
        assert.equal((await readRoute(storage, late.id)).state, "waiting", step);
        mock.timers.tick(11 * MINUTE);
        await listed();
      }
    }
  }
});

test("what is published goes when its account doesn't list it, and stays when that can't be read", async () => {
  for (const isLost of [false, true]) {
    const { account, waiting, published } = await begin();
    const { saved } = storage.files.get(AT.account(account));
    const next = async (text) => {
      storage.set(AT.account(account), text);
      if (isLost) storage.files.delete(AT.list);
      mock.timers.tick(11 * MINUTE);
      return listed();
    };
    assert.deepEqual(await next("{"), [published]);
    assert.ok(storage.files.has(AT.route(waiting)));
    // It can still be taken down.
    assert.equal((await readRoute(storage, published)).state, "published");
    assert.deepEqual(await next(saved), [published]);
    assert.deepEqual(await next(JSON.stringify({ ...JSON.parse(saved), routes: { [waiting]: null } })), []);
    assert.deepEqual(names(), [AT.account(account), AT.route(waiting)]);
  }
});

test("such a route goes also when more wait than one turn looks at", async () => {
  const { account, waiting, published } = await begin();
  const text = storage.files.get(AT.route(waiting)).saved;
  const others = Array.from({ length: 200 }, (_, number) => number.toString(16).padStart(32, "0"));
  storage.set(AT.account(account), JSON.stringify({ ...own(account), routes: Object.fromEntries([waiting, published, ...others].map((id) => [id, null])) }));
  // Behind all others.
  const id = "f".repeat(32);
  for (const name of [...others, id]) storage.set(AT.route(name), text, { customMetadata: { account } });
  for (let turn = 0; turn < 200 && storage.files.has(AT.route(id)); turn += 1) {
    mock.timers.tick(11 * MINUTE);
    await listed();
  }
  assert.ok(!storage.files.has(AT.route(id)));
  fits(account);
});

test("a route with the mark of a taking back that was cut off is neither approved nor signed", async () => {
  let count = 0;
  for (const isApproved of [false, true]) {
    for (let steps = 0, isOver = false; !isOver; steps += 1) {
      const { session, account, waiting, published } = await begin();
      const route = await readRoute(storage, waiting);
      if (isApproved) await approve(storage, route);
      ({ isOver } = await cutOff(steps, () => ask("POST", "routes/take-back", { id: waiting }, session)));
      const step = `step ${steps}, ${isApproved}`;
      // Too early, or done.
      if (!storage.files.has(AT.going(waiting))) continue;
      count += Object.hasOwn(own(account).routes, waiting);
      assert.equal(await readRoute(storage, waiting), null, step);
      await assert.rejects(approve(storage, route), { code: "gone" }, step);
      await assert.rejects(publish(storage, route, {}), { code: "gone" }, step);
      assert.deepEqual(await signApproved(storage, null, () => true), { signed: [], left: [], unreadable: [] }, step);
      mock.timers.tick(11 * MINUTE);
      assert.deepEqual(await listed(), [published], step);
      assert.ok(!names().some((name) => name.includes(waiting)), step);
      fits(account, step);
    }
  }
  assert.ok(count > 1, String(count));
});

test("no list has a route that is being taken back, however many there are", async () => {
  for (const isLost of [false, true]) {
    for (const isOther of [false, true]) {
      const { account, waiting, published } = await begin();
      const text = storage.files.get(AT.route(waiting)).saved;
      const ids = Array.from({ length: 360 }, (_, number) => number.toString(16).padStart(32, "0"));
      // On the list, signed since, and approved.
      const [old, fresh, approved] = [ids.slice(0, 120), ids.slice(120, 240), ids.slice(240)];
      storage.set(AT.account(account), JSON.stringify({ ...own(account), routes: Object.fromEntries([waiting, published, ...ids].map((id) => [id, null])) }));
      for (const id of ids) storage.set(AT.route(id), text, { customMetadata: { account } });
      for (const id of old) storage.set(AT.published(id), signature);
      mock.timers.tick(11 * MINUTE);
      assert.deepEqual(await listed(), [...old, published].sort());
      for (const id of fresh) storage.set(AT.published(id), signature);
      for (const id of approved) storage.set(AT.approved(id), '{"format":1}');
      // Or of an upload that isn't there any more. Such a mark takes nothing away.
      for (const id of ids) storage.set(AT.going(id), '{"format":1}', { customMetadata: { account, version: isOther ? "other" : storage.files.get(AT.route(id)).version } });
      if (isLost) storage.files.delete(AT.list);
      mock.timers.tick(11 * MINUTE);
      const all = (isOther ? [...old, ...fresh, published] : [published]).sort();
      // Each time it asks, more of them are cleaned up.
      for (let turn = 0; turn < 9; turn += 1) {
        const { status, body } = await ask("GET", "routes");
        const has = body?.routes.map(({ id }) => id) ?? [];
        assert.ok(has.every((id) => all.includes(id)), `turn ${turn}, ${isLost}, ${isOther}`);
        // With more than one turn can take in, a lost list isn't whole at once.
        if (!isOther || !isLost) assert.deepEqual([status, has], [200, all], `turn ${turn}, ${isLost}, ${isOther}`);
        assert.ok(turn || names().filter((name) => name.startsWith("v1/going/")).length === 310);
        mock.timers.tick(11 * MINUTE);
      }
      assert.deepEqual(await listed(), all);
      assert.ok(!names().some((name) => name.startsWith("v1/going/")));
      fits(account);
    }
  }
});

test("when the marks can't be read the old list stays", async () => {
  // Cleaning up reads them first, and then making the list.
  for (const at of [0, 1]) {
    const { account, waiting, published } = await begin();
    storage.set(AT.published(waiting), signature);
    storage.set(AT.going(waiting), '{"format":1}', { customMetadata: { account, version: storage.files.get(AT.route(waiting)).version } });
    let count = 0;
    storage.before = async (what, key) => {
      if (what === "list" && key === "v1/going/" && count++ === at) throw new Error("Not now");
    };
    mock.timers.tick(11 * MINUTE);
    assert.deepEqual(await listed(), [published], String(at));
    assert.equal(count, at + 1);
  }
});

test("a late taking back takes no route from a new account", async () => {
  let count = 0;
  // It is about the upload that is there at its first look. By then it has read the account and the route.
  for (let steps = 2, isOver = false; !isOver; steps += 1) {
    for (let at = steps, isWhole = false; !isWhole; at += 1) {
      const { session, account, published } = await begin();
      const again = invented(3, { id: published });
      const step = `step ${steps}, cut off at ${at}`;
      let [asked, isBack] = [0, false];
      storage.before = async () => {
        const now = asked++;
        if (now === steps) {
          const { before } = storage;
          storage.before = async () => {};
          // From then on all of it goes by the ID. R2 can't delete one upload and leave another.
          const isForgotten = own(account).gone.includes(published);
          if ((await remove()).status === 200) {
            await back(again, step);
            isBack = !isForgotten;
          }
          storage.before = before;
        }
        if (now >= at) throw new Error("Cut off");
      };
      const { status } = await ask("POST", "routes/take-back", { id: published }, session);
      storage.before = async () => {};
      isOver = asked <= steps;
      isWhole = asked <= at;
      if (!isBack) continue;
      // The session went with the old account.
      assert.equal(status, isWhole ? 401 : 503, step);
      mock.timers.tick(11 * MINUTE);
      assert.deepEqual(await listed(), [published], step);
      fits(account, step);
      count += 1;
    }
  }
  assert.ok(count > 0, String(count));
});

/** Somebody is back after the deletion, with a route that is on the list. */
async function back(route, step) {
  const { status, body } = await signIn();
  assert.equal(status, 200, step);
  assert.equal((await ask("POST", "routes", route, body.session)).status, 201, step);
  storage.set(AT.published(route.id), signature);
}
/** As if something else had written it. With `isAll` the metadata is gone too. */
const damage = (account, text, isAll) => {
  const key = AT.account(account);
  if (storage.files.has(key)) storage.set(key, text, isAll ? {} : { customMetadata: storage.files.get(key).customMetadata });
};
/** Whether it is written down that this route has to go. */
const isGoing = (account, id) => !storage.files.has(AT.route(id)) || storage.files.has(AT.going(id)) || Boolean(own(account)?.deleting);

test("a deletion that was cut off takes all routes away, whatever becomes of the account, and no later one", async () => {
  for (const [text, isAll] of [[null, false], ["{", false], ["{", true], ["null", true]]) {
    let [gone, kept] = [0, 0];
    for (let steps = 0, isOver = false; !isOver; steps += 1) {
      const { account, waiting, published } = await begin();
      ({ isOver } = await cutOff(steps, remove));
      const step = `step ${steps}, ${text}, ${isAll}`;
      const going = [waiting, published].filter((id) => isGoing(account, id));
      const isDamaged = text !== null && storage.files.has(AT.account(account));
      if (isDamaged) damage(account, text, isAll);
      const isKnown = isDamaged && Boolean(storage.files.get(AT.account(account)).customMetadata?.deleting);
      for (let turn = 0; turn < 3; turn += 1) {
        mock.timers.tick(11 * MINUTE);
        assert.deepEqual(await listed(), going.includes(published) ? [] : [published], step);
        const left = names().filter((name) => going.some((id) => name.includes(id)));
        // The marks wait for the account, and as long as they do the owner hears of it.
        assert.ok(left.every((name) => isDamaged && name.startsWith("v1/going/")), `${step} ${left}`);
        if (left.length) kept += turn === 2;
        // With its metadata the deletion is finished, and the owner hears that one time that it was damaged.
        if (isKnown) assert.deepEqual([names(), storage.files.get(AT.list).customMetadata.unreadable], [[], turn === 0 ? "1" : undefined], step);
        if (left.length) assert.equal(storage.files.get(AT.list).customMetadata.unreadable, "1", step);
      }
      gone += going.length === 2;
      // Whoever asks once more gets rid of everything, and can come back.
      assert.equal((await remove()).status, 200, step);
      assert.deepEqual(names(), [], step);
      const other = invented(3);
      await back(other, step);
      for (let turn = 0; turn < 3; turn += 1) {
        mock.timers.tick(11 * MINUTE);
        assert.deepEqual(await listed(), [other.id], step);
        fits(account, step);
      }
    }
    assert.ok(gone > 5 && (kept > 0) === (text !== null), `${gone} ${kept}`);
  }
});

test("whoever is late with a deletion leaves a new account alone, also when one of the two can't be read", async () => {
  const late = {
    "the deletion": async () => (await remove()).status,
    "the next list": async () => (await ask("GET", "routes")).status,
    "the next sign-in": async () => (await signIn()).status,
  };
  for (const [way, work] of Object.entries(late)) {
    for (const [isFirst, isSecond] of [[false, false], [true, false], [false, true], [true, true]]) {
      // With another route, or with one that has the same ID as before. That one only at once: R2 can't delete one upload and leave another.
      for (const [pause, isAgain] of [[0, false], [2 * MINUTE, false], [0, true]]) {
        let count = 0;
        for (let steps = 0, isOver = false; !isOver; steps += 1) {
          let [account, published] = [];
          if (way === "the deletion") ({ account, published } = await begin());
          // Cut off right after it began, with everything still there.
          else for (let at = 0; !own(account)?.deleting; at += 1) {
            ({ account, published } = await begin());
            await cutOff(at, remove);
          }
          if (isFirst) damage(account, "{", way === "the deletion");
          mock.timers.tick(11 * MINUTE);
          const other = invented(3, isAgain && { id: published });
          const key = AT.account(account);
          let [hasLooked, isEarly, isLast, isBack] = [false, false, false, false];
          const { get } = storage;
          storage.get = async (...what) => {
            const there = await get(...what);
            hasLooked ||= what[0] === key;
            return there;
          };
          const step = `step ${steps}, ${way}, ${isFirst}, ${isSecond}, ${pause} ms, ${isAgain}`;
          const done = await atStep(steps, work, async (what, which) => {
            isEarly = !hasLooked;
            isLast = what === "delete" && which === key;
            // As above: one request to the storage can't take longer than all of the deletion may.
            if (isLast && pause) return;
            mock.timers.tick(pause);
            await listed();
            if ((await remove()).status !== 200) return;
            await back(other, step);
            // With the same bytes as the old one, so that both have the same ETag.
            if (isSecond) damage(account, "{", true);
            isBack = true;
          });
          isOver = done.isOver;
          // A deletion is about the account as it is at its first look.
          if (way === "the deletion" && isEarly) continue;
          if (!isBack) continue;
          for (let turn = 0; turn < 3; turn += 1) {
            assert.ok(storage.files.has(key) && storage.files.has(AT.route(other.id)), step);
            mock.timers.tick(11 * MINUTE);
            assert.deepEqual(await listed(), [other.id], step);
            if (!isSecond) fits(account, step);
          }
          count += 1;
        }
        assert.ok(count > 3, `${count} ${way}`);
      }
    }
  }
});

test("a sign-in takes nothing away from a deletion that another phone has begun meanwhile", async () => {
  let count = 0;
  for (let steps = 0, isOver = false; !isOver; steps += 1) {
    for (let at = 0, isWhole = false; !isWhole; at += 1) {
      const { account, waiting, published } = await begin();
      let going = [];
      const done = await atStep(steps, signIn, async () => {
        ({ isOver: isWhole } = await cutOff(at, remove));
        going = [waiting, published].filter((id) => isGoing(account, id));
        damage(account, "{", true);
      });
      isOver = done.isOver;
      if (isOver) break;
      const step = `step ${steps}, cut off at ${at}`;
      for (let turn = 0; turn < 3; turn += 1) {
        mock.timers.tick(11 * MINUTE);
        assert.deepEqual(await listed(), going.includes(published) ? [] : [published], step);
        assert.ok(!going.some((id) => storage.files.has(AT.route(id))), step);
      }
      count += going.length === 2;
    }
  }
  assert.ok(count > 10, String(count));
});

test("a deletion can be asked for when the account can't be read", async () => {
  const { account } = await begin();
  damage(account, "{", true);
  // Within the same second R2 may not tell it from another upload. The app says that it can be done again.
  mock.timers.tick(999);
  assert.equal((await remove()).status, 503);
  mock.timers.tick(1);
  assert.equal((await remove()).status, 200);
  assert.deepEqual([names(), await listed()], [[], []]);
});

test("marks that wait for an account that can't be read take no turn from the others", async () => {
  const { account, waiting, published } = await begin();
  // In front of all others.
  for (let number = 0; number < 70; number += 1) {
    const other = (number + 1).toString(16).padStart(64, "0");
    storage.set(AT.account(other), "{");
    storage.set(AT.going(number.toString(16).padStart(32, "0")), '{"format":1}', { customMetadata: { account: other } });
  }
  const marks = () => names().filter((name) => name.startsWith("v1/going/")).length;
  const { saved } = storage.files.get(AT.account(account));
  damage(account, "{", true);
  for (const id of [waiting, published]) storage.set(AT.going(id), '{"format":1}', { customMetadata: { account, version: storage.files.get(AT.route(id)).version } });
  mock.timers.tick(11 * MINUTE);
  // At once, as it is still published.
  assert.deepEqual(await listed(), []);
  assert.ok(![waiting, published].some((id) => storage.files.has(AT.route(id))));
  assert.equal(marks(), 72);
  // And once it can be read, the account hears of both in one of the next lists.
  storage.set(AT.account(account), saved);
  for (let turn = 0; turn < 200 && marks() > 70; turn += 1) {
    mock.timers.tick(11 * MINUTE);
    await listed();
  }
  assert.equal(marks(), 70);
  fits(account);
  assert.deepEqual(own(account).gone.toSorted(), [waiting, published].sort());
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
