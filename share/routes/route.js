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
export const isID = (id) => typeof id === "string" && /^[0-9a-f]{32}$/.test(id);
/** Why a route isn't used. The app knows a sentence for each. */
export const REASONS = ["name", "trails", "closed", "private", "double", "other"];
/** What somebody can report a route for. */
export const REPORTS = ["closed", "name", "danger", "other"];

/** Where things are in the storage. README.md, "What is stored", says what they are and who writes them. */
export const AT = {
  list: "v1/list.json",
  account: (account) => `v1/accounts/${account}.json`,
  blocked: (account) => `v1/blocked/${account}.json`,
  nonce: (hash) => `v1/nonces/${hash}.json`,
  route: (id) => `v1/routes/${id}.json`,
  approved: (id) => `v1/approved/${id}.json`,
  published: (id) => `v1/published/${id}.json`,
  refused: (id) => `v1/refused/${id}.json`,
  going: (id) => `v1/going/${id}.json`,
  report: (id, reason) => `v1/reports/${id}/${reason}.json`,
};
/** All that is about a route, but for the route itself. */
export const marksOf = (id) => [AT.approved(id), AT.published(id), AT.refused(id), AT.going(id), ...REPORTS.map((reason) => AT.report(id, reason))];

/** What is in the storage under a folder of v1/: the name without folder and ending, and the object. */
export async function* inFolder(storage, folder, options = {}, ending = ".json") {
  const prefix = `v1/${folder}/`;
  for (let cursor; ; ) {
    const page = await storage.list({ prefix, ...options, ...(cursor && { cursor }) });
    for (const object of page.objects) if (object.key.endsWith(ending)) yield [object.key.slice(prefix.length, -ending.length), object];
    if (!page.truncated) return;
    if (page.cursor === cursor) throw new Error("The list of the storage doesn't end");
    cursor = page.cursor;
  }
}

/** Only the names. */
export async function namesIn(storage, folder, ending) {
  const found = new Set();
  for await (const [name] of inFolder(storage, folder, {}, ending)) found.add(name);
  return found;
}

/** How many files the Worker couldn't read when it made the list. It says so in the metadata, which comes with the names. */
export async function unreadableIn(storage) {
  const { objects } = await storage.list({ prefix: AT.list, include: ["customMetadata"] });
  const number = Number(objects.find(({ key }) => key === AT.list)?.customMetadata?.unreadable);
  return Number.isSafeInteger(number) && number > 0 ? number : 0;
}

/**
 * A few at a time: a Worker may have six requests under way. Once one throws, none is begun any more, and this throws the same when those under way are
 * over. Until then nobody may take it for done: what comes after it, or another turn, would have them beside it.
 */
export async function each(items, work, atOnce = 5) {
  const left = [...items];
  const failed = [];
  await Promise.all(Array.from({ length: atOnce }, async () => {
    try {
      while (left.length) await work(left.shift());
    } catch (error) {
      left.length = 0;
      failed.push(error);
    }
  }));
  if (failed.length) throw failed[0];
}

export const hex = (bytes) => Array.from(new Uint8Array(bytes), (byte) => byte.toString(16).padStart(2, "0")).join("");
export const sha256 = async (text) => hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)));
export const random = (bytes) => hex(crypto.getRandomValues(new Uint8Array(bytes)));

/** Why something can't be taken. `word` is for the app, and nothing else is ever said. Without one it isn't possible now. */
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
  if (!isID(id)) throw new Refused(400, "unreadable");
  if (!isName(name)) throw new Refused(400, "name");
  if (!Number.isInteger(length) || length < ROUTE.shortest || length > ROUTE.longest || !isLine(line, length)) throw new Refused(400, "line");
  return { id, name, length, line };
}

/** What is in a file of the storage, or undefined when that isn't JSON. One damaged file may never stop what is done with all others. */
export function jsonOf(text) {
  try {
    return JSON.parse(text);
  } catch {
    return undefined;
  }
}

/** Why a route was refused, from the mark of the review. */
export function reasonIn(text) {
  const reason = jsonOf(text)?.reason;
  return REASONS.includes(reason) ? reason : "other";
}

/** An account as it is in the storage. Undefined when the service can't have written it. */
export function storedAccount(text) {
  const own = jsonOf(text);
  const isObject = (value) => typeof value === "object" && value !== null && !Array.isArray(value);
  return isObject(own) && isObject(own.routes) && Array.isArray(own.sessions) && Array.isArray(own.gone) ? own : undefined;
}

/**
 * Whether the account of a route lists it as its own. Only then it counts. An account lists a route before that is stored, and forgets it before it
 * goes. So one that isn't listed is left over, such as from a sending that broke off after the route was taken back or the account deleted. Look at
 * the route first and then ask this, or one that is just being sent could seem left over.
 *
 * @returns Undefined when the account can't be read. Then nobody knows.
 */
export async function isListed(storage, account, id) {
  const there = await storage.get(AT.account(account));
  if (!there) return false;
  const own = storedAccount(await there.text());
  return own && Object.hasOwn(own.routes, id);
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

// The list, with a line for each route. The one of the photos (../photos/photo.js) is built the same way.

/** A route of the list. `id` comes first, as `idOf` looks for it there. */
export const entry = ({ id, name, length, line }, { key, ed25519 }) => JSON.stringify({ id, name, length, line, key, ed25519 });
export const idOf = (line) => line.slice(7, 39);
/**
 * The list as text, from its lines. `mark` makes each version another one: the storage tells versions apart by what is in them. `number` only grows, so
 * that a phone can tell which of two is the newer one.
 */
export const listOf = (lines, mark, number, what = "routes") => [`{"format":1,"mark":"${mark}","number":${number},"${what}":[`, lines.join(",\n"), "]}"].join("\n");
/** The lines of a list. */
export const linesOf = (list) => list.split("\n").slice(1, -1).filter(Boolean).map((line) => (line.endsWith(",") ? line.slice(0, -1) : line));
/** The number of a list, or 0. */
export const numberOf = (list) => Number(/^\{[^\n]*?"number":(\d{1,15}),/.exec(list)?.[1] ?? 0);
