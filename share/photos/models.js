// The models that can look at a photo. This is the only file that knows any of them. In wrangler.jsonc, MODEL picks the one that is
// asked, and BACKUP the one for when it gives no answer. Each has the same small interface:
//
//   company          who gets the photo, all of them. The app has to name them before the first photo goes there.
//   most             what asking once can cost at most, in millionths of a dollar
//   ask(photo, …)    { form, why, cost }. The form is null when it isn't filled in as asked, and the cost when it isn't known.
//                    `why`, if there can't be a form: "refused", "closed" or "model" (check.js).
//
// A model gets the picture and the questions, and nothing else. There is nothing else here to give it.
//
// Both are asked through OpenRouter. https://openrouter.ai/docs/guides/features/zdr and
// …/guides/routing/provider-selection, read on December 28, 2026.
import { INSTRUCTIONS, QUESTIONS_AND_TRAIL, read, readChances, SCHEMA, TASK } from "./form.js";
import { PICTURE } from "./picture.js";

const OPENROUTER = "https://openrouter.ai/api/v1/";
/** Bytes. An answer has about 3,000. */
const LONGEST_ANSWER = 100_000;

/** Who may get the photo from OpenRouter: this one only, and only without keeping it or learning from it. Otherwise nobody. */
const onlyTo = (company) => ({ only: [company], allow_fallbacks: false, zdr: true, data_collection: "deny" });

/** Dollars for a million tokens are millionths of a dollar for one. */
const priceOf = (price, tokensIn, tokensOut) => whole(tokensIn * price.in + tokensOut * price.out);
/** Null for whatever isn't an amount of money. */
const whole = (millionths) => (Number.isFinite(millionths) && millionths >= 0 ? Math.ceil(millionths) : null);
/** The price of an answer by its tokens. Null unless both are counted: then nobody knows what it did cost, and it counts as the most it can. */
const priceBy = (price, tokensIn, tokensOut) =>
  Number.isSafeInteger(tokensIn) && tokensIn > 0 && Number.isSafeInteger(tokensOut) && tokensOut >= 0 ? priceOf(price, tokensIn, tokensOut) : null;
/** What OpenRouter says that it did cost, in dollars. The last digits of such a number can be off. */
const costOf = (usage) => (typeof usage?.cost === "number" ? whole(Number((usage.cost * 1e6).toFixed(3))) : null);
/** More than any text here has: usual are three to four letters to a token. */
const atMost = (...texts) => texts.join("").length / 2;

const asUrl = (photo) => {
  let binary = "";
  for (let at = 0; at < photo.length; at += 0x8000) binary += String.fromCharCode(...photo.subarray(at, at + 0x8000));
  return { type: "image_url", image_url: { url: `data:image/jpeg;base64,${btoa(binary)}` } };
};

/**
 * Sends it, and gives { answer }, or { why, cost } when OpenRouter says that there is none. It fails when nothing useful comes back.
 * `tell` is only for measure.js, to say on the screen what went wrong. Nothing of it is ever kept or logged.
 */
async function post(path, body, { env, signal, tell }) {
  const response = await fetch(OPENROUTER + path, {
    method: "POST",
    // Nothing about the app, and nothing about whoever sent the photo. Cloudflare adds CF-Worker, with a website of the account.
    headers: { Authorization: `Bearer ${env.OPENROUTER_API_KEY}`, "Content-Type": "application/json" },
    body: JSON.stringify(body),
    // To another address the photo doesn't go.
    redirect: "manual",
    signal,
  });
  let answer;
  try {
    answer = JSON.parse(await textOf(response));
  } catch (error) {
    if (response.ok) throw error;
  }
  // Some faults come with a 200.
  const error = answer?.error ?? answer?.choices?.[0]?.error;
  if (response.ok && !error) return { answer };
  const status = response.ok ? Number(error.code) : response.status;
  tell?.(`${status} ${error?.message ?? ""}`.trim());
  return problem(status, error?.metadata);
}

/** https://openrouter.ai/docs/api_reference/errors-and-debugging, read on December 28, 2026. */
function problem(status, about) {
  if (status === 403) {
    if (["refusal", "content_policy_violation"].includes(about?.error_type) || Array.isArray(about?.reasons)) {
      return { why: "refused", cost: null };
    }
    // The limit of the key, or a rule of the account. Or something that OpenRouter doesn't explain, and that could be about the
    // photo: so it goes to nobody else.
    return { why: "closed", cost: about?.limit_source ? 0 : null };
  }
  // No valid key, or no money.
  if (status === 401 || status === 402) return { why: "closed", cost: 0 };
  // With 404 there is no company that keeps to the conditions, so it went to nobody.
  return { why: "model", cost: status === 404 ? 0 : null };
}

