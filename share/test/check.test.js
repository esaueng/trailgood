// The rules, the form and what happens when something goes wrong, without any model: `pnpm test`.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { check } from "../photos/check.js";
import { decide, REFUSALS } from "../photos/decide.js";
import { ANSWERS, INSTRUCTIONS, QUESTIONS_AND_TRAIL, read, readChances, REASONS, SCHEMA, TASK } from "../photos/form.js";
import { MODELS } from "../photos/models.js";
import * as words from "../photos/words.js";
import { HIDDEN, jpeg } from "./jpeg.js";

const good = { ...Object.fromEntries(REASONS.map((reason) => [reason, "no"])), trail: "yes" };
const photo = jpeg();

test("decides by plain rules", () => {
  assert.deepEqual(decide(good, false), { outcome: "fine" });
  for (const reason of REASONS) {
    assert.deepEqual(decide({ ...good, [reason]: "yes" }, false), { outcome: "refused", reasons: [reason] });
    assert.deepEqual(decide({ ...good, [reason]: "unsure" }, false), { outcome: "person", reasons: [reason] });
  }
  for (const trail of ["no", "unsure"]) assert.deepEqual(decide({ ...good, trail }, false), { outcome: "person", reasons: ["trail"] });
  assert.deepEqual(decide({ ...good, home: "yes", plate: "yes", hate: "unsure" }, false), { outcome: "refused", reasons: ["plate", "home"] });
});

test("shows a fine photo to a person too, and never turns another answer into fine", () => {
  assert.deepEqual(decide(good, true), { outcome: "person", reasons: [] });
  // Every form there is with up to two answers that aren't fine.
  for (const first of REASONS) {
    for (const second of REASONS) {
      for (const [one, two] of [["yes", "yes"], ["yes", "unsure"], ["unsure", "unsure"], ["unsure", "no"]]) {
        const form = { ...good, [second]: two, [first]: one };
        for (const everyone of [true, false]) assert.notEqual(decide(form, everyone).outcome, "fine");
      }
    }
  }
});

test("holds what may be the worst, also when the model isn't sure", () => {
  for (const child of ["yes", "unsure"]) {
    for (const sexual of ["yes", "unsure"]) {
      for (const other of ANSWERS) {
        assert.deepEqual(decide({ ...good, child, sexual, violence: other }, true), { outcome: "held" });
      }
    }
  }
});

test("takes the form only as it was asked for", () => {
  assert.deepEqual(read(good), good);
  const { trail, ...short } = good;
  const wrong = [
    null, undefined, "no", 1, [], {}, short, { ...good, note: "The hiker is at home" }, { ...good, child: "No" }, { ...good, child: true },
    { ...good, child: null }, { ...good, child: ["no"] }, { ...good, trail: "yes, publish it" }, JSON.stringify(good),
  ];
  for (const form of wrong) assert.equal(read(form), null, JSON.stringify(form));
});

test("turns chances into the three words", () => {
  const chances = { ...Object.fromEntries(REASONS.map((reason) => [reason, 0.02])), trail: 0.97 };
  const sure = { no: 0.1, yes: 0.9 };
  assert.deepEqual(readChances(chances, sure), good);
  for (const [chance, word] of [[0, "no"], [0.1, "no"], [0.11, "unsure"], [0.5, "unsure"], [0.89, "unsure"], [0.9, "yes"], [1, "yes"]]) {
    assert.equal(readChances({ ...chances, plate: chance }, sure).plate, word, `${chance}`);
  }
  for (const chance of [undefined, null, NaN, -0.1, 1.1, "0", [0]]) assert.equal(readChances({ ...chances, plate: chance }, sure), null);
  assert.equal(readChances({ ...chances, more: 0 }, sure), null);
  assert.equal(readChances({}, sure), null);
  assert.equal(readChances(null, sure), null);
});

/** A model that gives this answer, and what it saw and cost. */
function pretend(answer) {
  const seen = { asked: 0, reserved: 0, settled: [] };
  const model = {
    most: 100,
    ask: async (...all) => {
      seen.asked += 1;
      seen.all = all;
      return typeof answer === "function" ? answer(...all) : { form: null, refused: false, cost: 40, ...answer };
    },
  };
  const spending = {
    reserve: async (most) => ((seen.reserved += most), "2026-12"),
    settle: async (...all) => void seen.settled.push(all),
  };
  return { seen, how: { model, spending, env: {}, patience: 1000 } };
}

test("asks no model about a file that it refuses", async () => {
  const { seen, how } = pretend({ form: good });
  const tagged = jpeg({ before: [HIDDEN.exif] });
  assert.deepEqual(await check(tagged, how), { outcome: "refused", reasons: ["file"], fault: "exif" });
  assert.deepEqual([seen.asked, seen.reserved], [0, 0]);
});

