// What a published route may look like, and what of it is signed. The service and the review both use this, and README.md,
// "The contract", says the same in words.
import { LIMITS as HIKE } from "../hike.js";

export const ROUTE = {
  // Bytes. The longest line the service takes has about 24,000.
  body: 40 * 1024,
  name: 80,
  points: 4000,
  // m.
  shortest: 400,
  longest: 160_000,
  // For each account.
  routes: 20,
};
export const ID = /^[0-9a-f]{32}$/;
/** Why a route isn't used. The app knows a sentence for each. */
export const REASONS = ["name", "trails", "closed", "private", "double", "other"];
/** What somebody can report a route for. */
export const REPORTS = ["closed", "name", "danger", "other"];

/** Why something can't be taken. `word` is for the app, and nothing else is ever said. */
export class Refused extends Error {
  constructor(status, word) {
    super(word);
    [this.status, this.word] = [status, word];
  }
}

// Letters, their marks, digits, punctuation, and the plus sign. So neither control nor invisible characters, nor emoji. Some letters and marks are
// invisible all the same.
const ALLOWED = /^[\p{L}\p{M}\p{N}\p{P}+ ]+$/u;
const INVISIBLE = /\p{Default_Ignorable_Code_Point}/u;
/** So many marks over one letter are there to spill over other lines. */
const PILED = /\p{M}{3}/u;
const LINK = /:\/\/|www\.|@|[\p{L}\p{N}]\.\p{L}{2}/iu;

export const isName = (name) =>
  typeof name === "string" && name.normalize("NFC") === name && [...name].length <= ROUTE.name && name.trim() === name && !name.includes("  ") &&
  ALLOWED.test(name) && /[\p{L}\p{N}]/u.test(name) && !INVISIBLE.test(name) && !PILED.test(name) && !LINK.test(name);

/** `[lat, lon]`s as an encoded polyline. */
export function encode(places) {
  let text = "";
  let before = [0, 0];
  for (const place of places) {
    const now = place.map((degrees) => Math.round(degrees * 1e5));
    for (const side of [0, 1]) {
      const step = now[side] - before[side];
      let left = step < 0 ? ~(step << 1) : step << 1;
      for (; left >= 32; left >>>= 5) text += String.fromCharCode((32 | (left & 31)) + 63);
      text += String.fromCharCode(left + 63);
    }
    before = now;
  }
  return text;
}

/** The places of a line, `[lat, lon]`. Null for whatever `encode` wouldn't have written: a line has only one form, so nothing can hide in it. */
export function decode(text) {
  if (typeof text !== "string" || !/^[?-~]+$/.test(text)) return null;
  const places = [];
  let now = [0, 0];
  let index = 0;
  const next = () => {
    let value = 0;
    // 360° in these steps has 27 bits with its sign. That are 6 characters.
    for (let part = 0; part < 6; part += 1) {
      const five = text.charCodeAt(index++) - 63;
      if (Number.isNaN(five)) return NaN;
      value |= (five & 31) << (5 * part);
      if (five < 32) return value & 1 ? ~(value >> 1) : value >> 1;
    }
    return NaN;
  };
  while (index < text.length) {
    now = [now[0] + next(), now[1] + next()];
    if (now.some(Number.isNaN) || places.length >= ROUTE.points) return null;
    places.push(now.map((steps) => steps / 1e5));
  }
  return encode(places) === text ? places : null;
}

const EARTH = 6_371_000;
/** m. */
export function lengthOf(places) {
  const turn = Math.PI / 180;
  let sum = 0;
  for (let index = 1; index < places.length; index += 1) {
    const [[lat1, lon1], [lat2, lon2]] = [places[index - 1], places[index]];
    const a = Math.sin(((lat2 - lat1) * turn) / 2) ** 2 + Math.cos(lat1 * turn) * Math.cos(lat2 * turn) * Math.sin(((lon2 - lon1) * turn) / 2) ** 2;
    sum += 2 * EARTH * Math.asin(Math.min(1, Math.sqrt(a)));
  }
  return sum;
}

/** Whether the service could have stored such a line. */
function isLine(line, length) {
  const places = decode(line);
  if (!places || places.length < 2) return false;
  const inMichigan = ([lat, lon]) => lat >= HIKE.south && lat <= HIKE.north && lon >= HIKE.west && lon <= HIKE.east;
  if (!places.every(inMichigan)) return false;
  if (places.some(([lat, lon], index) => index && lat === places[index - 1][0] && lon === places[index - 1][1])) return false;
  // The length is along the trails, and the line was thinned.
  const own = lengthOf(places);
  return length >= 0.98 * own - 25 && length <= 1.2 * own + 50;
}

/** What is stored and published of a route that was sent: these four fields, and nothing else that came with it. Throws `Refused`. */
export function routeIn(sent) {
  const { id, name, length, line } = sent;
  if (!ID.test(id)) throw new Refused(400, "unreadable");
  if (!isName(name)) throw new Refused(400, "name");
  if (!Number.isInteger(length) || length < ROUTE.shortest || length > ROUTE.longest || !isLine(line, length)) throw new Refused(400, "line");
  return { id, name, length, line };
}

/** A route as it is in the storage, with its account. Null when the service can't have written it. */
export function storedRoute(text, id) {
  try {
    const stored = JSON.parse(text);
    if (stored.format !== 1 || !/^[0-9a-f]{64}$/.test(stored.account)) return null;
    return { ...routeIn({ ...stored, id }), account: stored.account };
  } catch {
    return null;
  }
}

export const toStore = ({ name, length, line }, account) => JSON.stringify({ format: 1, account, name, length, line });

/** The bytes that are signed. No part of it can have a line feed in it. */
export const message = ({ id, name, length, line }, key) =>
  new TextEncoder().encode(["TrailGood route 1", key, id, length, line, name].join("\n"));

// The list, with a line for each route.

/** A route of the list. `id` comes first, as `idOf` looks for it there. */
export const entry = ({ id, name, length, line }, { key, ed25519 }) => JSON.stringify({ id, name, length, line, key, ed25519 });
export const idOf = (line) => line.slice(7, 39);
/** The list as text, from its lines. `mark` makes each version another one: the storage tells versions apart by what is in them. */
export const listOf = (lines, mark) => [`{"format":1,"mark":"${mark}","routes":[`, lines.join(",\n"), "]}"].join("\n");
/** The lines of a list. */
export const linesOf = (list) => list.split("\n").slice(1, -1).filter(Boolean).map((line) => (line.endsWith(",") ? line.slice(0, -1) : line));
