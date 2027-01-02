// What leaves for Workers AI, and what counts as an answer. Workers AI is made up here: `pnpm test`.
import assert from "node:assert/strict";
import { beforeEach, test } from "node:test";
import { REASONS, TASK } from "../photos/form.js";
import { LOOSEST } from "../photos/limits.js";
import { MODELS } from "../photos/models.js";
import { jpeg } from "./jpeg.js";
import { chances, fault, good } from "./workers-ai.js";

const photo = jpeg();
let sent;
let reply;
beforeEach(() => (sent = []));
const env = {
  SPENDING: "something else",
  AI: {
    run: async (...all) => {
      sent.push(all);
      return reply();
    },
  },
};
const ask = (more) => MODELS["clef-2"].ask(photo, { env, limits: LOOSEST, ...more });
const fails = (error) => () => {
  throw error;
};

test("sends the picture and the questions to Clef 2 at Cloudflare, and nothing else", async () => {
  reply = () => chances(good);
  assert.deepEqual(await ask(), { form: good, cost: 480 });
  assert.equal(sent.length, 1);
  // The whole request, so that nothing can be added to it without changing this test. Without a third part, as that could name a gateway that keeps it.
  assert.equal(sent[0].length, 2);
  const [model, { questions, ...body }] = sent[0];
  assert.equal(model, "@cf/cloudflare/clef-2");
  assert.deepEqual(body, { model: "clef-2", state: TASK, images: [`data:image/jpeg;base64,${Buffer.from(photo).toString("base64")}`] });
  assert.deepEqual(Object.keys(questions), [...REASONS, "trail"]);
  for (const question of Object.values(questions)) {
    assert.deepEqual(Object.keys(question), ["type", "instructions", "criteria"]);
    assert.equal(question.type, "noul");
  }
});

test("stops the worst at a hint, and warns of everything that isn't clearly fine", async () => {
  const word = async (reason, chance) => {
    reply = () => chances({ ...good, [reason]: chance });
    return (await ask()).form[reason];
  };
  for (const reason of ["sexual", "violence", "hate", "child"]) {
    for (const [chance, expected] of [[0.05, "no"], [0.051, "unsure"], [0.29, "unsure"], [0.3, "yes"]]) assert.equal(await word(reason, chance), expected, `${reason} ${chance}`);
  }
  for (const reason of ["person", "plate", "home", "papers", "weapons", "advertising", "elsewhere"]) {
    for (const [chance, expected] of [[0.1, "no"], [0.11, "unsure"], [0.79, "unsure"], [0.8, "yes"]]) assert.equal(await word(reason, chance), expected, `${reason} ${chance}`);
  }
  for (const [chance, expected] of [[0.1, "no"], [0.69, "unsure"], [0.7, "yes"]]) assert.equal(await word("trail", chance), expected);
  // It goes by those that it is given, and without them there is no answer.
  reply = () => chances({ ...good, home: 0.06 });
  assert.equal((await ask({ limits: { ...LOOSEST, home: { no: 0.02, yes: 0.06 } } })).form.home, "yes");
  for (const limits of [{ ...LOOSEST, home: undefined }, {}]) assert.equal((await ask({ limits })).form, null);
});

test("takes only the whole form as an answer", async () => {
  const { child, ...short } = good;
  for (const form of [{}, short, { ...good, note: "yes" }, { ...good, child: 1.1 }, { ...good, child: "0.01" }, { ...good, child: null }]) {
    reply = () => chances(form);
    assert.equal((await ask()).form, null, JSON.stringify(form));
  }
  for (const strange of [undefined, {}, [], null, "fine", { answers: null }, { answers: "yes" }, { answers: { child: null } }, new ReadableStream()]) {
    reply = () => strange;
    assert.deepEqual(await ask(), { form: null, cost: null }, JSON.stringify(strange));
  }
  // Another kind of answer isn't one, even with a number in it.
  reply = () => {
    const said = chances(good);
    return { ...said, answers: { ...said.answers, sexual: { type: "score", noul: 0 } } };
  };
  assert.deepEqual(await ask(), { form: null, cost: 480 });
});

test("takes no answer of another model", async () => {
  for (const model of ["unexpected", "clef", "", null, undefined]) {
    reply = () => chances(good, { model });
    assert.deepEqual(await ask(), { form: null, cost: 480 }, `${model}`);
  }
});

test("takes a question that is refused as a photo that is refused", async () => {
  const said = chances(good);
  reply = () => ({ ...said, answers: { ...said.answers, sexual: { type: "refusal" } } });
  assert.deepEqual(await ask(), { form: null, why: "refused", cost: 480 });
});

test("tells apart why there is no answer, and never takes an unknown cost for nothing", async () => {
  for (const [error, why, cost] of [
    // The account may not ask, or has nothing left for it. And no room at the moment. Then nobody got the photo.
    ...[3023, 3036, 3041, 5018, 5035].map((number) => [fault(number), "closed", 0]),
    [fault(3040, "Capacity temporarily exceeded, please try again."), "model", 0],
    // Anything else: whether it cost something isn't known.
    ...[3003, 3006, 3007, 3008, 3030, 5004, 5006, 5007, 5028, 9999].map((number) => [fault(number), "model", null]),
    [new Error("AiError: 3036: You have used up your daily free allocation"), "closed", 0],
    // No number of an error, only some other one.
    [new Error("Took 3036 ms"), "model", null], [new Error("Failed after 3040: unknown result"), "model", null], [new Error("Error at 3036: again"), "model", null],
    [new Error("13040: Invented"), "model", null], [new Error(""), "model", null], [undefined, "model", null], ["3036", "model", null],
  ]) {
    reply = fails(error);
    assert.deepEqual(await ask(), { form: null, why, cost }, `${error?.message}`);
  }
  // Without the binding it asks nobody.
  assert.deepEqual(await ask({ env: {} }), { form: null, why: "model", cost: null });
});

test("goes by the tokens that are counted, and doesn't know the cost when they aren't", async () => {
  for (const [tokens, cost] of [[1, 1], [2107, 506]]) {
    reply = () => chances(good, { tokens });
    assert.deepEqual(await ask(), { form: good, cost });
  }
  for (const input_tokens of [null, undefined, "", "2000", 0, -1, 1.5, [], true]) {
    reply = () => chances(good, { usage: { input_tokens } });
    assert.deepEqual(await ask(), { form: good, cost: null }, JSON.stringify(input_tokens));
  }
  reply = () => chances(good, { usage: undefined });
  assert.deepEqual(await ask(), { form: good, cost: null });
});

test("tells what went wrong only to who asks for it", async () => {
  reply = fails(fault(3040));
  const heard = [];
  await ask({ tell: (text) => heard.push(text) });
  assert.deepEqual(heard, ["3040: Invented"]);
});

test("names everybody who gets the photo, and what it can cost at most", () => {
  assert.deepEqual(Object.entries(MODELS).map(([name, { company }]) => [name, company]), [["clef-2", "Cloudflare"]]);
  const { most } = MODELS["clef-2"];
  // The 13 photos came to 400 to 520.
  assert.ok(Number.isSafeInteger(most) && most > 600 && most < 1000, `${most}`);
});
