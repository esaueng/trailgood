// What leaves for OpenRouter, and what counts as an answer. OpenRouter is made up here: `pnpm test`.
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { afterEach, beforeEach, test } from "node:test";
import { REASONS, SCHEMA, TASK } from "../photos/form.js";
import { MODELS } from "../photos/models.js";
import { jpeg } from "./jpeg.js";
import { chances, fault, good, message } from "./openrouter.js";

const photo = jpeg();
const picture = { type: "image_url", image_url: { url: `data:image/jpeg;base64,${Buffer.from(photo).toString("base64")}` } };
const env = { OPENROUTER_API_KEY: "not-a-key", SPENDING: "something else" };
const real = globalThis.fetch;
let sent;
let reply;
beforeEach(() => {
  sent = [];
  globalThis.fetch = async (url, how) => {
    sent.push({ url, how });
    return reply();
  };
});
afterEach(() => (globalThis.fetch = real));

const both = [["clef-2", chances], ["claude-haiku-5-5", message]];
const ask = (name, more) => MODELS[name].ask(photo, { env, signal: AbortSignal.timeout(5000), ...more });

/** The whole request, so that nothing can be added to it without changing this test. */
function theOne(url) {
  assert.equal(sent.length, 1);
  assert.equal(sent[0].url, url);
  const { signal, body, ...how } = sent[0].how;
  assert.ok(signal instanceof AbortSignal);
  assert.deepEqual(how, {
    method: "POST",
    headers: { Authorization: "Bearer not-a-key", "Content-Type": "application/json" },
    redirect: "manual",
  });
  return JSON.parse(body);
}

test("sends Clef the picture and the questions, for Cloudflare only and without keeping them", async () => {
  reply = () => chances(good);
  assert.deepEqual(await ask("clef-2"), { form: good, cost: 432 });
  const { questions, ...body } = theOne("https://openrouter.ai/api/v1/decisions");
  assert.deepEqual(body, {
    model: "cloudflare/clef-2",
    state: [TASK, picture],
    provider: { only: ["cloudflare"], allow_fallbacks: false, zdr: true, data_collection: "deny" },
  });
  assert.deepEqual(Object.keys(questions), [...REASONS, "trail"]);
  for (const question of Object.values(questions)) {
    assert.deepEqual(Object.keys(question), ["type", "instructions", "criteria"]);
    assert.equal(question.type, "noul");
  }
  // Clef reads about 2,000 tokens of text there and drops the rest without a word.
  assert.ok(TASK.length / 2 < 2000);
});

test("sends Claude the picture and the form, for Google only and without keeping them", async () => {
  reply = () => message(good);
  assert.deepEqual(await ask("claude-haiku-5-5"), { form: good, cost: 400 });
  const { messages, ...body } = theOne("https://openrouter.ai/api/v1/chat/completions");
  assert.deepEqual(body, {
    model: "anthropic/claude-haiku-5.5",
    max_tokens: 4096,
    reasoning: { effort: "low", exclude: true },
    response_format: { type: "json_schema", json_schema: { name: "form", strict: true, schema: SCHEMA } },
    provider: { only: ["google-vertex/global"], allow_fallbacks: false, zdr: true, data_collection: "deny", require_parameters: true },
  });
  assert.deepEqual(messages.map(({ role }) => role), ["system", "user"]);
  assert.deepEqual(messages[1].content, [{ type: "text", text: "Fill in the form for this photo." }, picture]);
});

