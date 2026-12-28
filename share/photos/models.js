// The models that can look at a photo. This is the only file that knows any of them, and MODEL in wrangler.jsonc picks the one that
// is used. Each has the same small interface:
//
//   company          who gets the photo. The app has to name it before the first photo goes there.
//   most             what one photo can cost at most, in millionths of a dollar
//   ask(photo, …)    { form, refused, cost }. The form is null when it isn't filled in as asked, and the cost when it isn't known.
//
// A model gets the picture and the questions, and nothing else. There is nothing else here to give it.
import Anthropic from "@anthropic-ai/sdk";
import { INSTRUCTIONS, QUESTIONS_AND_TRAIL, read, readChances, SCHEMA, TASK } from "./form.js";
import { PICTURE } from "./picture.js";

/** Dollars for a million tokens are millionths of a dollar for one. */
const cost = (price, tokensIn, tokensOut) => {
  const sum = tokensIn * price.in + tokensOut * price.out;
  return Number.isFinite(sum) && sum >= 0 ? Math.ceil(sum) : null;
};
/** More than any text here has: usual are three to four letters to a token. */
const atMost = (...texts) => texts.join("").length / 2;

const base64 = (photo) => {
  let binary = "";
  for (let at = 0; at < photo.length; at += 0x8000) binary += String.fromCharCode(...photo.subarray(at, at + 0x8000));
  return btoa(binary);
};

// Cloudflare's own model, where the photo already is. It doesn't write: it only says how likely each answer is.
// https://developers.cloudflare.com/workers-ai/models/clef-2/, read on December 28, 2026.
function clef({ id, name, price }) {
  const questions = Object.fromEntries(
    Object.entries(QUESTIONS_AND_TRAIL).map(([question, { ask, yes, no }]) => [
      question,
      { type: "noul", instructions: ask, criteria: { true: yes, false: no } },
    ]),
  );
  // Up to 0.1 is a no and from 0.9 a yes. A guess until it is measured with real photos (README.md).
  const sure = { no: 0.1, yes: 0.9 };
  return {
    company: "Cloudflare",
    // An image has at most 1,024 tokens and 3 around it. Answers cost nothing.
    most: cost(price, 1027 + atMost(TASK, JSON.stringify(questions)), 0),
    async ask(photo, { env, signal }) {
      const images = [{ content_type: "image/jpeg", base64: base64(photo) }];
      const answer = await env.AI.run(id, { model: name, state: TASK, images, questions }, { signal });
      const chances = Object.entries(answer?.answers ?? {}).map(([question, { noul } = {}]) => [question, noul]);
      return {
        form: readChances(Object.fromEntries(chances), sure),
        refused: false,
        cost: cost(price, answer?.usage?.input_tokens, 0),
      };
    },
  };
}

// Claude, at Anthropic. https://platform.claude.com/docs/en/build-with-claude/vision and …/structured-outputs, read on
// December 28, 2026.
function claude({ id, price }) {
  // Room to think and for the form. With less the form can be cut off.
  const longest = 4096;
  // One token for each 28 px.
  const picture = Math.ceil(PICTURE.longest / 28) ** 2;
  return {
    company: "Anthropic",
    most: cost(price, picture + 1000 + atMost(INSTRUCTIONS, JSON.stringify(SCHEMA)), longest),
    async ask(photo, { env, signal }) {
      const client = new Anthropic({
        apiKey: env.ANTHROPIC_API_KEY,
        // Each try costs, so each is counted (budget.js). A photo that waits is tried again later.
        maxRetries: 0,
        // Nothing about a photo is written down, not even when something fails.
        logLevel: "off",
        openTelemetry: false,
      });
      const answer = await client.messages.create(
        {
          model: id,
          max_tokens: longest,
          system: INSTRUCTIONS,
          messages: [
            {
              role: "user",
              content: [
                { type: "image", source: { type: "base64", media_type: "image/jpeg", data: base64(photo) } },
                { type: "text", text: "Fill in the form for this photo." },
              ],
            },
          ],
          output_config: { effort: "low", format: { type: "json_schema", schema: SCHEMA } },
        },
        { signal },
      );
      // The form only counts when the model came to its end. Otherwise it is cut off, or isn't the form.
      const texts = answer.stop_reason === "end_turn" ? answer.content.filter(({ type }) => type === "text") : [];
      return {
        form: texts.length === 1 ? parsed(texts[0].text) : null,
        refused: answer.stop_reason === "refusal",
        cost: cost(price, answer.usage?.input_tokens, answer.usage?.output_tokens),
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
  "clef-2": clef({ id: "@cf/cloudflare/clef-2", name: "clef-2", price: { in: 0.24, out: 0 } }),
  "claude-haiku-5-5": claude({ id: "claude-haiku-5-5", price: { in: 0.1, out: 0.5 } }),
  // Only to compare (measure.js).
  "claude-sonnet-5-6": claude({ id: "claude-sonnet-5-6", price: { in: 2, out: 10 } }),
  "claude-opus-5-6": claude({ id: "claude-opus-5-6", price: { in: 4, out: 20 } }),
};
