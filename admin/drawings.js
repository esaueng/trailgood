// The trails that the owner has drawn, in the site's own private storage. Each is kept in exactly the format of surveys/ in trailgood-data, made
// anew here from the numbers and words that were checked. `pnpm take` (take.js) brings them into a checkout of that project. This site can't
// write there.
//
//   drawings/<id>.json   { format: 1, state: "ready" | "taken", saved, taken, file, draft }    `saved` and `taken` are times
import { makeDraft, makeSurvey } from "../share/review/drawing.js";
import { Plain } from "../share/plain.js";
import { Problem, say, tell } from "./answers.js";

export const FOLDER = "drawings/";
const ID = /^[0-9a-f]{16}$/;
const ETAG = /^[0-9a-f]{32}$/;
const HIKE = /^[a-z0-9-]{1,120}$/;
const MOST = 500;
const place = (id) => `${FOLDER}${id}.json`;
const fail = (status, words) => {
  throw new Problem(status, words);
};
const known = ({ id }) => (typeof id === "string" && ID.test(id) ? id : fail(400, "That isn't a drawing."));
const seen = ({ etag }) => (typeof etag === "string" && ETAG.test(etag) ? etag : fail(400, "It isn't clear which drawing is meant."));
const CHANGED = "This drawing was changed meanwhile. Load the page again.";

/** In Michigan, where the evening of December 31 isn't next year yet. */
const yearOf = (now) => Number(new Intl.DateTimeFormat("en-US", { timeZone: "America/Detroit", year: "numeric" }).format(now));

/** Which there are. The page reads each by itself, so that no request here has much to do. */
export async function list(own) {
  const { objects } = await own.list({ prefix: FOLDER, limit: MOST });
  return tell(objects.map(({ key }) => key.slice(FOLDER.length, -".json".length)).filter((id) => ID.test(id)));
}

export async function read(own, body) {
  const drawing = await own.get(place(known(body)));
  return drawing ? say(200, drawing.body, { "Content-Type": "application/json", "TrailGood-Etag": drawing.etag }) : say(404);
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
    const there = await (await own.get(place(id)))?.json();
    if (there?.state !== "ready") fail(409, "This drawing is already taken. Draw a new one.");
  }
  const text = JSON.stringify({ format: 1, state: "ready", saved: now.toISOString(), taken: null, file: null, draft });
  if (!(await own.put(place(id), text, { onlyIf }))) fail(409, CHANGED);
  return tell({ id });
}

/** For good. These are the owner's own, and what was taken is in trailgood-data. */
export async function remove(own, body) {
  const [id, etag] = [known(body), seen(body)];
  const there = await own.head(place(id));
  if (there && there.etag !== etag) fail(409, CHANGED);
  if (there) await own.delete(place(id));
  return tell({});
}
