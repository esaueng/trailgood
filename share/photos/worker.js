// Checks the photos that people want to share (../README.md). A Worker of its own, so that the one that takes hikes gets no key and
// no model. It has no address: only another Worker of the same account can call check(), once one is bound to it.
import { WorkerEntrypoint } from "cloudflare:workers";
import { check } from "./check.js";
import { MODELS } from "./models.js";
import { redraw } from "./redraw.js";

export { Spending } from "./budget.js";

const modelOf = (name) => (Object.hasOwn(MODELS, name) ? MODELS[name] : undefined);

export default class Photos extends WorkerEntrypoint {
  /**
   * See check.js. The photo as bytes, and `again` from the last answer for this photo. Nothing else is asked for, and nothing is kept here: also one that
   * is held goes back to whoever asked, who knows whose it is and puts it away (held.js).
   */
  async check(photo, again) {
    const { env } = this;
    const waits = { outcome: "waits", why: "off", ...(again && { again }) };
    const model = modelOf(env.MODEL);
    const backup = modelOf(env.BACKUP);
    // A backup that nobody knows is a mistake. Better to notice it at once than on the day it is needed.
    if (env.CHECK !== "on" || !model || (env.BACKUP && !backup)) return waits;
    const bytes = photo instanceof ArrayBuffer ? new Uint8Array(photo) : photo;
    const counter = env.SPENDING.get(env.SPENDING.idFromName("all"));
    // Millionths of a dollar. Without a limit that is a number nothing is spent.
    const limit = Math.floor(Number(env.DOLLARS_A_MONTH || NaN) * 1e6);
    try {
      return await check(bytes, {
        model,
        backup,
        env,
        again,
        redraw: (original) => redraw(original, env.IMAGES),
        // Only a clear "no" turns it off.
        everyPhotoToAPerson: env.EVERY_PHOTO_TO_A_PERSON !== "no",
        spending: {
          reserve: (most) => counter.reserve(most, limit),
          settle: (month, most, cost) => counter.settle(month, most, cost),
        },
      });
    } catch {
      // Without a word about why, here or in a log.
      return { ...waits, why: "failed" };
    }
  }

  /** Nothing to see, should it ever get an address by mistake. */
  fetch() {
    return new Response(null, { status: 404 });
  }
}
