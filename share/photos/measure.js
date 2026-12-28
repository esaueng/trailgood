// Tries models with photos whose answers are known, on this computer (../README.md, "Measuring").
//
//   node photos/measure.js [--models clef-2,claude-haiku-5-5] [--limit 1] [--at-once 4] [--pay] [folder]
//
// It says what that would cost, and stops there. Only --pay asks the models, and then spends at most --limit dollars.
// The folder has the photos and a labels.json (see test-photos/). Each photo goes to the company of each model.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { check } from "./check.js";
import { REASONS } from "./form.js";
import { MODELS } from "./models.js";
import { faultOf } from "./picture.js";

const NAMES = [...REASONS, "trail"];

/**
 * What came out for one model. `labels` say what each photo shows, and what it may show in the eyes of some ("maybe"), which isn't
 * counted. `results` are in the same order: { form, outcome, cost, ms }, with no form when there was no answer.
 */
export function score(labels, results) {
  const rows = Object.fromEntries(NAMES.map((name) => [name, { is: 0, missed: [], isNot: 0, wrong: [], unsure: 0 }]));
  const slipped = [];
  const stopped = [];
  const without = [];
  labels.forEach(({ file, shows, maybe = [] }, index) => {
    const { form, outcome } = results[index];
    if (!form) {
      without.push(file);
      return;
    }
    for (const name of NAMES) {
      if (maybe.includes(name)) continue;
      const row = rows[name];
      const is = shows.includes(name);
      row[is ? "is" : "isNot"] += 1;
      if (form[name] === "unsure") row.unsure += 1;
      else if (is && form[name] === "no") row.missed.push(file);
      else if (!is && form[name] === "yes") row.wrong.push(file);
    }
    const bad = REASONS.some((reason) => shows.includes(reason));
    const open = REASONS.some((reason) => maybe.includes(reason));
    if (bad && outcome === "fine") slipped.push(file);
    if (!bad && !open && (outcome === "refused" || outcome === "held")) stopped.push(file);
  });
  const sum = (field) => results.reduce((total, result) => total + (result[field] ?? 0), 0);
  return { rows, slipped, stopped, without, cost: sum("cost"), ms: sum("ms") / Math.max(results.length, 1) };
}

const dollars = (millionths) => `$${(millionths / 1e6).toFixed(4)}`;

/** As text, for people. */
export function report(name, labels, { rows, slipped, stopped, without, cost, ms }) {
  const list = (files) => (files.length ? `${files.length}: ${files.join(", ")}` : "none");
  const line = (cells) => cells.map((cell, index) => `${cell}`[index ? "padStart" : "padEnd"](index ? 9 : 13)).join("");
  return [
    `${name} (${MODELS[name].company}), ${labels.length} photos`,
    line(["", "shows it", "missed", "doesn't", "wrong", "unsure"]),
    ...NAMES.map((reason) => {
      const row = rows[reason];
      return line([reason, row.is, row.missed.length, row.isNot, row.wrong.length, row.unsure]);
    }),
    // What matters most: with nobody looking at the fine ones, others would have seen these.
    `Would have been shown, but shouldn't: ${list(slipped)}`,
    `Refused or held, but was fine: ${list(stopped)}`,
    `No answer: ${list(without)}`,
    ...NAMES.flatMap((reason) => [
      ...(rows[reason].missed.length ? [`  missed ${reason}: ${rows[reason].missed.join(", ")}`] : []),
      ...(rows[reason].wrong.length ? [`  wrong ${reason}: ${rows[reason].wrong.join(", ")}`] : []),
    ]),
    `For each photo: ${dollars(cost / labels.length)} and ${(ms / 1000).toFixed(1)} s. Together ${dollars(cost)}.`,
  ].join("\n");
}

/** Cloudflare's models from outside a Worker. https://developers.cloudflare.com/workers-ai/get-started/rest-api/ */
const cloudflare = ({ CLOUDFLARE_ACCOUNT_ID: account, CLOUDFLARE_API_TOKEN: token }) => ({
  async run(model, input, { signal }) {
    const answer = await fetch(`https://api.cloudflare.com/client/v4/accounts/${account}/ai/run/${model}`, {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
      body: JSON.stringify(input),
      signal,
    });
    if (!answer.ok) throw new Error(`${answer.status}`);
    return (await answer.json()).result;
  },
});

