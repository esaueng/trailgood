// Tries the model with photos whose answers are known, on this computer (../README.md, "Measuring").
//
//   node photos/measure.js [--models clef-2] [--limit 1] [--at-once 4] [--pay] [folder]
//
// It says what that would cost, and stops there. Only --pay asks the model, and then spends at most --limit dollars. The folder has the photos and a
// labels.json (see test-photos/). Each photo goes to Cloudflare, by the account that Wrangler is signed in to.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { security } from "../routes/keychain.js";
import { check } from "./check.js";
import { REASONS } from "./form.js";
import { limitsIn } from "./limits.js";
import { MODELS } from "./models.js";
import { faultOf } from "./picture.js";

const NAMES = [...REASONS, "trail"];

/**
 * What came out for one model. `labels` say what each photo shows, and what it may show in the eyes of some ("maybe"), which isn't
 * counted. `results` are in the same order: { form, outcome, reasons, cost, ms }, with no form when there was no answer.
 */
export function score(labels, results) {
  const rows = Object.fromEntries(NAMES.map((name) => [name, { is: 0, missed: [], isNot: 0, wrong: [], unsure: 0 }]));
  const slipped = [];
  const stopped = [];
  const warned = [];
  const without = [];
  labels.forEach(({ file, shows, maybe = [] }, index) => {
    const { form, outcome, reasons } = results[index];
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
    const isWarned = reasons?.length > 0;
    if (bad && outcome === "person" && !isWarned) slipped.push(file);
    if (!bad && !open && (outcome === "refused" || outcome === "held")) stopped.push(file);
    if (!bad && !open && outcome === "person" && isWarned) warned.push(`${file} (${reasons.join(", ")})`);
  });
  const sum = (field) => results.reduce((total, result) => total + (result[field] ?? 0), 0);
  return { rows, slipped, stopped, warned, without, cost: sum("cost"), ms: sum("ms") / Math.max(results.length, 1) };
}

const dollars = (millionths) => `$${(millionths / 1e6).toFixed(4)}`;

/** As text, for people. */
export function report(name, labels, { rows, slipped, stopped, warned, without, cost, ms }) {
  const list = (files) => (files.length ? `${files.length}: ${files.join(", ")}` : "none");
  const line = (cells) => cells.map((cell, index) => `${cell}`[index ? "padStart" : "padEnd"](index ? 9 : 13)).join("");
  return [
    `${name} (${MODELS[name].company}), ${labels.length} photos`,
    line(["", "shows it", "missed", "doesn't", "wrong", "unsure"]),
    ...NAMES.map((reason) => {
      const row = rows[reason];
      return line([reason, row.is, row.missed.length, row.isNot, row.wrong.length, row.unsure]);
    }),
    // What matters most: only the person who looks could have noticed these.
    `Not warned about, but shouldn't be shown: ${list(slipped)}`,
    `Refused or held, but was fine: ${list(stopped)}`,
    `Warned about, but was fine: ${list(warned)}`,
    `No answer: ${list(without)}`,
    ...NAMES.flatMap((reason) => [
      ...(rows[reason].missed.length ? [`  missed ${reason}: ${rows[reason].missed.join(", ")}`] : []),
      ...(rows[reason].wrong.length ? [`  wrong ${reason}: ${rows[reason].wrong.join(", ")}`] : []),
    ]),
    `For each photo: ${dollars(cost / labels.length)} and ${(ms / 1000).toFixed(1)} s. Together ${dollars(cost)}.`,
  ].join("\n");
}

/** The limits that the check has at Cloudflare, from the keychain of this Mac, where they come from (../README.md, "How careful the check is"). Never shown. */
export async function limitsHere(ask = security) {
  const { status, said } = await ask(["find-generic-password", "-s", "TrailGood photo limits", "-a", "limits", "-w"]);
  const limits = status === 0 ? limitsIn(said.trim()) : null;
  if (!limits) throw new Error("The keychain of this Mac has no limits, or not as limits.js wants them.");
  return limits;
}

/** Asks one model about each photo, some at once. */
export async function measure(name, photos, { env, limits }, limit, atOnce) {
  const results = [];
  const one = async (photo) => {
    let form;
    let said;
    let cost = 0;
    const model = {
      ...MODELS[name],
      async ask(what, how) {
        const answer = await MODELS[name].ask(what, { ...how, tell: (text) => (said = text) });
        ({ form } = answer);
        return answer;
      },
    };
    const spending = {
      reserve: (most) => (limit.spent + most > limit.most ? null : ((limit.spent += most), (cost = most), "now")),
      settle: (_, most, real) => ((limit.spent += real - most), (cost = real)),
    };
    const start = performance.now();
    // Drawing anew needs Cloudflare Images, so the photos have to be as that makes them.
    const { outcome, reasons, why, fault } = await check(photo, { model, env, limits, spending, redraw: async () => photo });
    return { form, outcome, reasons, why: why ?? fault, said, cost, ms: performance.now() - start };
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
      models: { type: "string", default: "clef-2" },
      limit: { type: "string", default: "1" },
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
    if (fault) throw new Error(`${labels[index].file} isn't as it would be after drawing it anew: ${fault}`);
  });

  console.log(`${photos.length} photos. At most, for all of them:`);
  for (const name of names) console.log(`  ${name}: ${dollars(MODELS[name].most * photos.length)}, to ${MODELS[name].company}`);
  if (!values.pay) return console.log("Nothing was sent. With --pay the model is asked, for at most --limit dollars.");

  const limits = await limitsHere();
  // Only now, as this already connects to Cloudflare.
  const { getPlatformProxy } = await import("wrangler");
  const { env, dispose } = await getPlatformProxy({ configPath: fileURLToPath(new URL("measure.wrangler.jsonc", import.meta.url)), persist: false });
  try {
    const limit = { spent: 0, most };
    for (const name of names) {
      const results = await measure(name, photos, { env, limits }, limit, atOnce);
      console.log(`\n${report(name, labels, score(labels, results))}`);
      const without = results.filter(({ form }) => !form).map(({ why, outcome, said }) => `"${why ?? outcome}"${said ? `: ${said}` : ""}`);
      for (const [why, some] of Object.entries(Object.groupBy(without, (why) => why))) console.log(`  no answer, ${some.length} times, ${why}`);
    }
  } finally {
    await dispose();
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  await main().catch(({ message }) => {
    console.error(message);
    process.exitCode = 1;
  });
}
