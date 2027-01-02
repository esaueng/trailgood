// What a photo from a hiker may look like, and how it is stored. The service, the timer and the review all use this, and ../README.md, "The contract
// for photos", says the same in words.
import { LIMITS as HIKE } from "../hike.js";
import { isID, jsonOf, namesIn, Refused } from "../routes/route.js";
import { REASONS as QUESTIONS } from "./form.js";
import { ARRIVING, faultOf, nameOf } from "./picture.js";

export const PHOTO = {
  // Bytes, for all that is sent. 1,000,000 bytes have 1,333,336 letters in base64, and some apps write "\/" for each "/" in them.
  body: 1_400_000,
  // For each account: all, and those that nobody has decided about yet.
  photos: 100,
  waiting: 30,
  // ms. The check gets no outcome after so long, so there won't be one.
  patience: 30 * 86_400_000,
};
/** What a list may have, or phones don't take it. */
export const LIST = { photos: 50_000, bytes: 16_000_000 };
/** The texts with which the app asks that still hold. Each names the companies that get a photo. With another company there is another number. */
export const ASKED = [1];
/** Why a photo isn't used. */
export const REASONS = [...QUESTIONS, "file", "place", "double", "copyright", "other"];
/** What somebody can report a photo for. */
export const REPORTS = ["intimate", "child", "person", "private", "violence", "hate", "place", "copyright", "other"];
/** In the account, for a photo that was on the list. Others have a reason there, or null while they wait. */
export const PUBLISHED = "published";

/** Where things are in the storage. ../README.md, "What is stored of photos", says what they are and who writes them. */
export const AT = {
  list: "v1/list.json",
  turn: "v1/turn.json",
  photo: (id) => `v1/photos/${id}.json`,
  received: (id) => `v1/received/${id}.jpg`,
  picture: (id) => `v1/pictures/${id}.jpg`,
  check: (id) => `v1/checks/${id}.json`,
  approved: (id) => `v1/approved/${id}.json`,
  refused: (id) => `v1/refused/${id}.json`,
  handed: (id) => `v1/handed/${id}.json`,
  kept: (id) => `v1/kept/${id}.json`,
  going: (id) => `v1/going/${id}.json`,
  report: (id, reason) => `v1/reports/${id}/${reason}.json`,
};
/** All that is about a photo, but for the photo, its pictures, and that it is being taken back. */
export const marksOf = (id) => [AT.check(id), AT.approved(id), AT.refused(id), AT.handed(id), AT.kept(id), ...REPORTS.map((reason) => AT.report(id, reason))];

const isObject = (value) => typeof value === "object" && value !== null && !Array.isArray(value);

/** Four decimals, in Michigan or close to it. */
function isPlace(at) {
  if (!Array.isArray(at) || at.length !== 2) return false;
  if (!at.every((degrees) => typeof degrees === "number" && Number(degrees.toFixed(4)) === degrees)) return false;
  const [lat, lon] = at;
  return lat >= HIKE.south && lat <= HIKE.north && lon >= HIKE.west && lon <= HIKE.east;
}

/** Without `now`, whatever month it was when it came. */
function isMonth(month, now) {
  if (typeof month !== "string" || !/^20\d\d-(0[1-9]|1[0-2])$/.test(month) || month < "2015-01") return false;
  // Where a day begins first it is 14 hours later than in Greenwich.
  return now === undefined || month <= new Date(now + 14 * 3_600_000).toISOString().slice(0, 7);
}

/** What was sent, but for the picture. Throws `Refused`. */
function fieldsIn({ id, trail, at, month, asked }, now) {
  if (!isID(id)) throw new Refused(400, "unreadable");
  // First, as a later text may come with other rules for the rest.
  if (!ASKED.includes(asked)) throw new Refused(409, "ask");
  if (typeof trail !== "string" || !/^[a-z0-9-]{1,100}$/.test(trail) || !isPlace(at) || !isMonth(month, now)) throw new Refused(400, "place");
  return { id, trail, at: [at[0], at[1]], month, asked };
}

