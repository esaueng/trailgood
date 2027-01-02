// The service and its timer with storages in memory, a made-up Apple and a stand-in for the check, for tests that go between two steps of something.
// Nothing reaches the internet, and every picture is invented and shows nothing (jpeg.js).
import assert from "node:assert/strict";
import { AsyncLocalStorage } from "node:async_hooks";
import { AT, PUBLISHED } from "../photos/photo.js";
import { approve, overview, readPhoto } from "../photos/review.js";
import { turn } from "../photos/timer.js";
import { AT as ROUTES, idOf, linesOf } from "../routes/route.js";
import service from "../worker.js";
import { beforeEach, drawing, fields, newStores, ownOf, shaOf } from "./photos-storage.js";
import { Apple } from "./routes-world.js";

export const MINUTE = 60_000;
export const HOUR = 60 * MINUTE;
export const DAY = 24 * HOUR;
export const apple = new Apple();
/** Nothing else can be asked, as the made-up Apple refuses it. */
export const onlyApple = () => (globalThis.fetch = async (url, init) => apple.answer(new Request(url, init)));
// Cloudflare has it, and Node from the next version on. As strict as the one there.
Uint8Array.fromBase64 ??= (text) => {
  const bytes = Buffer.from(text, "base64");
  if (bytes.toString("base64") !== text) throw new SyntaxError("Not base64");
  return new Uint8Array(bytes);
};

/** Answers of the check. */
export const SAYS = {
  person: () => ({ outcome: "person", reasons: ["trail"], photo: drawing() }),
  refused: () => ({ outcome: "refused", reasons: ["person", "intimate"] }),
  held: () => ({ outcome: "held", because: { child: "unsure", sexual: "yes" }, photo: drawing() }),
  waits: () => ({ outcome: "waits", why: "model" }),
};

let nonces = 0;
export const proof = (person = "somebody") => {
  const nonce = (nonces += 1).toString(16).padStart(64, "0");
  return { token: apple.token(person, nonce), nonce };
};

export function pretend({ word = "on", says = SAYS.person, approves = false } = {}) {
  const stores = newStores();
  const asked = [];
  const env = {
    PUBLISHING: "on", PHOTOS: word, ROUTES: stores.routes, PHOTOS_STORE: stores.photos, HELD: stores.held, HIKES: null, ACCOUNT_KEY: "5".repeat(64),
    LIMIT: { limit: async () => ({ success: true }) },
    CHECK: {
      check: async (picture, again) => {
        asked.push({ sha256: shaOf(picture), again });
        return it.says(picture, again);
      },
    },
  };
  /** Like in the runtime, what breaks off is answered with 503. */
  const ask = async (method, path, body, session, headers = {}) => {
    const text = body && (typeof body === "string" ? body : JSON.stringify({ format: 1, ...body }));
    const request = new Request(`https://share.trailgood.app/v1/${path}`, {
      method, body: text, headers: { ...(text && { "Content-Type": "application/json", "Content-Length": String(text.length) }), ...(session && { Authorization: `Bearer ${session}` }), ...headers },
    });
    const answer = await service.fetch(request, env, { waitUntil() {} });
    const bytes = new Uint8Array(await answer.arrayBuffer());
    const said = answer.headers.get("Content-Type") === "application/json" ? JSON.parse(new TextDecoder().decode(bytes)) : null;
    return { status: answer.status, error: said?.error, body: said, bytes, headers: answer.headers };
  };
  const photosIn = (folder) => [...stores.photos.files.keys()].filter((key) => key.startsWith(`v1/${folder}/`)).map((key) => key.split("/")[2].slice(0, 32));
  const it = {
    stores, env, asked, says, approves, ask,
    signIn: async (person) => (await ask("POST", "account/sign-in", proof(person))).body.session,
    photo: (more = {}) => {
      const picture = more.bytes ?? drawing();
      const { bytes, ...rest } = more;
      return { ...fields(rest), picture: Buffer.from(picture).toString("base64") };
    },
    send: (photo, session) => ask("POST", "photos", photo, session),
    takeBack: (id, session) => ask("POST", "photos/take-back", { id }, session),
    report: (id, reason = "child") => ask("POST", "photos/report", { id, reason }),
    standing: async (session) => (await ask("GET", "account", undefined, session)).body,
    remove: (person) => ask("POST", "account/delete", proof(person)),
    /** A turn, and if `approves` is on, the person says yes to everything that waits after it. */
    turn: async () => {
      await turn(env, { pause: 0 });
      if (!it.approves) return;
      await it.approve().catch((error) => {
        if (error.message !== "Cut off") throw error;
      });
    },
    approve: async () => {
      for (const id of (await overview(stores)).waiting) await approve(stores, await readPhoto(stores, id));
    },
    list: async () => (await ask("GET", "photos")).body,
    /** What is on the list, also while nobody gets it. */
    listed: () => linesOf(stores.photos.files.get(AT.list)?.saved ?? "").map(idOf),
    state: () => stores.photos.files.get(AT.list)?.customMetadata ?? {},
    photosIn,
    /** All of a photo, but for what keeps its ID for ten minutes after it is gone. */
    about: (id) => [...stores.photos.files.keys()].filter((key) => key.includes(id) && !isEnd(stores, key)),
    own: (session) => ownOf(stores, session.split(".")[0]),
  };
  return it;
}

