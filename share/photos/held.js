// What happens with a photo that may be the worst there is: a child and nudity can both not be ruled out, a model refused to look at it, or a person
// says that it has to be reported. Each is an alert that one person settles soon: delete it, or report it. Only this file knows how holding works, and
// nothing else may (../README.md, "What is held"). Nothing else ever changes or deletes one.
//
// Each has a folder, v1/<ID>-<SHA-256 of the picture as it came>/, with
//
//   came.jpg, drawn.jpg   The picture as it came, and as it was drawn anew.
//   about.json            What is known of it, written last. Whoever reads it ignores the fields that they don't know, so others can be added.
//   looked.json           When a person first looked at it.
//   others/               Once it is reported: what was still there of the account and its other photos, each file as it was.
//   report.json           The number of the report, when that was, and until when all of this has to be kept.
import { Problem } from "../routes/problem.js";
import { block } from "../routes/review.js";
import { AT as ROUTES, each, inFolder, isID, jsonOf, storedAccount } from "../routes/route.js";
import { AT, isForPeople, marksOf, photosOf, storedCheck, storedPhoto } from "./photo.js";
import { nameOf } from "./picture.js";

/** ms. An alert that has waited longer than this stops the service, until somebody settles it. */
const PATIENCE = 72 * 3_600_000;
const NAME = /^[0-9a-f]{32}-(?:[0-9a-f]{64}|unknown)$/;
const PICTURES = { came: "came.jpg", drawn: "drawn.jpg" };

/** What `lookAtHeld` can give of one. */
const picturesIn = (files) => Object.keys(PICTURES).filter((which) => files.has(PICTURES[which]));

const gone = () => new Problem("gone", "There is no such photo any more.");
const at = (name, file) => `v1/${name}/${file}`;
const isTime = (time) => typeof time === "string" && !Number.isNaN(Date.parse(time));
/** What a file says, or null when it isn't there. One that can't be read says nothing, but it is there. */
async function jsonAt(storage, key) {
  const there = await storage.get(key);
  if (!there) return null;
  const said = jsonOf(await there.text());
  return typeof said === "object" && said !== null ? said : {};
}

/** The files of each folder that begins like this, with when each was written. */
async function folders(storage, name = "") {
  const found = new Map();
  for (let cursor; ; ) {
    const page = await storage.list({ prefix: `v1/${name}`, ...(cursor && { cursor }) });
    for (const { key, uploaded } of page.objects) {
      const [, folder, ...file] = key.split("/");
      if (!found.has(folder)) found.set(folder, new Map());
      found.get(folder).set(file.join("/"), uploaded);
    }
    if (!page.truncated) return found;
    if (page.cursor === cursor) throw new Error("The list of the storage doesn't end");
    cursor = page.cursor;
  }
}
const filesOf = async (storage, name) => (NAME.test(name) && (await folders(storage, `${name}/`)).get(name)) || null;

/** Writes what isn't there yet. The storage may be locked, and then it takes nothing where something is, whatever the condition. So `files` come first. */
async function once(storage, name, files, file, what) {
  if (!files.has(file)) await storage.put(at(name, file), what, { onlyIf: new Headers({ "If-None-Match": "*" }) });
}

/**
 * Puts a photo away, with everything that a report would need. Done twice, it is there once, also when the rest was deleted in between. What isn't
 * known any more is left out: better that than not at all.
 *
 * @param storage The one for held photos.
 * @param {{ id: string, account?: string, trail?: string, at?: number[], month?: string, asked?: number, sha256?: string, arrived?: Date, because?: object }} photo
 * `because` has the answers of the form that led to this (`child`, `sexual`), or `refused` when a model refused to look, or `person`.
 * @param {{ came?: Uint8Array, drawn?: Uint8Array }} pictures As it came, and as it was drawn anew.
 */
export async function hold(storage, { id, account, trail, at: place, month, asked, sha256, arrived, because }, pictures) {
  const name = `${id}-${sha256 ?? (pictures.came ? await nameOf(pictures.came) : "unknown")}`;
  const same = await folders(storage, `${id}-`);
  if (same.size && !sha256 && !pictures.came && !pictures.drawn) return;
  const there = same.get(name) ?? new Map();
  const files = {};
  for (const [which, file] of Object.entries(PICTURES)) {
    const bytes = pictures[which];
    if (!bytes) continue;
    await once(storage, name, there, file, bytes);
    files[file] = { sha256: await nameOf(bytes), bytes: bytes.length };
  }
  // Last, so where this is, all is there.
  await once(storage, name, there, "about.json", JSON.stringify({ format: 1, id, account, trail, at: place, month, asked, arrived, held: new Date(), because, files }));
}