/** A photo that was sent, as it may be stored: these fields, and the bytes of its picture. Throws `Refused`. What is cheap comes first. */
export async function photoIn(sent, now) {
  const photo = fieldsIn(sent, now);
  const no = new Refused(400, "picture");
  if (typeof sent.picture !== "string" || sent.picture.length > 4 * Math.ceil(ARRIVING.heaviest / 3)) throw no;
  let picture;
  try {
    picture = Uint8Array.fromBase64(sent.picture, { lastChunkHandling: "strict" });
  } catch {
    throw no;
  }
  if (faultOf(picture, ARRIVING)) throw no;
  return { photo: { ...photo, sha256: await nameOf(picture) }, picture };
}

/** `sha256` is the one of the picture as it came. So the same photo is the same text, also when that picture is gone. */
export const toStore = ({ trail, at, month, asked, sha256 }, account) => JSON.stringify({ format: 1, account, trail, at, month, asked, sha256 });

const isHash = (text) => typeof text === "string" && /^[0-9a-f]{64}$/.test(text);

/** A photo as it is in the storage, with its account. Null when the service can't have written it. */
export function storedPhoto(text, id) {
  const stored = jsonOf(text);
  if (!isObject(stored) || stored.format !== 1 || !isHash(stored.account) || !isHash(stored.sha256)) return null;
  // The number of the text held when it came.
  if (!Number.isSafeInteger(stored.asked)) return null;
  try {
    return { ...fieldsIn({ ...stored, id, asked: ASKED[0] }), asked: stored.asked, sha256: stored.sha256, account: stored.account };
  } catch {
    return null;
  }
}

/** What an account has of photos. One from before there were any has nothing. Undefined when that can't be read. Its routes are another matter. */
export function photosOf(own) {
  const { photos = {}, gonePhotos = [] } = own;
  return isObject(photos) && Array.isArray(gonePhotos) ? { photos, gonePhotos } : undefined;
}

/**
 * What the check said about a photo. `outcome` is
 *
 *   waits     Not done. With `tries`, and `again` for the next one. `by` and `at` only while somebody is at it (`isAsked`).
 *   person    Somebody has to look, with the questions that are `open`. None of them: as somebody looks at every photo.
 *   refused   With the `reason`. The timer deletes it.
 *   held      With `because`. The timer takes it to where those are (held.js).
 *
 * `closed` is there from when it is settled that the photo goes, and never goes away again (`close` in gone.js). With it, `saw` has the reports of then,
 * and `by` is another one each time.
 * `freed` comes last: the photo is long gone, nobody touches this any more, and the timer deletes it with its next turn.
 *
 * Undefined when the service can't have written it.
 */
export function storedCheck(text) {
  const check = jsonOf(text);
  if (!isObject(check)) return undefined;
  const { outcome, open, sha256, bytes, width, height } = check;
  if (outcome === "waits" || outcome === "held") return check;
  if (outcome === "refused") return { ...check, reason: REASONS.includes(check.reason) ? check.reason : "other" };
  if (!isForPeople(outcome) || !Array.isArray(open) || !isHash(sha256) || ![bytes, width, height].every((number) => Number.isSafeInteger(number) && number > 0)) return undefined;
  return check;
}
/** Somebody has the check look at it, or was cut off while they did. */
export const isAsked = (check) => check?.outcome === "waits" && check.at !== undefined;
/** ms. Longer than a request can take, or a turn for one photo. For so long a photo belongs to the turn that looks at it, and its ID to whoever deletes it. */
export const OWN = 600_000;
export const isBusy = (at) => Math.abs(Date.now() - Number(at ?? NaN)) < OWN;

/** Nobody gets to see a photo before the check has said this, and nobody but the person who reviews before that one has approved it. */
export const isForPeople = (outcome) => outcome === "person";

/** The reason in a mark of the review. */
export function reasonIn(text) {
  const reason = jsonOf(text)?.reason;
  return REASONS.includes(reason) ? reason : "other";
}

/** The reports that a person has looked at. Undefined when that can't be read. Then none was. */
export function keptIn(text) {
  const reasons = jsonOf(text)?.reasons;
  return Array.isArray(reasons) ? REPORTS.filter((reason) => reasons.includes(reason)) : undefined;
}