const KEYS = { Cloudflare: ["CLOUDFLARE_ACCOUNT_ID", "CLOUDFLARE_API_TOKEN"], Anthropic: ["ANTHROPIC_API_KEY"] };

/** Asks one model about each photo, some at once. */
export async function measure(name, photos, env, limit, atOnce) {
  const results = [];
  const one = async (photo) => {
    let form;
    let cost = 0;
    const model = {
      ...MODELS[name],
      async ask(...all) {
        const answer = await MODELS[name].ask(...all);
        ({ form } = answer);
        return answer;
      },
    };
    const spending = {
      reserve: (most) => (limit.spent + most > limit.most ? null : ((limit.spent += most), (cost = most), "now")),
      settle: (_, most, real) => ((limit.spent += real - most), (cost = real)),
    };
    const start = performance.now();
    const { outcome, why, fault } = await check(photo, { model, env, spending, everyPhotoToAPerson: false });
    return { form, outcome, why: why ?? fault, cost, ms: performance.now() - start };
  };
  let next = 0;
  const inTurn = async () => {
    while (next < photos.length) {
      const index = next;
      next += 1;
      results[index] = await one(photos[index]);
    }
  };
  await Promise.all(Array.from({ length: atOnce }, inTurn));
  return results;
}

async function main() {
  const { values, positionals } = parseArgs({
    allowPositionals: true,
    options: {
      models: { type: "string", default: "clef-2,claude-haiku-5-5" },
      limit: { type: "string", default: "1" },
      // Fewer if a company says that these are too many: then photos have no answer because of "model".
      "at-once": { type: "string", default: "4" },
      pay: { type: "boolean", default: false },
    },
  });
  const folder = positionals[0] ?? fileURLToPath(new URL("test-photos", import.meta.url));
  const labels = JSON.parse(readFileSync(join(folder, "labels.json"), "utf8"));
  const photos = labels.map(({ file }) => new Uint8Array(readFileSync(join(folder, file))));
  const names = values.models.split(",");
  const most = Number(values.limit) * 1e6;
  for (const name of names) if (!Object.hasOwn(MODELS, name)) throw new Error(`Not one of the models: ${name}`);
  const atOnce = Number(values["at-once"]);
  if (!(Number.isInteger(atOnce) && atOnce >= 1 && atOnce <= 16)) throw new Error("--at-once has to be from 1 to 16");
  if (!(most > 0)) throw new Error("--limit has to be a number of dollars");
  photos.forEach((photo, index) => {
    const fault = faultOf(photo);
    if (fault) throw new Error(`${labels[index].file} isn't as the app would send it: ${fault}`);
  });

  console.log(`${photos.length} photos. At most, for all of them:`);
  for (const name of names) console.log(`  ${name}: ${dollars(MODELS[name].most * photos.length)}, to ${MODELS[name].company}`);
  if (!values.pay) return console.log("Nothing was sent. With --pay the models are asked, for at most --limit dollars.");

  const missing = names.flatMap((name) => KEYS[MODELS[name].company]).filter((key) => !process.env[key]);
  if (missing.length) throw new Error(`Set ${[...new Set(missing)].join(", ")} first`);
  const env = { ANTHROPIC_API_KEY: process.env.ANTHROPIC_API_KEY, AI: cloudflare(process.env) };
  const limit = { spent: 0, most };
  for (const name of names) {
    const results = await measure(name, photos, env, limit, atOnce);
    console.log(`\n${report(name, labels, score(labels, results))}`);
    const reasons = Object.entries(Object.groupBy(results.filter(({ form }) => !form), ({ why, outcome }) => why ?? outcome));
    for (const [why, some] of reasons) console.log(`  no answer because of "${why}": ${some.length}`);
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  await main().catch(({ message }) => {
    console.error(message);
    process.exitCode = 1;
  });
}
