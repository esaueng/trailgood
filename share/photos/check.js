// Checks one photo: draws it anew, looks at the new file, then has the picture looked at by the model, then applies the rules.
import { decide } from "./decide.js";
import { faultAtArrival, faultOf, nameOf } from "./picture.js";

// ms, for each step. Longer than the model needs.
const PATIENCE = 30_000;

/**
 * Gives an outcome of decide.js, or that the photo waits and has to be tried again later:
 *
 *   { outcome: "refused", reasons: ["file"], fault }   it is no photo, or something hidden is in it even now (picture.js)
 *   { outcome: "held", because: { refused: true } }    the model refused to look at it
 *   { outcome: "waits", why, again }                   "redraw": it couldn't be drawn anew.
 *                                                      "limit": too much was spent this month. "model": it gave no answer.
 *                                                      "form": its answer was wrong.
 *                                                      "closed": our account may not ask, or has nothing left for it.
 *
 * `photo` in the answer is the one that was drawn anew, and the only one that may be shown to anybody. Without it, nothing may be. `again` is
 * for the next try, together with that photo.
 *
 * Whatever goes wrong, it is never "fine", and it is never "person" for a photo that the model hasn't looked at. One refusal is enough to hold it: the
 * model doesn't get it again, and a person settles that soon (held.js). Nobody else is ever asked. `spending` sets money aside for each question
 * (budget.js).
 */
export async function check(photo, { model, env, spending, redraw, everyPhotoToAPerson = true, again, patience = PATIENCE }) {
  const wrong = faultAtArrival(photo);
  if (wrong) return { outcome: "refused", reasons: ["file"], fault: wrong };

  let clean = photo;
  let name = await nameOf(photo);
  // The one that this gave back the last time isn't drawn again. Each time would make it a little worse.
  if (name !== again?.name) {
    try {
      clean = await inTime(patience, redraw(photo));
    } catch {
      return { outcome: "waits", why: "redraw" };
    }
    name = await nameOf(clean);
  }
  const fault = faultOf(clean);
  if (fault) return { outcome: "refused", reasons: ["file"], fault };

  const { form, why } = await ask(model, clean, { env, spending, patience });
  if (form) {
    const decision = decide(form, everyPhotoToAPerson);
    return decision.outcome === "refused" ? decision : { ...decision, photo: clean };
  }
  if (why === "refused") return { outcome: "held", because: { refused: true }, photo: clean };
  return { outcome: "waits", why, photo: clean, again: { name } };
}

/** Asks the model once. Gives its form, or why there is none. */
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
    answer = await inTime(patience, model.ask(photo, { env }));
  } catch {
    // It may have cost something all the same, so the money stays set aside.
    return { why: "model" };
  }
  if (answer.cost !== null) await Promise.resolve(spending.settle(month, model.most, answer.cost)).catch(() => {});
  if (answer.why) return { why: answer.why };
  return answer.form ? { form: answer.form } : { why: "form" };
}

/** Fails when it takes too long. */
async function inTime(patience, work) {
  let timer;
  const late = new Promise((_, reject) => (timer = setTimeout(() => reject(new Error("Too late")), patience)));
  try {
    return await Promise.race([work, late]);
  } finally {
    clearTimeout(timer);
  }
}
