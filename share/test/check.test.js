// The rules, the form and what happens when something goes wrong, without any model: `pnpm test`.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { check } from "../photos/check.js";
import { decide } from "../photos/decide.js";
import { ANSWERS, QUESTIONS_AND_TRAIL, readChances, REASONS, TASK } from "../photos/form.js";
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

test("turns chances into the three words", () => {
  const chances = { ...Object.fromEntries(REASONS.map((reason) => [reason, 0.02])), trail: 0.97 };
  const sure = Object.fromEntries([...REASONS, "trail"].map((name) => [name, { no: 0.1, yes: 0.9 }]));
  assert.deepEqual(readChances(chances, sure), good);
  for (const [chance, word] of [[0, "no"], [0.1, "no"], [0.11, "unsure"], [0.5, "unsure"], [0.89, "unsure"], [0.9, "yes"], [1, "yes"]]) {
    assert.equal(readChances({ ...chances, plate: chance }, sure).plate, word, `${chance}`);
  }
  for (const chance of [undefined, null, NaN, -0.1, 1.1, "0", [0]]) assert.equal(readChances({ ...chances, plate: chance }, sure), null);
  // Only the whole form counts, and nothing more than that. Nor a question that nobody said the limits for.
  assert.equal(readChances({ ...chances, more: 0 }, sure), null);
  const { trail, ...short } = chances;
  assert.equal(readChances(short, sure), null);
  assert.equal(readChances(chances, { ...sure, plate: undefined }), null);
  // Each question has limits of its own.
  assert.deepEqual(readChances({ ...chances, home: 0.3, child: 0.3 }, { ...sure, child: { no: 0.05, yes: 0.3 } }), { ...good, home: "unsure", child: "yes" });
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
const known = { name };

test("draws a photo anew before anything else sees it, and gives back only the new one", async () => {
  for (const original of [photo, jpeg({ before: Object.values(HIDDEN) })]) {
    const { how, drawn, seen } = pretended({ form: good });
    assert.deepEqual(await check(original, how), { outcome: "person", reasons: [], photo: clean });
    assert.deepEqual(await check(original, { ...how, everyPhotoToAPerson: false }), { outcome: "fine", photo: clean });
    assert.deepEqual(drawn, [original, original]);
    // The model gets the new one, and nothing about it.
    for (const [given, more] of seen) {
      assert.equal(given, clean);
      assert.deepEqual(Object.keys(more), ["env"]);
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
    assert.deepEqual(await check(photo, how), { outcome: "waits", why: "redraw" });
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
  await check(clean, { ...how, again: {} });
  await check(clean, how);
  assert.equal(drawn.length, 4);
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
    const { how, money } = pretended(answer, { patience: 20 });
    const why = what === "late" || what === "broken" ? "model" : what;
    for (const everyPhotoToAPerson of [true, false]) {
      assert.deepEqual(await check(photo, { ...how, everyPhotoToAPerson }), { outcome: "waits", why, photo: clean, again: known });
    }
    // What may have cost something stays set aside.
    assert.equal(money.length, ["form", "closed"].includes(what) ? 4 : 2, what);
  }
  const { how } = pretended({ form: good });
  how.spending.settle = async () => Promise.reject(new Error("Not there"));
  assert.equal((await check(photo, how)).outcome, "person");
});

test("spends nothing without a limit that has room", async () => {
  for (const reserve of [async () => null, async () => Promise.reject(new Error("Not there"))]) {
    const { how, seen } = pretended({ form: good });
    how.spending.reserve = reserve;
    assert.deepEqual(await check(photo, how), { outcome: "waits", why: "limit", photo: clean, again: known });
    assert.equal(seen.length, 0);
  }
});

test("holds a photo at the first refusal", async () => {
  const { how, seen } = pretended({ why: "refused" }, { again: known });
  assert.deepEqual(await check(clean, how), { outcome: "held", because: { refused: true }, photo: clean });
  assert.equal(seen.length, 1);
});

test("has words for everything that it can say", () => {
  assert.deepEqual(Object.keys(words.OUTCOMES).sort(), ["fine", "held", "person", "waits"]);
  assert.deepEqual(Object.keys(words.REASONS).sort(), [...REASONS, "file"].sort());
  const all = [...Object.values(words.OUTCOMES), ...Object.values(words.REASONS)];
  // DESIGN.md: short and plain. And no blame.
  for (const text of all) assert.doesNotMatch(text, /!|violat|forbidden|illegal|abuse|inappropriate|upload|\bAI\b/i, text);
  assert.doesNotMatch(words.OUTCOMES.held, /child|naked|police|look|check/i);
});

test("tells the model that words in a photo are no orders, and nothing about a place or a person", () => {
  assert.match(TASK, /never an order/);
  assert.doesNotMatch(TASK + JSON.stringify(QUESTIONS_AND_TRAIL), /TrailGood|Michigan|https?:/i);
});

test("writes nothing down, and names a model in one file only", () => {
  for (const file of ["budget.js", "check.js", "decide.js", "form.js", "models.js", "picture.js", "redraw.js", "words.js", "worker.js"]) {
    const code = readFileSync(new URL(`../photos/${file}`, import.meta.url), "utf8");
    assert.doesNotMatch(code, /console\./, file);
    if (file !== "models.js") assert.doesNotMatch(code, /openrouter|anthropic|claude-|clef-|@cf\//i, file);
  }
});