for (const [name, answer] of both) {
  test(`${name}: takes only the whole form as an answer`, async () => {
    const { child, ...short } = good;
    for (const form of [{}, short, { ...good, note: "yes" }]) {
      reply = () => answer(form);
      assert.equal((await ask(name)).form, null);
    }
    for (const strange of [{}, [], null, "fine", { answers: null }, { answers: "yes" }, { choices: {} }, { choices: [null] }, { answers: { child: null } }]) {
      reply = () => Response.json(strange);
      const { form, why, cost } = await ask(name);
      assert.deepEqual([form, why, cost], [null, undefined, null], JSON.stringify(strange));
    }
  });

  test(`${name}: fails when the answer can't be read, is too long or leads elsewhere`, async () => {
    for (const text of ["", "<html>", '{"answers":']) {
      reply = () => new Response(text);
      await assert.rejects(ask(name));
    }
    let given = 0;
    reply = () => new Response(new ReadableStream({ pull: (to) => ((given += 1), to.enqueue(new Uint8Array(10_000).fill(32))) }));
    await assert.rejects(ask(name));
    // The rest isn't even fetched.
    assert.ok(given < 20, `${given}`);
    sent.length = 0;
    reply = () => new Response(null, { status: 307, headers: { Location: "https://example.com/" } });
    assert.deepEqual(await ask(name), { form: null, why: "model", cost: null });
    assert.equal(sent.length, 1);
  });

  test(`${name}: tells apart who says no`, async () => {
    const cases = [
      // Something about the request, or nobody there. Whether it cost something isn't known.
      ...[400, 408, 413, 422, 429, 500, 502, 503, 524, 529].map((status) => [status, undefined, "model", null]),
      // No company keeps to the conditions, so the photo went to none.
      [404, undefined, "model", 0],
      [401, undefined, "closed", 0],
      [402, { limit_source: "openrouter_credits" }, "closed", 0],
      [403, { limit_source: "openrouter_key_limit" }, "closed", 0],
      // Not explained, so maybe about the photo.
      [403, undefined, "closed", null],
      [403, { error_type: "permission_denied" }, "closed", null],
      [403, { error_type: "refusal" }, "refused", null],
      [403, { error_type: "content_policy_violation" }, "refused", null],
      [403, { reasons: ["sexual"], flagged_input: "…" }, "refused", null],
    ];
    for (const [status, about, why, cost] of cases) {
      // As the status, or inside of an answer that looks fine.
      for (const outside of [status, 200]) {
        reply = () => fault(status, about, outside);
        assert.deepEqual(await ask(name), { form: null, why, cost }, `${status} as ${outside}`);
      }
      reply = () => Response.json({ choices: [{ error: { code: status, metadata: about } }] });
      assert.equal((await ask(name)).why, why);
    }
    reply = () => new Response("<html>Bad gateway</html>", { status: 502 });
    assert.equal((await ask(name)).why, "model");
  });

  test(`${name}: goes by the cost that OpenRouter names, and by the prices otherwise`, async () => {
    const tokens = { input_tokens: 2000, prompt_tokens: 2000, completion_tokens: 100 };
    const costs = [
      [0.000123, 123], [0.0001234, 124], [0, 0], [undefined, name === "clef-2" ? 480 : 250], [-1, null], ["1", name === "clef-2" ? 480 : 250],
    ];
    for (const [cost, expected] of costs) {
      reply = () => answer(good, ...(name === "clef-2" ? [{ usage: { ...tokens, cost } }] : [{}, { usage: { ...tokens, cost } }]));
      const said = (await ask(name)).cost;
      // A nonsense amount doesn't count: then the prices do.
      assert.equal(said, expected ?? (name === "clef-2" ? 480 : 250), `${cost}`);
    }
    reply = () => (name === "clef-2" ? chances(good, { usage: undefined }) : message(good, {}, { usage: undefined }));
    assert.deepEqual(await ask(name), { form: good, cost: null });
  });

  test(`${name}: doesn't know the cost when the tokens aren't counted, and never takes it for nothing`, async () => {
    const named = name === "clef-2" ? ["input_tokens"] : ["prompt_tokens", "completion_tokens"];
    for (const missing of named) {
      for (const strange of [null, undefined, "", "2000", -1, 1.5, [], true, ...(missing === "completion_tokens" ? [] : [0])]) {
        const usage = { input_tokens: 2000, prompt_tokens: 2000, completion_tokens: 100, [missing]: strange };
        reply = () => (name === "clef-2" ? chances(good, { usage }) : message(good, {}, { usage }));
        assert.deepEqual(await ask(name), { form: good, cost: null }, `${missing}: ${JSON.stringify(strange)}`);
      }
    }
  });

  test(`${name}: tells what went wrong only to who asks for it`, async () => {
    reply = () => fault(404);
    const heard = [];
    await ask(name, { tell: (text) => heard.push(text) });
    assert.deepEqual(heard, ["404 Invented"]);
  });
}

test("takes a question that Clef refuses as a photo that it refuses", async () => {
  const all = Object.fromEntries(Object.keys(good).map((name) => [name, { type: "noul", noul: name === "trail" ? 1 : 0 }]));
  reply = () => chances({}, { answers: { ...all, sexual: { type: "refusal" } } });
  assert.deepEqual(await ask("clef-2"), { form: null, why: "refused", cost: 432 });
  // Another kind of answer isn't one, even with a number in it.
  reply = () => chances({}, { answers: { ...all, sexual: { type: "score", noul: 0 } } });
  assert.deepEqual(await ask("clef-2"), { form: null, cost: 432 });
});

test("takes no answer of Claude that is cut off, refused or more than the form", async () => {
  const text = JSON.stringify(good);
  for (const wrong of ["The photo is fine.", `${text}${text}`, text.slice(0, -1), ""]) {
    reply = () => message(wrong);
    assert.deepEqual(await ask("claude-haiku-5-5"), { form: null, cost: 400 });
  }
  for (const finish_reason of ["length", "tool_calls", "error", null, "something new"]) {
    reply = () => message(good, { finish_reason });
    assert.deepEqual(await ask("claude-haiku-5-5"), { form: null, cost: 400 });
  }
  const choices = Array(2).fill({ finish_reason: "stop", message: { content: text } });
  reply = () => message(good, {}, { choices });
  assert.equal((await ask("claude-haiku-5-5")).form, null);
  for (const refusal of [{ finish_reason: "content_filter" }, { message: { content: text, refusal: "I can't look at this." } }]) {
    reply = () => message(good, refusal);
    assert.deepEqual(await ask("claude-haiku-5-5"), { form: null, why: "refused", cost: 400 });
  }
});

test("names everybody who gets the photo, and what it can cost at most", () => {
  assert.deepEqual(Object.values(MODELS).map(({ company }) => company), ["OpenRouter and Cloudflare", "OpenRouter and Google"]);
  for (const [name, { most }] of Object.entries(MODELS)) assert.ok(Number.isSafeInteger(most) && most > 400 && most < 6000, `${name}: ${most}`);
});

test("doesn't follow to another address, with the real way to send", async () => {
  const reached = [];
  const server = createServer((request, response) => {
    reached.push([request.url, request.headers]);
    request.resume();
    response.writeHead(308, { Location: "/elsewhere" }).end();
  });
  await new Promise((ready) => server.listen(0, "127.0.0.1", ready));
  try {
    const { port } = server.address();
    globalThis.fetch = (url, how) => real(url.replace("https://openrouter.ai", `http://127.0.0.1:${port}`), how);
    for (const [name] of both) assert.equal((await ask(name)).why, "model");
    assert.deepEqual(reached.map(([url]) => url), ["/api/v1/decisions", "/api/v1/chat/completions"]);
    for (const [, headers] of reached) assert.doesNotMatch(Object.keys(headers).join(), /referer|title|cookie|user-id|session/i);
  } finally {
    server.close();
  }
});