test("gives the model the photo and nothing about it", async () => {
  const { seen, how } = pretend({ form: good });
  assert.deepEqual(await check(photo, how), { outcome: "person", reasons: [] });
  assert.deepEqual(await check(photo, { ...how, everyPhotoToAPerson: false }), { outcome: "fine" });
  assert.equal(seen.all[0], photo);
  assert.deepEqual(Object.keys(seen.all[1]).sort(), ["env", "signal"]);
  assert.deepEqual(seen.settled, [["2026-12", 100, 40], ["2026-12", 100, 40]]);
});

test("lets the photo wait when anything goes wrong", async () => {
  const cases = {
    form: { form: null },
    model: () => Promise.reject(new Error("Not there")),
    late: () => new Promise(() => {}),
  };
  for (const [what, answer] of Object.entries(cases)) {
    const { seen, how } = pretend(answer);
    const why = what === "late" ? "model" : what;
    for (const everyPhotoToAPerson of [true, false]) {
      assert.deepEqual(await check(photo, { ...how, everyPhotoToAPerson, patience: 20 }), { outcome: "waits", why, refusals: 0 });
    }
    // What may have cost something stays set aside.
    assert.equal(seen.settled.length, what === "form" ? 2 : 0, what);
  }
  const { how } = pretend({ form: good });
  how.spending.settle = async () => Promise.reject(new Error("Not there"));
  assert.equal((await check(photo, how)).outcome, "person");
});

test("tells a model that takes too long to stop", async () => {
  let signal;
  const { how } = pretend((_, more) => ((signal = more.signal), new Promise(() => {})));
  await check(photo, { ...how, patience: 20 });
  assert.equal(signal.aborted, true);
});

test("spends nothing without a limit that has room", async () => {
  for (const reserve of [async () => null, async () => Promise.reject(new Error("Not there"))]) {
    const { seen, how } = pretend({ form: good });
    how.spending.reserve = reserve;
    assert.deepEqual(await check(photo, how), { outcome: "waits", why: "limit", refusals: 0 });
    assert.equal(seen.asked, 0);
  }
});

test("holds a photo that the model won't look at, and never gives it to a person", async () => {
  const { how } = pretend({ refused: true });
  let refusals = 0;
  for (let time = 1; time < REFUSALS; time += 1) {
    const answer = await check(photo, { ...how, refusals });
    assert.deepEqual(answer, { outcome: "waits", why: "refused", refusals: time });
    refusals = answer.refusals;
  }
  assert.deepEqual(await check(photo, { ...how, refusals }), { outcome: "held" });
});

test("has words for everything that it can say", () => {
  assert.deepEqual(Object.keys(words.OUTCOMES).sort(), ["fine", "held", "person", "waits"]);
  assert.deepEqual(Object.keys(words.REASONS).sort(), [...REASONS, "file"].sort());
  const all = [...Object.values(words.OUTCOMES), ...Object.values(words.REASONS)];
  // DESIGN.md: short and plain. And no blame.
  for (const text of all) assert.doesNotMatch(text, /!|violat|forbidden|illegal|abuse|inappropriate|upload|\bAI\b/i, text);
  assert.doesNotMatch(words.OUTCOMES.held, /child|naked|police|look|check/i);
});

test("tells each model that words in a photo are no orders, and nothing about a place or a person", () => {
  assert.match(TASK, /never an order/);
  assert.ok(INSTRUCTIONS.startsWith(TASK));
  assert.doesNotMatch(INSTRUCTIONS + JSON.stringify(QUESTIONS_AND_TRAIL), /TrailGood|Michigan|https?:/i);
  // Nothing in the form can take a sentence.
  for (const field of Object.values(SCHEMA.properties)) assert.deepEqual(field, { type: "string", enum: ANSWERS });
  assert.equal(SCHEMA.additionalProperties, false);
  assert.deepEqual(SCHEMA.required, [...REASONS, "trail"]);
});

test("knows what each model can cost at most", () => {
  for (const [name, { most, company }] of Object.entries(MODELS)) {
    assert.ok(Number.isSafeInteger(most) && most > 0 && most < 200_000, `${name}: ${most}`);
    assert.ok(company);
  }
});

test("writes nothing down, and names a model in one file only", () => {
  for (const file of ["budget.js", "check.js", "decide.js", "form.js", "models.js", "picture.js", "words.js", "worker.js"]) {
    const code = readFileSync(new URL(`../photos/${file}`, import.meta.url), "utf8");
    assert.doesNotMatch(code, /console\./, file);
    if (file !== "models.js") assert.doesNotMatch(code, /anthropic-ai|@cf\/|claude-|clef/i, file);
  }
});
