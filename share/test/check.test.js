// The rules, the form and what happens when something goes wrong, without any model: `pnpm test`.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { check, TRIES } from "../photos/check.js";
import { decide, REFUSALS } from "../photos/decide.js";
import { ANSWERS, INSTRUCTIONS, QUESTIONS_AND_TRAIL, read, readChances, REASONS, SCHEMA, TASK } from "../photos/form.js";
import { nameOf } from "../photos/picture.js";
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
        assert.deepEqual(decide({ ...good, child, sexual, violence: other }, true), { outcome: "held", because: { child, sexual } });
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

/** A model that gives this answer, and what it saw. */
function pretend(answer, most = 100) {
  const seen = [];
  const ask = async (...all) => {
    seen.push(all);
    return typeof answer === "function" ? answer(...all) : { form: null, cost: 40, ...answer };
  };
  return { most, ask, seen };
}
/** All that a check needs, with a photo that comes out of the redrawing as `clean`. */
function pretended(answer, more = {}) {
  const money = [];
  const spending = {
    reserve: async (most) => (money.push(["aside", most]), "2026-12"),
    settle: async (...all) => void money.push(all),
  };
  const drawn = [];
  const redraw = async (photo) => (drawn.push(photo), clean);
  const how = { model: pretend(answer), spending, redraw, env: {}, patience: 1000, ...more };
  return { how, money, drawn, seen: how.model.seen };
}
const clean = jpeg({ width: 1000 });
const name = await nameOf(clean);
const counted = (refusals, misses) => ({ name, refusals, misses });
const nobody = pretend(() => assert.fail("The backup shouldn't be asked"));

test("draws a photo anew before anything else sees it, and gives back only the new one", async () => {
  for (const original of [photo, jpeg({ before: Object.values(HIDDEN) })]) {
    const { how, drawn, seen } = pretended({ form: good });
    assert.deepEqual(await check(original, how), { outcome: "person", reasons: [], photo: clean });
    assert.deepEqual(await check(original, { ...how, everyPhotoToAPerson: false }), { outcome: "fine", photo: clean });
    assert.deepEqual(drawn, [original, original]);
    // The model gets the new one, and nothing about it.
    for (const [given, more] of seen) {
      assert.equal(given, clean);
      assert.deepEqual(Object.keys(more).sort(), ["env", "signal"]);
    }
  }
});

test("asks no model when something hidden is left, or when it is no photo", async () => {
  const { how, money, seen } = pretended({ form: good });
  for (const [what, hidden] of Object.entries(HIDDEN)) {
    const redraw = async () => jpeg({ before: [hidden] });
    assert.deepEqual(await check(photo, { ...how, redraw }), { outcome: "refused", reasons: ["file"], fault: what });
  }
  const redraw = () => assert.fail("Nothing to draw");
  assert.deepEqual(await check(new Uint8Array(9), { ...how, redraw }), { outcome: "refused", reasons: ["file"], fault: "type" });
  assert.deepEqual([seen, money], [[], []]);
});

test("lets the photo wait on the phone when it can't be drawn anew", async () => {
  for (const redraw of [() => Promise.reject(new Error("ERROR 9422")), () => new Promise(() => {}), () => { throw new Error("Not there"); }]) {
    const { how, money, seen } = pretended({ form: good }, { redraw, patience: 20 });
    // Without a photo in the answer nothing may be kept.
    assert.deepEqual(await check(photo, how), { outcome: "waits", why: "redraw", again: { refusals: 0, misses: 0 } });
    assert.deepEqual((await check(photo, { ...how, again: { refusals: 1, misses: 2 } })).again, { refusals: 1, misses: 2 });
    assert.deepEqual([seen, money], [[], []]);
  }
});

test("doesn't draw a photo twice, but any other one", async () => {
  const { how, drawn } = pretended({ why: "model" });
  const first = await check(photo, how);
  await check(first.photo, { ...how, again: first.again });
  assert.equal(drawn.length, 1);
  // The original again, or a photo that somebody says was drawn: both are.
  await check(photo, { ...how, again: first.again });
  await check(clean, { ...how, again: { refusals: 0, misses: 0 } });
  await check(clean, how);
  assert.equal(drawn.length, 4);
  // A wrong count doesn't help anybody around the rules.
  for (const count of [-5, NaN, "9", 1.5, null]) assert.deepEqual((await check(photo, { ...how, again: { refusals: count, misses: count } })).again, counted(0, 1));
});

test("lets the photo wait when anything goes wrong", async () => {
  const cases = {
    form: { form: null },
    model: { why: "model", cost: null },
    closed: { why: "closed", cost: 0 },
    broken: () => Promise.reject(new Error("Not there")),
    late: () => new Promise(() => {}),
  };
  for (const [what, answer] of Object.entries(cases)) {
    const { how, money } = pretended(answer, { patience: 20, backup: nobody });
    const why = what === "late" || what === "broken" ? "model" : what;
    for (const everyPhotoToAPerson of [true, false]) {
      const misses = what === "closed" ? 0 : 1;
      assert.deepEqual(await check(photo, { ...how, everyPhotoToAPerson }), { outcome: "waits", why, photo: clean, again: counted(0, misses) });
    }
    // What may have cost something stays set aside.
    assert.equal(money.length, ["form", "closed"].includes(what) ? 4 : 2, what);
  }
  const { how } = pretended({ form: good });
  how.spending.settle = async () => Promise.reject(new Error("Not there"));
  assert.equal((await check(photo, how)).outcome, "person");
});

