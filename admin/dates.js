// What runs out, such as keys and certificates: a list that the owner writes. Only names and days belong in it, never a key itself.
import { Problem, tell } from "./answers.js";

const PLACE = "dates.json";
const MOST = 100;
const fail = (words, status = 400) => {
  throw new Problem(status, words);
};
const CHANGED = "The list was changed meanwhile. Load the page again.";

export async function get(own) {
  const there = await own.get(PLACE);
  return tell({ dates: there ? (await there.json()).dates : [], etag: there?.etag ?? null });
}

/** The whole list, in place of the one that the page has seen. */
export async function save(own, { dates, etag }) {
  if (!Array.isArray(dates) || dates.length > MOST) fail(`There can be at most ${MOST} dates.`);
  if (etag !== null && !(typeof etag === "string" && /^[0-9a-f]{32}$/.test(etag))) fail(CHANGED);
  const checked = dates.map((one) => ({ what: words(one?.what, 100, "what runs out"), day: day(one?.day), note: words(one?.note ?? "", 300, "the note", true) }));
  checked.sort((a, b) => a.day.localeCompare(b.day));
  const put = await own.put(PLACE, JSON.stringify({ format: 1, dates: checked }), {
    onlyIf: etag === null ? new Headers({ "If-None-Match": "*" }) : { etagMatches: etag },
  });
  if (!put) fail(CHANGED, 409);
  return tell({ dates: checked, etag: put.etag });
}

function words(given, most, what, mayBeEmpty = false) {
  const text = typeof given === "string" ? given.trim() : "";
  if ((!text && !mayBeEmpty) || text.length > most || /\p{Cc}/u.test(text)) fail(`Say ${what} in up to ${most} letters.`);
  return text;
}

function day(given) {
  const isDay = typeof given === "string" && /^20\d\d-\d\d-\d\d$/.test(given) && new Date(`${given}T00:00:00Z`).toJSON()?.startsWith(given);
  return isDay ? given : fail("Choose the day on which it runs out.");
}
