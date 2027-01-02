// The photos that hikers sent (../share/README.md, "Photos for other hikers"). What can be done with them is in ../share/photos/review.js, and how
// one may be looked at in pages/photo-rules.js. Here a picture only goes through memory, and is never in a log, an address or an error.
//
// It needs two storages: PHOTOS_STORE, and ROUTES for the accounts and for blocking them. Without both, photos aren't switched on.
// None of this asks the service whether it is on. So it goes on working when that is "closed". Held photos are in held.js.
import { approve, decline, keep, overview, readPhoto, readPicture, takeDown } from "../share/photos/review.js";
import { AT } from "../share/photos/photo.js";
import { Problem as Said } from "../share/routes/problem.js";
import { block, unblock } from "../share/routes/review.js";
import { jsonOf, linesOf } from "../share/routes/route.js";
import { Problem, say, tell } from "./answers.js";
import { can, showing } from "./pages/photo-rules.js";

const ID = /^[0-9a-f]{32}$/;
const ACCOUNT = /^[0-9a-f]{64}$/;
/** What a page sends back of a photo as it was shown. */
const SEEN = ["id", "trail", "at", "month", "account", "state", "open", "reports", "reason", "sha256", "bytes", "width", "height"];
const STATUS = { gone: 404, reason: 400 };

const fail = (status, words, code) => {
  throw new Problem(status, words, code);
};
const gone = () => fail(404, "This photo is gone. The hiker may have taken it back.", "gone");
const known = (id) => (typeof id === "string" && ID.test(id) ? id : fail(400, "That isn't a photo."));
const isOn = (env) => Boolean(env.PHOTOS_STORE && env.ROUTES);

/** Runs `work` with both storages, and makes what the modules say into an answer of this site. */
async function within(env, work) {
  if (!isOn(env)) fail(404, "Photos aren't switched on yet.");
  try {
    return await work({ photos: env.PHOTOS_STORE, routes: env.ROUTES });
  } catch (error) {
    if (error instanceof Said) fail(STATUS[error.code] ?? 409, error.message, error.code);
    throw error;
  }
}

/** What waits, by ID. No photo is read for it. */
export async function list(env) {
  if (!isOn(env)) return tell({ on: false });
  const { waiting, reported, published, checking, unreadable } = await within(env, overview);
  return tell({ on: true, waiting, reported, published: published.length, checking, unreadable });
}

/** Only how many. For the first page, which needs no IDs. */
export async function count(env) {
  if (!isOn(env)) return tell({ on: false });
  const { waiting, reported } = await within(env, overview);
  // One that was reported is never also among those that wait.
  return tell({ on: true, waiting: waiting.length, reported: reported.length });
}

/**
 * All that hikers get now, as on their list: where each was taken, and in which month. No picture and no account. Somebody who wants a photo taken down
 * can only say what they saw, so the page has to find it by that. One that was just approved or reported comes onto the list or goes from it within minutes.
 */
export async function published(env) {
  if (!isOn(env)) return tell({ on: false });
  return within(env, async ({ photos }) => {
    const there = await photos.get(AT.list);
    const all = there ? linesOf(await there.text()).map(jsonOf).filter(Boolean) : [];
    return tell({ on: true, photos: all.map(({ id, trail, at, month }) => ({ id, trail, at, month })) });
  });
}

/** What is known about a photo, with how it may be shown. */
export const read = (env, { id }) => within(env, async (stores) => tell((await readPhoto(stores, known(id))) ?? gone()));

/**
 * The bytes of a picture. They are no picture for whoever opens this by itself: the page checks them, and makes one of them. Whether it may be opened is
 * looked up after they are here, as a report can come meanwhile.
 */
export const picture = (env, { id }) =>
  within(env, async (stores) => {
    const bytes = (await readPicture(stores, known(id))) ?? gone();
    if (showing((await readPhoto(stores, id)) ?? gone()) === "locked") fail(409, "This photo may not be opened here.", "locked");
    return say(200, bytes, { "Content-Type": "application/octet-stream" });
  });

/**
 * Does one thing, if that can be done with the photo as it is now, and if it still is the one that the page showed: a hiker can take one back and send
 * another one under the same ID. `sha256` is of the picture that was announced. Only one that can't be read has none.
 */
const doing = (what, { id, sha256 }, act) => (env) =>
  within(env, async (stores) => {
    let now;
    try {
      now = (await readPhoto(stores, known(id))) ?? gone();
    } catch (error) {
      // A damaged file may not keep a photo on the phones of others. `takeDown` still refuses one that no hiker can get.
      if (!(what === "takeDown" && error instanceof Said && error.code === "unreadable")) throw error;
    }
    if (now && now.sha256 !== sha256) fail(409, "This isn't the photo that was shown.", "changed");
    if (now && !can(now).includes(what)) fail(409, showing(now) === "locked" ? "This photo may not be opened here, and nothing can be decided about it." : "That can't be done with this photo any more.", "state");
    await act(stores);
    return tell({});
  });

/** The photo as the page showed it, so that the modules can tell whether it is still the same, with the same reports. */
function seen({ photo }) {
  if (!photo || typeof photo !== "object" || !Array.isArray(photo.reports) || typeof photo.sha256 !== "string") fail(400, "It isn't clear which photo was looked at.");
  return Object.fromEntries(SEEN.filter((name) => Object.hasOwn(photo, name)).map((name) => [name, photo[name]]));
}

export const show = (env, body) => {
  const photo = seen(body);
  return doing("approve", photo, (stores) => approve(stores, photo))(env);
};
export const keepIt = (env, body) => {
  const photo = seen(body);
  return doing("keep", photo, (stores) => keep(stores, photo))(env);
};
export const refuse = (env, { id, sha256, reason }) => doing("decline", { id, sha256 }, (stores) => decline(stores, id, reason, { sha256 }))(env);
export const down = (env, { id, sha256, reason }) => doing("takeDown", { id, sha256 }, (stores) => takeDown(stores, id, reason, { sha256 }))(env);

const blocking = (act) => (env, { account }) =>
  within(env, async ({ routes }) => {
    if (typeof account !== "string" || !ACCOUNT.test(account)) fail(400, "That isn't an account.");
    await act(routes, account);
    return tell({});
  });
export const stop = blocking(block);
export const unstop = blocking(unblock);