/** A year, by the calendar. */
function yearAfter(time) {
  const until = new Date(time);
  until.setUTCFullYear(until.getUTCFullYear() + 1);
  return until.toISOString();
}

/** What is known of one without its pictures, and all that `about.json` says. */
async function read(storage, name, files) {
  const [about, looked, report] = [await jsonAt(storage, at(name, "about.json")), files.has("looked.json") && (await jsonAt(storage, at(name, "looked.json"))), files.has("report.json") && (await jsonAt(storage, at(name, "report.json")))];
  // A time that can't be read is when the file was written.
  const time = (said, file) => (isTime(said) ? said : (files.get(file) ?? new Date()).toISOString());
  const written = [...files.values()].filter(Boolean).sort((a, b) => a - b)[0];
  const reportedAt = report ? time(report.at, "report.json") : null;
  const row = {
    name, state: report ? "reported" : "waiting",
    // Without about.json, as when it was cut off: since the first of its files.
    held: isTime(about?.held) ? about.held : (written ?? new Date()).toISOString(),
    arrived: about?.arrived ?? null, because: about?.because ?? null, looked: looked ? time(looked.at, "looked.json") : null,
    pictures: picturesIn(files), report: report?.number ?? null, reportedAt, until: report ? (isTime(report.until) ? report.until : yearAfter(reportedAt)) : null,
  };
  return { row, about: about ?? {} };
}

async function rows(storage, isIt = () => true) {
  const found = [];
  await each([...(await folders(storage))].filter(([, files]) => isIt(files)), async ([name, files]) => found.push((await read(storage, name, files)).row));
  return found.sort((a, b) => Date.parse(a.held) - Date.parse(b.held) || (a.name < b.name ? -1 : 1));
}

/** How many wait for a person and since when the oldest does, how many are kept after a report, and how many of those are over their year. */
export async function held(storage) {
  const all = await rows(storage);
  const waiting = all.filter(({ state }) => state === "waiting");
  const reported = all.filter(({ state }) => state === "reported");
  return { waiting: waiting.length, oldest: waiting[0]?.held ?? null, reported: reported.length, due: reported.filter(({ until }) => Date.parse(until) <= Date.now()).length };
}

/** Whether an alert has waited for so long that no more photos may come in. Throws when that can't be told, and then none may either. */
export async function isOverdue(storage) {
  const [oldest] = await rows(storage, (files) => !files.has("report.json"));
  return Boolean(oldest) && Date.now() - Date.parse(oldest.held) > PATIENCE;
}

/** All of them without a picture, the oldest first. */
export const listHeld = (storage) => rows(storage);

/** One of them with everything that is written down about it, or null. */
export async function readHeld(storage, name) {
  const files = await filesOf(storage, name);
  if (!files) return null;
  const { row, about } = await read(storage, name, files);
  const { format, ...known } = about;
  return { ...known, ...row };
}

/** Notes when a person first looked. A report has to say truthfully whether somebody did. */
const noteLook = (storage, name, files) => once(storage, name, files, "looked.json", JSON.stringify({ format: 1, at: new Date() }));

/** The bytes of a picture, `"drawn"` or `"came"`, or null when there is no such one. It is written down first that somebody looked. If that fails, so does this. */
export async function lookAtHeld(storage, name, which) {
  const files = await filesOf(storage, name);
  if (!files) throw gone();
  const file = Object.hasOwn(PICTURES, which) ? PICTURES[which] : undefined;
  const there = file && (await storage.get(at(name, file)));
  if (!there) return null;
  const bytes = new Uint8Array(await there.arrayBuffer());
  await noteLook(storage, name, files);
  return bytes;
}

/** What says that it may go is the last to go. So where this is cut off, doing it again finishes it. */
async function deleteAll(storage, name, files, last) {
  const keys = [...files.keys()].filter((file) => file !== last).map((file) => at(name, file));
  for (let index = 0; index < keys.length; index += 1000) await storage.delete(keys.slice(index, index + 1000));
  await storage.delete(at(name, last));
}

/** It was harmless, or at least nothing to report. Only after somebody looked, unless there is no picture to look at. */
export async function clearHeld(storage, name) {
  const files = await filesOf(storage, name);
  if (!files) throw gone();
  if (files.has("report.json")) throw new Problem("reported", "This photo was reported. It has to be kept for a year.");
  if (!files.has("looked.json") && picturesIn(files).length) throw new Problem("unseen", "Nobody has looked at this photo yet.");
  await deleteAll(storage, name, files, "looked.json");
}

