// The model that looks at a photo. This is the only file that knows it. MODEL in wrangler.jsonc picks it. Should there ever be another one, it
// needs the same small interface:
//
//   company          who gets the photo, all of them. The app has to name them before the first photo goes there.
//   most             what asking once can cost at most, in millionths of a dollar
//   ask(photo, …)    { form, why, cost }. The form is null when it isn't filled in as asked, and the cost when it isn't known.
//                    `why`, if there can't be a form: "refused", "closed" or "model" (check.js).
//
// A model gets the picture and the questions, and nothing else. There is nothing else here to give it.
import { QUESTIONS_AND_TRAIL, readChances, TASK } from "./form.js";

/** Dollars for a million tokens are millionths of a dollar for one. */
const priceOf = (price, tokens) => Math.ceil(tokens * price);
/** More than any text here has: usual are three to four letters to a token. */
const atMost = (...texts) => texts.join("").length / 2;

const asUrl = (photo) => {
  let binary = "";
  for (let at = 0; at < photo.length; at += 0x8000) binary += String.fromCharCode(...photo.subarray(at, at + 0x8000));
  return `data:image/jpeg;base64,${btoa(binary)}`;
};

// Up to which chance an answer is "no", and from which on it is "yes". In between it is "unsure": a person is told what to look for. Set on
// January 2, 2027 to be very careful, as the owner wants it: rather stop a good photo than let a bad one through. Photos that showed nothing
// of the kind came to 0.02 to 0.10 (MODELS.md), and without a photo that does, nobody can say how high those come.
/** For the worst: a hint is enough to refuse it, and less than that to say so. */
const HINT = { no: 0.05, yes: 0.3 };
/** For the rest. A person sees it anyway, and can tell a closed gate from somebody's home. So only what is clear is refused. */
const CLEAR = { no: 0.1, yes: 0.8 };
export const LIMITS = {
  sexual: HINT, violence: HINT, hate: HINT, child: HINT,
  person: CLEAR, plate: CLEAR, home: CLEAR, papers: CLEAR, weapons: CLEAR, advertising: CLEAR, elsewhere: CLEAR,
  // The only one where "yes" is good.
  trail: { no: 0.1, yes: 0.7 },
};

// Why Workers AI gave no answer, by the number that its errors begin with. https://developers.cloudflare.com/workers-ai/platform/errors/, read on
// January 2, 2027.
/** The account may not ask, or has nothing left for it. */
const CLOSED = ["3023", "3036", "3041", "5018", "5035"];
/** No room at the moment. Like those above, nobody got the photo, and it did cost nothing. */
const FULL = "3040";

/**
 * Cloudflare's own model, run by Cloudflare. It doesn't write: it only says how likely each answer is.
 * https://developers.cloudflare.com/ai/models/@cf/cloudflare/clef-2/, read on January 2, 2027.
 */
function clef({ id, model, price }) {
  const questions = Object.fromEntries(
    Object.entries(QUESTIONS_AND_TRAIL).map(([question, { ask, yes, no }]) => [
      question,
      { type: "noul", instructions: ask, criteria: { true: yes, false: no } },
    ]),
  );
  return {
    company: "Cloudflare",
    // An image has at most 1,024 tokens and 3 around it. Answers cost nothing.
    most: priceOf(price, 1027 + atMost(TASK, JSON.stringify(questions))),
    /** `tell` is only for measure.js, to say on the screen what went wrong. Nothing of it is ever kept or logged. */
    async ask(photo, { env, tell }) {
      let said;
      try {
        // No third part: that could send it through AI Gateway, which keeps what goes through.
        said = await env.AI.run(id, { model, state: TASK, images: [asUrl(photo)], questions });
      } catch (error) {
        tell?.(`${error?.message}`);
        // Only at the very front. Any other number in there says nothing, and least of all that it did cost nothing.
        const number = /^(?:\w*Error: )?(\d{4}): /.exec(error?.message)?.[1];
        const isClosed = CLOSED.includes(number);
        return { form: null, why: isClosed ? "closed" : "model", cost: isClosed || number === FULL ? 0 : null };
      }
      const answers = Object.entries(said?.answers ?? {});
      const tokens = said?.usage?.input_tokens;
      // Null unless they are counted: then nobody knows what it did cost, and it counts as the most it can.
      const cost = Number.isSafeInteger(tokens) && tokens > 0 ? priceOf(price, tokens) : null;
      // OpenRouter says that it can refuse a single question. Cloudflare doesn't say so. If it does, nobody knows what it saw.
      if (answers.some(([, answer]) => answer?.type === "refusal")) return { form: null, why: "refused", cost };
      // It says who has answered. Nobody else should, and then it doesn't count.
      if (said?.model !== model) return { form: null, cost };
      const chances = answers.map(([question, answer]) => [question, answer?.type === "noul" ? answer.noul : undefined]);
      return { form: readChances(Object.fromEntries(chances), LIMITS), cost };
    },
  };
}

// The price in dollars for a million tokens, from the price list of January 2, 2027 (MODELS.md).
export const MODELS = {
  "clef-2": clef({ id: "@cf/cloudflare/clef-2", model: "clef-2", price: 0.24 }),
};
