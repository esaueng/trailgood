// The photos that hikers sent (../share/README.md, "Photos for other hikers"). What can be done with them is in ../share/photos/review.js, and how
// one may be looked at in pages/photo-rules.js. Here a picture only goes through memory, and is never in a log, an address or an error.
//
// It needs two storages: PHOTOS_STORE, and ROUTES for the accounts and for blocking them. Without both, photos aren't switched on. HELD is only
// there to count (wrangler.jsonc). None of this asks the service whether it is on. So it goes on working when that is "closed".
import { held } from "../share/photos/held.js";
import { approve, decline, keep, overview, readPhoto, readPicture, takeDown } from "../share/photos/review.js";
import { Problem as Said } from "../share/routes/problem.js";
import { block, unblock } from "../share/routes/review.js";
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

/** A number, or null when nobody could count. What is in there is never read here. */
const heldIn = async ({ HELD }) => (HELD ? held(HELD).catch(() => null) : null);

/** What waits, by ID. No photo is read for it. */
export async function list(env) {
  if (!isOn(env)) return tell({ on: false });
  const [{ waiting, reported, published, checking, unreadable }, number] = await Promise.all([within(env, overview), heldIn(env)]);
  return tell({ on: true, waiting, reported, published: published.length, checking, unreadable, held: number });
}

/** Only how many. For the first page, which needs no IDs. */
export async function count(env) {
  if (!isOn(env)) return tell({ on: false });
  const { waiting, reported } = await within(env, overview);
  // One that was reported is never also among those that wait.
  return tell({ on: true, waiting: waiting.length, reported: reported.length });
}

/** What is known about a photo, with how it may be shown. */
export const read = (env, { id }) => within(env, async (stores) => tell((await readPhoto(stores, known(id))) ?? gone()));

/** The bytes of a picture. They are no picture for whoever opens this by itself: the page checks them, and makes one of them. */
export const picture = (env, { id }) =>
  within(env, async (stores) => {
    const photo = (await readPhoto(stores, known(id))) ?? gone();
    if (showing(photo) === "locked") fail(409, "This photo may not be opened here.", "locked");
    return say(200, (await readPicture(stores, id)) ?? gone(), { "Content-Type": "application/octet-stream" });
  });

/** Does one thing, if that can be done with the photo as it is now. */
const doing = (what, id, act) => (env) =>
  within(env, async (stores) => {
    const now = (await readPhoto(stores, known(id))) ?? gone();
    if (!can(now).includes(what)) fail(409, showing(now) === "locked" ? "This photo may not be opened here, and nothing can be decided about it." : "That can't be done with this photo any more.", "state");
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
  return doing("approve", photo.id, (stores) => approve(stores, photo))(env);
};
export const keepIt = (env, body) => {
  const photo = seen(body);
  return doing("keep", photo.id, (stores) => keep(stores, photo))(env);
};
export const refuse = (env, { id, reason }) => doing("decline", id, (stores) => decline(stores, id, reason))(env);
export const down = (env, { id, reason }) => doing("takeDown", id, (stores) => takeDown(stores, id, reason))(env);

const blocking = (act) => (env, { account }) =>
  within(env, async ({ routes }) => {
    if (typeof account !== "string" || !ACCOUNT.test(account)) fail(400, "That isn't an account.");
    await act(routes, account);
    return tell({});
  });
export const stop = blocking(block);
export const unstop = blocking(unblock);