/** The reports by photo, from their names. */
export function reportsIn(names) {
  const found = new Map();
  for (const name of names) {
    const [id, reason] = name.split("/");
    if (REPORTS.includes(reason)) found.set(id, [...(found.get(id) ?? []), reason]);
  }
  return found;
}

/** The reports of one photo: those that nobody has looked at yet, and `settled`, those that a person has looked at and left. */
export async function reportsOf(storage, id) {
  const found = await namesIn(storage, `reports/${id}`);
  const kept = await storage.get(AT.kept(id));
  const settled = (kept && keptIn(await kept.text())) || [];
  return { reports: REPORTS.filter((reason) => found.has(reason) && !settled.includes(reason)), settled };
}

/**
 * Whether a photo may be evidence: a child and something sexual are both open from the check, or were reported, no matter which is from where and whether
 * a person has left it since. Then nobody says "no" to it, and it is only deleted after it was put away (held.js).
 */
export function isLocked({ open = [], reports = [], settled = [] }) {
  const reported = [...reports, ...settled];
  return (open.includes("child") || reported.includes("child")) && (open.includes("sexual") || reported.includes("intimate"));
}

/** The reports that can make a photo evidence. */
export const GRAVE = ["child", "intimate"];
/**
 * What such a report, or a person who hands a photo over, writes down with the picture itself in it. So whatever becomes of the photo in the same
 * moment, all that is needed to put it away is there as soon as anybody has said so. Undefined when the photo is gone, or its picture is as it is going.
 * `more` gives what else is written down, once the bytes of the picture are there.
 */
export async function witnessed(storage, id, more) {
  const there = await storage.get(AT.photo(id));
  const check = await storage.get(AT.check(id));
  // Pictures go before photos. So where there is one now, the two above were whole.
  const picture = there && (await storage.get(AT.picture(id)));
  if (!there) return undefined;
  if (!picture) {
    const now = await storage.get(AT.check(id));
    if (!(await storage.head(AT.photo(id))) || (now && storedCheck(await now.text())?.closed)) return undefined;
  }
  const photo = storedPhoto(await there.text(), id) ?? { id, account: there.customMetadata?.account };
  const open = check && storedCheck(await check.text())?.open;
  const bytes = picture ? new Uint8Array(await picture.arrayBuffer()) : undefined;
  let letters = "";
  for (let at = 0; at < bytes?.length; at += 32_768) letters += String.fromCharCode(...bytes.subarray(at, at + 32_768));
  const text = JSON.stringify({ format: 1, ...(await more?.(bytes)), photo, arrived: there.uploaded, open, picture: letters ? btoa(letters) : undefined });
  return { text, photo, arrived: there.uploaded, bytes };
}
/** The same from what was written: `{ photo, arrived, open, drawn, looked }`, or undefined when it has no picture. */
export function witnessIn(text) {
  const { photo, arrived, open, looked, picture } = jsonOf(text) ?? {};
  if (typeof picture !== "string" || !isObject(photo)) return undefined;
  try {
    return { photo, arrived, open: Array.isArray(open) ? open : [], looked, drawn: Uint8Array.from(atob(picture), (letter) => letter.charCodeAt(0)) };
  } catch {
    return undefined;
  }
}

/** A photo of the list. `id` comes first, as with routes. */
export const entry = ({ id, trail, at, month }, { sha256, bytes, width, height }) => JSON.stringify({ id, trail, at, month, sha256, bytes, width, height });

/** The newest month first, and by the IDs in it, which are random. No more than phones take. */
export function inOrder(lines) {
  // No other field can have this in it.
  const keyed = lines.map((line) => [line.slice(line.indexOf('"month":"') + 9).slice(0, 7), line]);
  keyed.sort(([one, a], [two, b]) => (one === two ? (a < b ? -1 : 1) : one > two ? -1 : 1));
  const kept = [];
  let bytes = 200;
  for (const [, line] of keyed) {
    bytes += line.length + 2;
    if (kept.length >= LIST.photos || bytes > LIST.bytes) break;
    kept.push(line);
  }
  return kept;
}