/** Goes on once `isIt` is true. However slow the machine is, it waits for that, but not for ever. The clock of `performance` is never a made-up one. */
export async function until(isIt) {
  for (const start = performance.now(); !isIt(); ) {
    assert.ok(performance.now() - start < 20_000, "It never comes");
    await new Promise((done) => setImmediate(done));
  }
}

/** It says that a photo was closed, and the photo is gone. */
const isEnd = ({ photos: { files } }, key) => key.startsWith("v1/checks/") && files.get(key).customMetadata?.closed === "yes" && !files.has(AT.photo(key.slice(10, -5)));

/** Does `between` before step `at` of `work`. Gives what it gives, and whether it was over before. */
export async function atStep({ stores }, at, work, between) {
  let count = 0;
  beforeEach(stores, async (...what) => {
    if (count++ !== at) return;
    beforeEach(stores);
    await between(...what);
  });
  const result = await work();
  beforeEach(stores);
  return { result, isOver: count <= at };
}
/** As if the Worker was stopped before step `at`. */
export async function cutOff({ stores }, at, work) {
  let count = 0;
  beforeEach(stores, async () => {
    if (count++ >= at) throw new Error("Cut off");
  });
  const result = await work();
  beforeEach(stores);
  return { result, isOver: count <= at };
}
const who = new AsyncLocalStorage();
/**
 * Does all of `works` at the same time, one step of a storage after the other. `choose` gets the steps that wait, `{ me, what, key }` with the number of the
 * work, and says which is next. `breaks` says for a step, with how many that work had before, whether it fails. Gives what each gave, and all steps.
 */
export async function together({ stores }, works, choose, breaks = () => false) {
  const waiting = [];
  const steps = [];
  const counts = works.map(() => 0);
  const isDone = works.map(() => false);
  for (const [store, storage] of Object.entries(stores)) {
    storage.before = (what, key) => new Promise((go, stop) => waiting.push({ me: who.getStore(), store, what, key: String(key), go, stop }));
  }
  const results = works.map((work, me) => who.run(me, async () => {
    try {
      return { value: await work() };
    } catch (error) {
      return { error };
    } finally {
      isDone[me] = true;
    }
  }));
  while (waiting.length || isDone.includes(false)) {
    // Each of them waits for a step, or is done. So the order is the same again, however fast the rest is.
    await until(() => isDone.every((done, me) => done || waiting.some((step) => step.me === me)));
    if (!waiting.length) continue;
    const [step] = waiting.splice(waiting.indexOf(choose(waiting)), 1);
    const isBroken = breaks(step, counts[step.me]++);
    steps.push({ me: step.me, what: step.what, key: step.key, isBroken });
    if (isBroken) step.stop(new Error("Cut off"));
    else step.go();
  }
  beforeEach(stores);
  return { results: await Promise.all(results), steps };
}
/** The one with the number `a` does `i` steps, then `b` does `j`, then `a` the rest. */
export const first = (i, j, [a, b] = [0, 1]) => {
  let count = 0;
  return (waiting) => {
    count += 1;
    return waiting.find(({ me }) => me === (count <= i || count > i + j ? a : b)) ?? waiting[0];
  };
};
/** Numbers by chance, the same ones for the same seed (mulberry32). */
export const chance = (seed) => () => {
  seed = (seed + 0x6d2b79f5) | 0;
  let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
};

/** Everything again with one step more each time, until there is none left. Gives how many there were. */
export async function everywhere(begin, go) {
  for (let at = 0; ; at += 1) {
    const world = await begin();
    try {
      if (await go(world, at)) return at;
    } catch (error) {
      error.message = `Step ${at}: ${error.message}`;
      throw error;
    }
  }
}

/** Nothing is left over, an account and its photos know of each other, and the list has just what may be seen. Holds once the timer had some turns. */
export function isTidy({ stores, photosIn, listed }) {
  const files = stores.photos.files;
  const photos = photosIn("photos");
  for (const folder of ["received", "pictures", "checks", "approved", "refused", "kept", "reports", "handed", "going"]) for (const id of photosIn(folder)) assert.ok((folder === "checks" && isEnd(stores, AT.check(id))) || photos.includes(id) && folder !== "going" && folder !== "refused", `${folder} of ${id}`);
  const owned = [];
  for (const [key, { saved }] of stores.routes.files) {
    if (!key.startsWith("v1/accounts/")) continue;
    const own = JSON.parse(saved);
    assert.equal(own.deleting, undefined);
    for (const [id, so] of Object.entries(own.photos ?? {})) {
      const shown = listed().includes(id);
      if (so === null || so === PUBLISHED) owned.push(id);
      if (shown) assert.equal(so, PUBLISHED);
      if (files.has(AT.photo(id))) assert.equal(JSON.parse(files.get(AT.photo(id)).saved).account, key.slice(12, -5));
    }
  }
  assert.deepEqual(photos.toSorted(), owned.toSorted());
  for (const id of photosIn("received")) assert.notEqual(files.get(AT.check(id))?.customMetadata.outcome, "person", "received");
  for (const id of listed()) {
    assert.ok(files.has(AT.picture(id)), "picture");
    assert.ok(files.has(AT.approved(id)), "approved");
  }
}
export { ROUTES };
