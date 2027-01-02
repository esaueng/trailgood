// Checks one photo: draws it anew, looks at the new file, then has the picture looked at by a model, then applies the rules.
import { decide, REFUSALS } from "./decide.js";
import { faultAtArrival, faultOf, nameOf } from "./picture.js";

// ms, for each step. Longer than any of the models needs.
const PATIENCE = 30_000;
/** How often the first model may give no answer for a photo before the backup is asked. */
export const TRIES = 3;

/**
 * Gives an outcome of decide.js, or that the photo waits and has to be tried again later:
 *
 *   { outcome: "refused", reasons: ["file"], fault }   it is no photo, or something hidden is in it even now (picture.js)
 *   { outcome: "held", because: { refusals } }          a model refused to look at it that often
 *   { outcome: "waits", why, again }                   "redraw": it couldn't be drawn anew.
 *                                                      "limit": too much was spent this month. "model": it gave no answer.
 *                                                      "form": its answer was wrong. "refused": it won't look at this photo.
 *                                                      "closed": the account at OpenRouter doesn't let us.
 *
 * `photo` in the answer is the one that was drawn anew, and the only one that may be kept. Without it, nothing may be: then the
 * phone has to send the photo again. `again` is for the next try, together with that photo.
 *
 * Whatever goes wrong, it is never "fine", and it is never "person" for a photo that no model has looked at: nobody should open
 * something that a model refuses to see. After a few refusals it is held.
 *
 * The backup is only asked when the first model gave no answer to this photo, in TRIES tries. Never because of what it said, and
 * not when it ever refused to look: then the photo goes to nobody else. So its misses are forgotten, and no longer counted. `spending` sets money aside for each question (budget.js).
 */
export async function check(photo, { model, backup, env, spending, redraw, everyPhotoToAPerson = true, again, patience = PATIENCE }) {
  const wrong = faultAtArrival(photo);
  if (wrong) return { outcome: "refused", reasons: ["file"], fault: wrong };

  const { refusals, misses } = { refusals: countOf(again?.refusals), misses: countOf(again?.misses) };
  let clean = photo;
  let name = await nameOf(photo);
  // The one that this gave back the last time isn't drawn again. Each time would make it a little worse.
  if (name !== again?.name) {
    try {
      clean = await inTime(patience, () => redraw(photo));
    } catch {
      return { outcome: "waits", why: "redraw", again: { refusals, misses } };
    }
    name = await nameOf(clean);
  }
  const fault = faultOf(clean);
  if (fault) return { outcome: "refused", reasons: ["file"], fault };

  const how = { env, spending, patience };
  let missed = misses;
  let answer = await ask(model, clean, how);
  if (answer.why === "refused") missed = 0;
  if (answer.missed) {
    // Refusals of the backup come only after all TRIES.
    const didRefuse = refusals > 0 && misses < TRIES;
    if (!didRefuse) missed += 1;
    if (backup && missed >= TRIES) answer = await ask(backup, clean, how);
  }
  if (answer.form) {
    const decision = decide(answer.form, everyPhotoToAPerson);
    return decision.outcome === "refused" ? decision : { ...decision, photo: clean };
  }
  const refused = refusals + (answer.why === "refused" ? 1 : 0);
  if (refused >= REFUSALS) return { outcome: "held", because: { refusals: refused }, photo: clean };
  return { outcome: "waits", why: answer.why, photo: clean, again: { name, refusals: refused, misses: missed } };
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
