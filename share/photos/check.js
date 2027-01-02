// Checks one photo: draws it anew, looks at the new file, then has the picture looked at by a model, then applies the rules.
import { decide } from "./decide.js";
import { faultAtArrival, faultOf, nameOf } from "./picture.js";

// ms, for each step. Longer than any of the models needs.
const PATIENCE = 30_000;
/** How often the first model may give no answer for a photo before the backup is asked. */
export const TRIES = 3;

/**
 * Gives an outcome of decide.js, or that the photo waits and has to be tried again later:
 *
 *   { outcome: "refused", reasons: ["file"], fault }   it is no photo, or something hidden is in it even now (picture.js)
 *   { outcome: "held", because: { refused: true } }    a model refused to look at it
 *   { outcome: "waits", why, again }                   "redraw": it couldn't be drawn anew.
 *                                                      "limit": too much was spent this month. "model": it gave no answer.
 *                                                      "form": its answer was wrong.
 *                                                      "closed": the account at OpenRouter doesn't let us.
 *
 * `photo` in the answer is the one that was drawn anew, and the only one that may be shown to anybody. Without it, nothing may be. `again` is
 * for the next try, together with that photo.
 *
 * Whatever goes wrong, it is never "fine", and it is never "person" for a photo that no model has looked at. One refusal is enough to hold it: no model
 * and no company gets it again, and a person settles that soon (held.js).
 *
 * The backup is only asked when the first model gave no answer to this photo, in TRIES tries. Never because of what it said, and
 * not when it refused to look. `spending` sets money aside for each question (budget.js).
 */
export async function check(photo, { model, backup, env, spending, redraw, everyPhotoToAPerson = true, again, patience = PATIENCE }) {
  const wrong = faultAtArrival(photo);
  if (wrong) return { outcome: "refused", reasons: ["file"], fault: wrong };

  let misses = countOf(again?.misses);
  let clean = photo;
  let name = await nameOf(photo);
  // The one that this gave back the last time isn't drawn again. Each time would make it a little worse.
  if (name !== again?.name) {
    try {
      clean = await inTime(patience, () => redraw(photo));
    } catch {
      return { outcome: "waits", why: "redraw", again: { misses } };
    }
    name = await nameOf(clean);
  }
  const fault = faultOf(clean);
  if (fault) return { outcome: "refused", reasons: ["file"], fault };

  const how = { env, spending, patience };
  let answer = await ask(model, clean, how);
  if (answer.missed) {
    misses += 1;
    if (backup && misses >= TRIES) answer = await ask(backup, clean, how);
  }
  if (answer.form) {
    const decision = decide(answer.form, everyPhotoToAPerson);
    return decision.outcome === "refused" ? decision : { ...decision, photo: clean };
  }
  if (answer.why === "refused") return { outcome: "held", because: { refused: true }, photo: clean };
  return { outcome: "waits", why: answer.why, photo: clean, again: { name, misses } };
}

const countOf = (number) => (Number.isSafeInteger(number) && number > 0 ? number : 0);

/** Asks one model once. Gives its form, or why there is none, and if that was no answer at all ("missed"). */
async function ask(model, photo, { env, spending, patience }) {
  let month;
  try {
    month = await spending.reserve(model.most);
  } catch {
    // Without a count nothing is spent.
  }
  if (!month) return { why: "limit" };

  let answer;
  try {
    answer = await inTime(patience, (signal) => model.ask(photo, { env, signal }));
  } catch {
    // It may have cost something all the same, so the money stays set aside.
    return { why: "model", missed: true };
  }
  if (answer.cost !== null) await Promise.resolve(spending.settle(month, model.most, answer.cost)).catch(() => {});
  if (answer.why) return { why: answer.why, missed: answer.why === "model" };
  return answer.form ? { form: answer.form } : { why: "form", missed: true };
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
