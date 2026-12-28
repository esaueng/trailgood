// Checks the photos that people want to share (../README.md). A Worker of its own, so that the one that takes hikes gets no key and
// no model. It has no address: only another Worker of the same account can call check(), once one is bound to it.
import { WorkerEntrypoint } from "cloudflare:workers";
import { check } from "./check.js";
import { MODELS } from "./models.js";

export { Spending } from "./budget.js";

export default class Photos extends WorkerEntrypoint {
  /** See check.js. The photo as bytes, and what the last answer for this photo said about refusals. Nothing else is asked for. */
  async check(photo, refusals = 0) {
    const { env } = this;
    const waits = { outcome: "waits", why: "off", refusals };
    const model = Object.hasOwn(MODELS, env.MODEL) ? MODELS[env.MODEL] : undefined;
    if (env.CHECK !== "on" || !model) return waits;
    const bytes = photo instanceof ArrayBuffer ? new Uint8Array(photo) : photo;
    const counter = env.SPENDING.get(env.SPENDING.idFromName("all"));
    // Millionths of a dollar. Without a limit that is a number nothing is spent.
    const limit = Math.floor(Number(env.DOLLARS_A_MONTH || NaN) * 1e6);
    try {
      const result = await check(bytes, {
        model,
        env,
        refusals,
        // Only a clear "no" turns it off.
        everyPhotoToAPerson: env.EVERY_PHOTO_TO_A_PERSON !== "no",
        spending: {
          reserve: (most) => counter.reserve(most, limit),
          settle: (month, most, cost) => counter.settle(month, most, cost),
        },
      });
      return result.outcome === "held" ? { ...result, name: await lockAway(bytes, env.HELD) } : result;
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

/**
 * Into a storage of its own. Nothing here can read, list or delete what is in it. The name is the SHA-256 of the photo, so that the
 * same photo is there once, and says nothing about whose it is.
 */
async function lockAway(photo, held) {
  const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", photo));
  const name = Array.from(hash, (byte) => byte.toString(16).padStart(2, "0")).join("");
  await held.put(name, photo, { onlyIf: new Headers({ "If-None-Match": "*" }) });
  return name;
}
