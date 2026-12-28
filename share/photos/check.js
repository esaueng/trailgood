// Checks one photo: first the file, then the picture by a model, then the rules.
import { decide, REFUSALS } from "./decide.js";
import { faultOf } from "./picture.js";

// ms. Longer than any of the models needs.
const PATIENCE = 30_000;

/**
 * Gives an outcome of decide.js, or that the photo waits and has to be tried again later:
 *
 *   { outcome: "refused", reasons: ["file"], fault }   the app sent something that it shouldn't (picture.js)
 *   { outcome: "waits", why, refusals }                "limit": too much was spent this month. "model": it couldn't be reached.
 *                                                      "form": its answer was wrong. "refused": it won't look at this photo.
 *
 * Whatever goes wrong, it is never "fine", and it is never "person" for a photo that no model has looked at: nobody should open
 * something that a model refuses to see. After a few refusals it is held.
 *
 * `refusals` is what the last "waits" for this photo said. `spending` sets money aside and counts it (budget.js).
 */
export async function check(photo, { model, env, spending, everyPhotoToAPerson = true, refusals = 0, patience = PATIENCE }) {
  const fault = faultOf(photo);
  if (fault) return { outcome: "refused", reasons: ["file"], fault };

  const waits = (why) => ({ outcome: "waits", why, refusals });
  let month;
  try {
    month = await spending.reserve(model.most);
  } catch {
    // Without a count nothing is spent.
  }
  if (!month) return waits("limit");

  let answer;
  try {
    answer = await inTime(patience, (signal) => model.ask(photo, { env, signal }));
  } catch {
    // It may have cost something all the same, so the money stays set aside.
    return waits("model");
  }
  if (answer.cost !== null) await Promise.resolve(spending.settle(month, model.most, answer.cost)).catch(() => {});

  if (answer.refused) {
    refusals += 1;
    return refusals >= REFUSALS ? { outcome: "held" } : waits("refused");
  }
  return answer.form ? decide(answer.form, everyPhotoToAPerson) : waits("form");
}

/** Fails when it takes too long, also if what is asked doesn't listen to the signal. */
async function inTime(patience, ask) {
  const stop = new AbortController();
  let timer;
  const late = new Promise((_, reject) => {
    timer = setTimeout(() => {
      stop.abort();
      reject(new Error("Too late"));
    }, patience);
  });
  try {
    return await Promise.race([ask(stop.signal), late]);
  } finally {
    clearTimeout(timer);
  }
}
