// The lines that hikers sent (../share/README.md). Nothing here looks into one: the page in the browser does all of that with the
// modules of ../share/review. Here a line only goes through memory, and is never in a log, an address or an error.
//
// There are two things one can do: read a line, and put the mark "looked at" in its place. There is no way to delete one, as its name
// would be free again, and a line still on its way could come back.
import { LIMITS, LOOKED_AT } from "../share/hike.js";
import { markSize, waiting } from "../share/review/lines.js";
import { Problem, say, tell } from "./answers.js";

const NAME = /^[0-9a-f]{64}$/;
const ETAG = /^[0-9a-f]{32}$/;
const place = (name) => `v1/${name}.json`;
const named = ({ name }) => (typeof name === "string" && NAME.test(name) ? name : fail(400, "That isn't the name of a line."));
const fail = (status, words) => {
  throw new Problem(status, words);
};

async function all(hikes) {
  const found = [];
  for (let cursor; ; ) {
    const page = await hikes.list({ prefix: "v1/", cursor });
    found.push(...page.objects.map(({ key, size }) => ({ key, size })));
    if (!page.truncated) return found;
    cursor = page.cursor;
  }
}

/** Everything that is there, by name and size. The page takes out the marks, as `pnpm review` does. */
export const list = async (hikes) => tell(await all(hikes));

/** Only how many wait. For the first page, which needs no names. */
export const count = async (hikes) => tell({ waiting: (await waiting({ list: () => all(hikes) })).length });

/** The text of a line as it is, and what tells this very text from any other. */
export async function read(hikes, body) {
  const line = await hikes.get(place(named(body)));
  if (!line) return say(404);
  // What the service would never have stored. The page says that it can't be read.
  const isTooLarge = line.size > LIMITS.body;
  if (isTooLarge) await line.body.cancel();
  return say(200, isTooLarge ? "" : line.body, { "Content-Type": "text/plain; charset=utf-8", "TrailGood-Etag": line.etag });
}

/**
 * Puts the mark in place of a line, only if it is still the one that was looked at. The storage checks that in the moment in which
 * it writes. So a mark of the hiker, who may take the line back in the same second, always stays.
 */
export async function finish(hikes, body) {
  const name = named(body);
  // Without one the storage would write in any case.
  if (typeof body.etag !== "string" || !ETAG.test(body.etag)) fail(400, "It isn't clear which line was looked at.");
  const there = await hikes.head(place(name));
  if (!there) return say(404);
  if (there.size <= markSize) return tell({ state: "marked" });
  const put = await hikes.put(place(name), LOOKED_AT, { onlyIf: { etagMatches: body.etag } });
  if (!put) fail(409, "What is there now isn't what was looked at, so it was left alone.");
  return tell({ state: "finished" });
}
