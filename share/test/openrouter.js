// A made-up OpenRouter for the tests. The answers have the form that its documentation gives, and nothing leaves this computer.
import { REASONS } from "../photos/form.js";

export const good = { ...Object.fromEntries(REASONS.map((reason) => [reason, "no"])), trail: "yes" };

/** As Clef 2 answers at /decisions. The cost is in dollars. */
export const chances = (form, { cost = 0.000432, ...more } = {}) =>
  Response.json({
    id: "gen-dec-invented",
    model: "cloudflare/clef-2",
    provider: "Cloudflare",
    answers: Object.fromEntries(
      Object.entries(form).map(([name, word]) => [name, { type: "noul", noul: { no: 0.01, unsure: 0.5, yes: 0.99 }[word] }]),
    ),
    usage: { input_tokens: 1800, output_tokens: 0, cost },
    ...more,
  });

/** As Claude answers at /chat/completions. `choice` changes the only choice, and `more` the whole answer. */
export const message = (form, choice = {}, more = {}) =>
  Response.json({
    id: "gen-invented",
    object: "chat.completion",
    model: "anthropic/claude-haiku-5.5",
    provider: "Google",
    choices: [
      {
        index: 0,
        finish_reason: "stop",
        native_finish_reason: "end_turn",
        message: { role: "assistant", content: typeof form === "string" ? form : JSON.stringify(form), refusal: null },
        ...choice,
      },
    ],
    usage: { prompt_tokens: 2500, completion_tokens: 300, total_tokens: 2800, cost: 0.0004 },
    ...more,
  });

export const fault = (code, metadata, status = code) =>
  Response.json({ error: { code, message: "Invented", ...(metadata && { metadata }) } }, { status });
