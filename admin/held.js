// The alerts: photos that are held, as they may be pictures of child abuse (../share/README.md). One person settles each of them soon, by deleting it
// or by reporting it. What can be done is in ../share/photos/held.js. Here a picture only goes through memory, and only when it is asked for by itself.
//
// It needs the storage HELD. Without it there is nothing about alerts. Reporting one blocks its account, so that needs the other two as well.
import { clearHeld, destroyHeld, forgetHeld, handOver, held, listHeld, lookAtHeld, readHeld, reportHeld, sawHeld } from "../share/photos/held.js";
import { readPhoto } from "../share/photos/review.js";
import { Problem as Said } from "../share/routes/problem.js";
import { AT } from "../share/routes/route.js";
import { Problem, say, tell } from "./answers.js";

const NAME = /^[0-9a-f]{32}-(?:[0-9a-f]{64}|unknown)$/;
const ID = /^[0-9a-f]{32}$/;
const SHA = /^[0-9a-f]{64}$/;
const STATUS = { gone: 404, reason: 400, number: 400 };

const fail = (status, words, code) => {
  throw new Problem(status, words, code);
};
const gone = () => fail(404, "This alert isn't there any more.", "gone");
const named = ({ name }) => (typeof name === "string" && NAME.test(name) ? name : fail(400, "That isn't an alert."));

async function within({ HELD, PHOTOS_STORE: photos, ROUTES: routes }, needsAll, work) {
  if (!HELD || (needsAll && !(photos && routes))) fail(404, "Alerts aren't switched on yet.");
  try {
    return await work(needsAll ? { photos, routes, held: HELD } : HELD);
  } catch (error) {
    if (error instanceof Said) fail(STATUS[error.code] ?? 409, error.message, error.code);
    throw error;
  }
}

/** Only how many, and since when. */
export const count = async (env) => (env.HELD ? within(env, false, async (storage) => tell({ on: true, ...(await held(storage)) })) : tell({ on: false }));
/** What is known about each, without a picture, an account or a place. */
export const list = async (env) => (env.HELD ? within(env, false, async (storage) => tell({ on: true, alerts: await listHeld(storage) })) : tell({ on: false, alerts: [] }));

export const read = (env, body) => within(env, false, async (storage) => tell(await known(storage, env.ROUTES, named(body))));

/** With `isBlocked` for one that was reported, as somebody can have unblocked its account since. Null when that can't be told. */
async function known(storage, routes, name) {
  const alert = (await readHeld(storage, name)) ?? gone();
  if (alert.state !== "reported") return alert;
  return { ...alert, isBlocked: routes && alert.account ? Boolean(await routes.head(AT.blocked(alert.account))) : null };
}

/** The bytes of the picture. The page blurs it, so nobody has looked at it yet. */
export const look = (env, body) =>
  within(env, false, async (storage) => {
    const name = named(body);
    if (body.which !== "drawn" && body.which !== "came") fail(400, "It isn't clear which picture is meant.");
    return say(200, (await lookAtHeld(storage, name, body.which)) ?? fail(404, "No picture of it is kept here.", "noPicture"), { "Content-Type": "application/octet-stream" });
  });

const doing = (act) => (env, body) =>
  within(env, false, async (storage) => {
    await act(storage, named(body));
    return tell({});
  });
/** Notes that a person has seen it clearly just now. */
export const saw = doing(sawHeld);
/** For one that somebody has looked at and that was harmless, or that has no picture. */
export const clear = doing(clearHeld);
/** Deletes the picture of one that was reported, when the police ask for it. Looks first whether the photo itself is gone. */
export const destroy = (env, body) =>
  within(env, true, async (stores) => {
    await destroyHeld(stores, named(body));
    return tell({});
  });
/** For one that was reported, after its year. */
export const forget = doing(forgetHeld);

export const report = (env, body) =>
  within(env, true, async (stores) => {
    const name = named(body);
    const number = typeof body.number === "string" ? body.number.trim() : "";
    if (!number) fail(400, "Type the number that the report got.");
    let problem;
    try {
      await reportHeld(stores, name, number);
    } catch (error) {
      if (!(error instanceof Said && error.code === "unreadable")) throw error;
      problem = error;
    }
    const alert = await known(stores.held, stores.routes, name);
    // Reported all the same: nobody knows whose photo it is, and the page says so. Otherwise it isn't done, and has to come once more.
    if (problem && alert.state !== "reported") throw problem;
    return tell(alert);
  });

/**
 * Makes an alert of a photo in the review, and says which. `looked` is whether the person has seen it clearly, as a report has to be true about that.
 * `sha256` is of the picture that was announced, so that it isn't another one that came under the same ID. Only one that can't be read has none.
 */
export const take = (env, { id, sha256, looked }) =>
  within(env, true, async (stores) => {
    if (typeof id !== "string" || !ID.test(id)) fail(400, "That isn't a photo.");
    if (sha256 === undefined) {
      const isReadable = await readPhoto(stores, id).catch((error) => {
        if (error instanceof Said) return false;
        throw error;
      });
      if (isReadable) fail(409, "This isn't the photo that was shown.", "changed");
    } else if (typeof sha256 !== "string" || !SHA.test(sha256)) fail(400, "It isn't clear which photo was looked at.");
    return tell({ name: await handOver(stores, id, { looked: looked === true && sha256 !== undefined, sha256 }) });
  });