test("tells a model that takes too long to stop", async () => {
  let signal;
  const { how } = pretended((_, more) => ((signal = more.signal), new Promise(() => {})), { patience: 20 });
  await check(photo, how);
  assert.equal(signal.aborted, true);
});

test("asks the backup only for a photo that the first model gave no answer to, in all its tries", async () => {
  for (const answer of [{ why: "model", cost: null }, { form: null }, () => Promise.reject(new Error("Not there"))]) {
    const backup = pretend({ form: { ...good, plate: "yes" } }, 700);
    const { how, money, seen } = pretended(answer, { backup });
    let last = { photo };
    for (let time = 1; time < TRIES; time += 1) {
      last = await check(last.photo, { ...how, again: last.again });
      assert.deepEqual(last.again, counted(0, time));
      assert.equal(backup.seen.length, 0);
    }
    money.length = 0;
    assert.deepEqual(await check(last.photo, { ...how, again: last.again }), { outcome: "refused", reasons: ["plate"] });
    assert.deepEqual([seen.length, backup.seen.length], [TRIES, 1]);
    assert.equal(backup.seen[0][0], clean);
    // Money is set aside before each of them, and the first model is still asked first.
    assert.deepEqual(money.filter(([what]) => what === "aside"), [["aside", 100], ["aside", 700]]);
  }
});

test("never asks the backup because of what the first model said, or when it won't look", async () => {
  const again = counted(0, TRIES + 5);
  const forms = [good, { ...good, child: "yes", sexual: "yes" }, { ...good, home: "yes" }, { ...good, trail: "no" }];
  for (const answer of [...forms.map((form) => ({ form })), { why: "refused" }, { why: "closed", cost: 0 }]) {
    const { how, seen } = pretended(answer, { backup: nobody, again });
    const { outcome, why } = await check(clean, how);
    assert.equal(seen.length, 1);
    assert.equal(why, answer.why);
    if (answer.why) assert.equal(outcome, "waits");
  }
  // Nor when there is no money left for the first one.
  const { how } = pretended({ form: good }, { backup: nobody, again });
  how.spending.reserve = async () => null;
  assert.equal((await check(clean, how)).why, "limit");
});

test("gives a photo that the first model once refused to nobody else, however often it gives no answer after that", async () => {
  for (const misses of [0, TRIES - 1, TRIES, TRIES + 5]) {
    let { again } = await check(clean, pretended({ why: "refused" }, { backup: nobody, again: counted(0, misses) }).how);
    assert.deepEqual(again, counted(1, 0));
    for (let time = 0; time < TRIES + 2; time += 1) {
      const answer = await check(clean, pretended({ why: "model" }, { backup: nobody, again }).how);
      assert.deepEqual([answer.outcome, answer.why], ["waits", "model"]);
      again = answer.again;
    }
    assert.deepEqual(again, counted(1, 0));
  }
});

test("lets the photo wait when the backup gives no answer either, and has no room without money", async () => {
  const again = counted(0, TRIES - 1);
  for (const [answer, why] of [[{ why: "model", cost: null }, "model"], [{ form: null }, "form"], [{ why: "closed", cost: 0 }, "closed"]]) {
    const { how } = pretended({ why: "model" }, { backup: pretend(answer), again });
    assert.deepEqual(await check(clean, how), { outcome: "waits", why, photo: clean, again: counted(0, TRIES) });
  }
  const { how } = pretended({ why: "model" }, { backup: { ...nobody, most: 700 }, again });
  how.spending.reserve = async (most) => (most === 700 ? null : "2026-12");
  assert.equal((await check(clean, how)).why, "limit");
  assert.equal((await check(clean, { ...how, backup: undefined })).why, "model");
});

test("spends nothing without a limit that has room", async () => {
  for (const reserve of [async () => null, async () => Promise.reject(new Error("Not there"))]) {
    const { how, seen } = pretended({ form: good });
    how.spending.reserve = reserve;
    assert.deepEqual(await check(photo, how), { outcome: "waits", why: "limit", photo: clean, again: counted(0, 0) });
    assert.equal(seen.length, 0);
  }
});

test("holds a photo that a model won't look at, and never gives it to a person", async () => {
  const first = pretended({ why: "refused" }).how;
  const second = pretended({ why: "model" }, { backup: pretend({ why: "refused" }), again: counted(0, TRIES) }).how;
  for (const how of [first, second]) {
    let { again } = how;
    for (let time = 1; time < REFUSALS; time += 1) {
      const answer = await check(clean, { ...how, again });
      assert.deepEqual([answer.outcome, answer.why, answer.again.refusals], ["waits", "refused", time]);
      again = answer.again;
    }
    assert.deepEqual(await check(clean, { ...how, again }), { outcome: "held", because: { refusals: REFUSALS }, photo: clean });
  }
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

test("writes nothing down, and names a model in one file only", () => {
  for (const file of ["budget.js", "check.js", "decide.js", "form.js", "models.js", "picture.js", "redraw.js", "words.js", "worker.js"]) {
    const code = readFileSync(new URL(`../photos/${file}`, import.meta.url), "utf8");
    assert.doesNotMatch(code, /console\./, file);
    if (file !== "models.js") assert.doesNotMatch(code, /openrouter\.ai|anthropic|claude-|clef-/i, file);
  }
});