/** A reported one, once its year is over. */
export async function forgetHeld(storage, name) {
  const files = await filesOf(storage, name);
  if (!files) throw gone();
  if (!files.has("report.json")) throw new Problem("state", "This photo wasn't reported.");
  const { until } = (await read(storage, name, files)).row;
  if (!(Date.parse(until) <= Date.now())) throw new Problem("early", `This photo has to be kept until ${until.slice(0, 10)}.`);
  await deleteAll(storage, name, files, "report.json");
}

/**
 * Notes that a photo was reported to the CyberTipline, under this number, and that it is kept for a year from then. The law asks to keep too what helps
 * to understand it, so first all that is still there of the account is copied here. Last the account is blocked, and with that the Worker deletes its
 * photos elsewhere. Cut off anywhere, doing it again finishes it.
 */
export async function reportHeld({ photos, routes, held: storage }, name, number) {
  if (typeof number !== "string" || !/^[0-9]{1,20}$/.test(number)) throw new Problem("number", "The number of a report has only digits, and at most 20.");
  const files = await filesOf(storage, name);
  if (!files) throw gone();
  const { row, about } = await read(storage, name, files);
  if (row.state === "reported" && row.report !== number) throw new Problem("reported", "This photo was reported already, under another number.");
  const account = /^[0-9a-f]{64}$/.test(about.account) ? about.account : undefined;
  if (account) await copyOthers({ photos, routes, held: storage }, name, files, account);
  const now = new Date();
  await once(storage, name, files, "report.json", JSON.stringify({ format: 1, number, at: now, until: yearAfter(now) }));
  if (!account) throw new Problem("unreadable", "The report is noted. But nobody can tell whose photo this is, so nothing else was kept and nobody is blocked.");
  await block(routes, account);
}

/** The account, and its other photos with their pictures and with all that was said about them. */
async function copyOthers({ photos, routes, held: storage }, name, files, account) {
  const copy = async (from, key, file) => {
    if (files.has(file)) return;
    const there = await from.get(key);
    if (there) await once(storage, name, files, file, new Uint8Array(await there.arrayBuffer()));
  };
  const ids = new Set();
  for (const [folder, ending] of [["received", ".jpg"], ["photos", ".json"]]) {
    for await (const [id, { customMetadata }] of inFolder(photos, folder, { include: ["customMetadata"] }, ending)) if (customMetadata?.account === account) ids.add(id);
  }
  // Also what it lists, as the metadata of a file can be missing.
  const there = await routes.get(ROUTES.account(account));
  const own = there && storedAccount(await there.text());
  for (const id of Object.keys((own && photosOf(own)?.photos) ?? {})) if (isID(id)) ids.add(id);
  const reports = new Set();
  for await (const [report] of inFolder(photos, "reports")) reports.add(`v1/reports/${report}.json`);
  const keys = [...ids].flatMap((id) => [AT.photo(id), AT.received(id), AT.picture(id), ...marksOf(id).filter((key) => !key.startsWith("v1/reports/") || reports.has(key))]);
  await copy(routes, ROUTES.account(account), "others/account.json");
  await each(keys, (key) => copy(photos, key, `others/${key.slice(3)}`));
}

/**
 * A person who reviews says that a photo has to be reported. It is put away like one that the check holds, and then refused, so that the Worker takes
 * the rest away. Also when its account is blocked or has just taken it back: as long as it is there, it can be kept.
 *
 * @param {{ looked?: boolean }} how Only `true` when the person has really seen the picture clearly. A report has to be true about that.
 */
export async function handOver({ photos, held: storage }, id, { looked } = {}) {
  const there = isID(id) ? await photos.get(AT.photo(id)) : null;
  const said = there && (await photos.get(AT.check(id)));
  const outcome = said && (storedCheck(await said.text())?.outcome ?? said.customMetadata?.outcome);
  // Nobody has seen one that the check isn't done with.
  if (!isForPeople(outcome)) throw gone();
  const photo = storedPhoto(await there.text(), id) ?? { account: there.customMetadata?.account };
  const picture = await photos.get(AT.picture(id));
  const name = `${id}-${photo.sha256 ?? "unknown"}`;
  if (looked === true) await noteLook(storage, name, (await folders(storage, `${name}/`)).get(name) ?? new Map());
  await hold(storage, { ...photo, id, arrived: there.uploaded, because: { person: true } }, { drawn: picture ? new Uint8Array(await picture.arrayBuffer()) : undefined });
  await photos.put(AT.refused(id), JSON.stringify({ format: 1, reason: "other", held: true }));
}