/** The text of an answer, but not more than it can sensibly have. */
async function textOf(response) {
  const decoder = new TextDecoder();
  let text = "";
  let length = 0;
  for await (const part of response.body ?? []) {
    length += part.length;
    // Leaving the loop also stops the rest from coming.
    if (length > LONGEST_ANSWER) throw new Error("Too long");
    text += decoder.decode(part, { stream: true });
  }
  return text + decoder.decode();
}

// Cloudflare's own model. It doesn't write: it only says how likely each answer is.
// https://openrouter.ai/docs/guides/features/decisions and …/guides/community/multimodal-decisions, read on December 28, 2026.
function clef({ id, price }) {
  const questions = Object.fromEntries(
    Object.entries(QUESTIONS_AND_TRAIL).map(([question, { ask, yes, no }]) => [
      question,
      { type: "noul", instructions: ask, criteria: { true: yes, false: no } },
    ]),
  );
  // Up to 0.1 is a no and from 0.9 a yes. A guess until it is measured with real photos (README.md).
  const sure = { no: 0.1, yes: 0.9 };
  return {
    company: "OpenRouter and Cloudflare",
    // An image has at most 1,024 tokens and 3 around it. Answers cost nothing.
    most: priceOf(price, 1027 + atMost(TASK, JSON.stringify(questions)), 0),
    async ask(photo, how) {
      const body = { model: id, state: [TASK, asUrl(photo)], questions, provider: onlyTo("cloudflare") };
      const { answer, why, cost } = await post("decisions", body, how);
      if (why) return { form: null, why, cost };
      const answers = Object.entries(answer?.answers ?? {});
      const chances = answers.map(([question, said]) => [question, said?.type === "noul" ? said.noul : undefined]);
      return {
        form: readChances(Object.fromEntries(chances), sure),
        // It can refuse a single question. Then nobody knows what it saw.
        ...(answers.some(([, said]) => said?.type === "refusal") && { form: null, why: "refused" }),
        cost: costOf(answer?.usage) ?? priceBy(price, answer?.usage?.input_tokens, 0),
      };
    },
  };
}

// Claude, at Google. https://openrouter.ai/docs/guides/features/structured-outputs and …/guides/best-practices/reasoning-tokens,
// read on December 28, 2026.
function claude({ id, price }) {
  // Room to think and for the form. With less the form can be cut off.
  const longest = 4096;
  // One token for each 28 px.
  const picture = Math.ceil(PICTURE.longest / 28) ** 2;
  return {
    company: "OpenRouter and Google",
    most: priceOf(price, picture + 1000 + atMost(INSTRUCTIONS, JSON.stringify(SCHEMA)), longest),
    async ask(photo, how) {
      const body = {
        model: id,
        max_tokens: longest,
        messages: [
          { role: "system", content: INSTRUCTIONS },
          { role: "user", content: [{ type: "text", text: "Fill in the form for this photo." }, asUrl(photo)] },
        ],
        // It thinks a little, and doesn't say what.
        reasoning: { effort: "low", exclude: true },
        response_format: { type: "json_schema", json_schema: { name: "form", strict: true, schema: SCHEMA } },
        // Only a company where the answer has to follow the form.
        provider: { ...onlyTo("google-vertex/global"), require_parameters: true },
      };
      const { answer, why, cost } = await post("chat/completions", body, how);
      if (why) return { form: null, why, cost };
      const choice = answer?.choices?.length === 1 ? answer.choices[0] : undefined;
      const refused = choice?.finish_reason === "content_filter" || Boolean(choice?.message?.refusal);
      return {
        // The form only counts when the model came to its end. Otherwise it is cut off, or isn't the form.
        form: !refused && choice?.finish_reason === "stop" ? parsed(choice.message?.content) : null,
        ...(refused && { why: "refused" }),
        cost: costOf(answer?.usage) ?? priceBy(price, answer?.usage?.prompt_tokens, answer?.usage?.completion_tokens),
      };
    },
  };
}

function parsed(text) {
  try {
    return read(JSON.parse(text));
  } catch {
    return null;
  }
}

// Prices in dollars for a million tokens, from the price lists of December 28, 2026 (MODELS.md).
export const MODELS = {
  "clef-2": clef({ id: "cloudflare/clef-2", price: { in: 0.24, out: 0 } }),
  "claude-haiku-5-5": claude({ id: "anthropic/claude-haiku-5.5", price: { in: 0.1, out: 0.5 } }),
};
