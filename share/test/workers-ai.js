// A made-up Workers AI for the tests. Clef 2 answers in the form that Cloudflare's documentation gives, and nothing leaves this computer.
import { REASONS } from "../photos/form.js";

export const good = { ...Object.fromEntries(REASONS.map((reason) => [reason, "no"])), trail: "yes" };

/** As Clef 2 answers. 2,000 tokens cost 480 millionths of a dollar. `more` changes the whole answer. */
export const chances = (form, { tokens = 2000, ...more } = {}) => ({
  model: "clef-2",
  answers: Object.fromEntries(Object.entries(form).map(([name, word]) => [name, { type: "noul", noul: { no: 0.01, unsure: 0.15, yes: 0.99 }[word] ?? word }])),
  usage: { input_tokens: tokens, output_tokens: 0 },
  ...more,
});

/** The limits as the secret has them (limits.js). The tests use the loosest there may be, and none that is really used. */
export const asSecret = (limits) => Object.entries(limits).map(([name, { no, yes }]) => `${name} ${no} ${yes}`).join(", ");

/** As it fails: with the number of its list of errors in front. */
export const fault = (number, text = "Invented") => Object.assign(new Error(`${number}: ${text}`), { name: "AiError" });
