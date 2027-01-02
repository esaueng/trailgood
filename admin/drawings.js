// The trails that the owner has drawn, in the site's own private storage. Each is kept in exactly the format of surveys/ in trailgood-data, made
// anew here from the numbers and words that were checked. `pnpm take` (take.js) brings them into a checkout of that project. This site can't
// write there. What is in the storage, and when a drawing counts as taken or removed, is in taken.js.
import { makeDraft, makeSurvey } from "../share/review/drawing.js";
import { Plain } from "../share/plain.js";
import { Problem, say, tell } from "./answers.js";
import { DRAWINGS, isMark, REMOVED, TAKEN, takenAs } from "./taken.js";

const ID = /^[0-9a-f]{16}$/;
const ETAG = /^[0-9a-f]{32}$/;
const HIKE = /^[a-z0-9-]{1,120}$/;
const place = (id) => `${DRAWINGS}${id}.json`;
const beside = (id) => `${TAKEN}${id}.json`;
const fail = (status, words) => {
  throw new Problem(status, words);
};
const known = ({ id }) => (typeof id === "string" && ID.test(id) ? id : fail(400, "That isn't a drawing."));
const seen = ({ etag }) => (typeof etag === "string" && ETAG.test(etag) ? etag : fail(400, "It isn't clear which drawing is meant."));
const CHANGED = "This drawing was changed meanwhile. Load the page again.";
const GONE = "This drawing was removed meanwhile. Load the page again.";

/** In Michigan, where the evening of December 31 isn't next year yet. */
const yearOf = (now) => Number(new Intl.DateTimeFormat("en-US", { timeZone: "America/Detroit", year: "numeric" }).format(now));

/** Which there are. The page reads each by itself, so that no request here has much to do. */
export async function list(own) {
  const found = [];
  for (let cursor; ; ) {
    const page = await own.list({ prefix: DRAWINGS, cursor });
    found.push(...page.objects.filter((one) => !isMark(one)).map(({ key }) => key.slice(DRAWINGS.length, -".json".length)));
    if (!page.truncated) return tell(found.filter((id) => ID.test(id)));
    cursor = page.cursor;
  }
}

/** The drawing as it is now, and what is beside it. Null when there is none, or only the mark. */
async function there(own, id) {
  const [drawing, record] = await Promise.all([place(id), beside(id)].map(async (key) => {
    const object = await own.get(key);
    return object && { etag: object.etag, text: await object.text() };
  }));
  if (!drawing || drawing.text === REMOVED) return null;
  return { ...drawing, taken: await takenAs(drawing.text, record?.text) };
}

/** With `state`, "ready" or "taken", and as which `file` and when it was `taken`. */
export async function read(own, body) {
  const now = await there(own, known(body));
  if (!now) return say(404);
  const { file = null, taken = null } = now.taken ?? {};
  return say(200, JSON.stringify({ ...JSON.parse(now.text), state: now.taken ? "taken" : "ready", file, taken }), { "Content-Type": "application/json", "TrailGood-Etag": now.etag });
}

/** `kind` is "hikers" when lines helped, and "source" when it is from a public source alone. With `id` and `etag` it replaces one. */
export async function save(own, body, now = new Date()) {
  const { kind, drawn, several } = body;
  if (!drawn || typeof drawn !== "object") fail(400, "There is no drawing.");
  let draft;
  try {
    if (kind === "hikers") {
      // The page has compared with the hikes there are. trailgood-data checks that again.
      const rules = { hikes: { has: (id) => typeof id === "string" && HIKE.test(id) }, several: several === true, year: yearOf(now) };
      draft = makeDraft(drawn, rules);
    } else if (kind === "source") draft = makeSurvey(drawn);
    else fail(400, "There is no drawing.");
  } catch (error) {
    // These words are made for the person who draws.
    if (error instanceof Plain) fail(400, error.message);
    throw error;
  }
  const isNew = body.id === undefined;
  const id = isNew ? Array.from(crypto.getRandomValues(new Uint8Array(8)), (byte) => byte.toString(16).padStart(2, "0")).join("") : known(body);
  const onlyIf = isNew ? new Headers({ "If-None-Match": "*" }) : { etagMatches: seen(body) };
  if (!isNew) {
    const old = await there(own, id);
    if (!old) fail(409, GONE);
    if (old.taken) fail(409, "This drawing is already taken. Draw a new one.");
  }
  const text = JSON.stringify({ format: 1, saved: now.toISOString(), draft });
  if (!(await own.put(place(id), text, { onlyIf }))) fail(409, CHANGED);
  return tell({ id });
}

/** For good, and only the drawing that was seen. These are the owner's own, and what was taken is in trailgood-data. */
export async function remove(own, body) {
  const [id, etag] = [known(body), seen(body)];
  const now = await own.head(place(id));
  if (!now || isMark(now)) return tell({});
  if (!(await own.put(place(id), REMOVED, { onlyIf: { etagMatches: etag } }))) fail(409, CHANGED);
  // Only now, as nothing is ever saved under this name again.
  await own.delete(beside(id));
  return tell({});
}
