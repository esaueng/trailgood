// What happens with a photo that may be the worst there is: a child and nudity can both not be ruled out, a model refused to look at it, or a person
// says that it has to be reported. Each is an alert that one person settles soon: delete it, or report it. Only this file knows how holding works, and
// nothing else may (../README.md, "What is held"). Nothing else ever changes or deletes one.
//
// Each has a folder, v1/<ID>-<SHA-256 of the picture as it came>/, with
//
//   came.jpg, drawn.jpg   The picture as it came, and as it was drawn anew.
//   about.json            What is known of it, written last. Whoever reads it ignores the fields that they don't know, so others can be added.
//   looked.json           When a person first saw the picture clearly.
//   settled.json          What a person decided: that it is nothing to report, or the number of the report, when that was, and until when to keep all of this.
//   others/               Once it is reported: what was still there of the account and its other photos, each file as it was.
//   report.json           Written last: all of that is there, and the account is blocked.
//   destroyed.json        The police have asked to destroy its picture, with the SHA-256 of what was there. From then on none is kept here, and none comes back.
//
// settled.json is only written where there is none, so there is one decision and it stays, whoever else decides at the same time. Nothing is deleted
// before it is there. An alert that was cleared leaves it behind, and nothing else. So whoever still has the photo and puts it away once more finds out.
import { Problem } from "../routes/problem.js";
import { block } from "../routes/review.js";
import { AT as ROUTES, each, inFolder, isID, jsonOf, storedAccount } from "../routes/route.js";
import { AT, isForPeople, marksOf, photosOf, storedCheck, storedPhoto, witnessed, witnessIn } from "./photo.js";
import { nameOf } from "./picture.js";

const NOTHING_YET = new Headers({ "If-None-Match": "*" });
/** ms. An alert that has waited longer than this stops the service, until somebody settles it. */
const PATIENCE = 72 * 3_600_000;
const NAME = /^[0-9a-f]{32}-(?:[0-9a-f]{64}|unknown)$/;
const PICTURES = { came: "came.jpg", drawn: "drawn.jpg" };
/** What of `others/` can have a picture in it, also as text (`witnessed` in photo.js). */
const COPIES = /^others\/(?:received|pictures|handed|reports)\//;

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

/** Writes what isn't there yet. `files` only saves the work. */
async function once(storage, name, files, file, what, customMetadata) {
  if (!files.has(file)) await storage.put(at(name, file), what, { onlyIf: NOTHING_YET, ...(customMetadata && { customMetadata }) });
}

/** What was decided about one: null when nothing is, `cleared`, or that it was reported. One that can't be read counts as reported, without a number. */
const decisionOn = (storage, name) => jsonAt(storage, at(name, "settled.json"));
const isCleared = (decision) => decision?.cleared === true;
/** Deletes everything of one but the decision. */
async function empty(storage, name) {
  const files = (await folders(storage, `${name}/`)).get(name) ?? new Map();
  await remove(storage, name, [...files.keys()].filter((file) => file !== "settled.json"));
}
async function remove(storage, name, files) {
  for (let index = 0; index < files.length; index += 1000) await storage.delete(files.slice(index, index + 1000).map((file) => at(name, file)));
}

/**
 * Puts a photo away, with everything that a report would need. Done twice, it is there once, also when the rest was deleted in between. What isn't
 * known any more is left out: better that than not at all. One that a person has cleared isn't put away again. Gives its name.
 *
 * @param storage The one for held photos.
 * @param {{ id: string, account?: string, trail?: string, at?: number[], month?: string, asked?: number, sha256?: string, arrived?: Date, because?: object }} photo
 * `because` has the answers of the form that led to this (`child`, `sexual`), or `refused` when a model refused to look, or `unanswered` when nobody knows
 * what the check said, or `person`. `looked` is when a person saw it clearly before that.
 * @param {{ came?: Uint8Array, drawn?: Uint8Array }} pictures As it came, and as it was drawn anew.
 */
export async function hold(storage, { id, account, trail, at: place, month, asked, sha256, arrived, because, looked }, pictures) {
  const same = await folders(storage, `${id}-`);
  // Without the photo and the picture as it came, what is left belongs to what was put away before: that always comes before those are deleted.
  const sha = sha256 ?? (pictures.came && (await nameOf(pictures.came)));
  const name = sha ? `${id}-${sha}` : ([...same.keys()][0] ?? `${id}-unknown`);
  const there = same.get(name) ?? new Map();
  if (isCleared(there.has("settled.json") && (await decisionOn(storage, name)))) {
    await empty(storage, name);
    return name;
  }
  if (looked) await once(storage, name, there, "looked.json", JSON.stringify({ format: 1, at: looked }));
  const files = {};
  for (const [which, file] of Object.entries(PICTURES)) {
    const bytes = pictures[which];
    if (!bytes || there.has("destroyed.json")) continue;
    await once(storage, name, there, file, bytes);
    files[file] = { sha256: await nameOf(bytes), bytes: bytes.length };
  }
  // Last, so where this is, all is there.
  await once(storage, name, there, "about.json", JSON.stringify({ format: 1, id, account, trail, at: place, month, asked, arrived, held: new Date(), because, files }));
  // Somebody can have had its picture destroyed since this began.
  if (await storage.head(at(name, "destroyed.json"))) await remove(storage, name, Object.values(PICTURES));
  // Or cleared it. Then nobody sees what was written here, and `tidyHeld` deletes it.
  return name;
}

/** A year, by the calendar. */
function yearAfter(time) {
  const until = new Date(time);
  until.setUTCFullYear(until.getUTCFullYear() + 1);
  return until.toISOString();
}

/** What is known of one without its pictures, and all that `about.json` says. Null for one that was cleared, also when its files aren't all gone yet. */
async function read(storage, name, files) {
  // Nothing else was left of it.
  if (files.size === 1 && files.has("settled.json")) return null;
  const decision = files.has("settled.json") && (await decisionOn(storage, name));
  if (isCleared(decision)) return null;
  const [about, looked] = [await jsonAt(storage, at(name, "about.json")), files.has("looked.json") && (await jsonAt(storage, at(name, "looked.json")))];
  // A time that can't be read is when the file was written.
  const time = (said, file) => (isTime(said) ? said : (files.get(file) ?? new Date()).toISOString());
  const written = [...files.values()].filter(Boolean).sort((a, b) => a - b)[0];
  const reportedAt = decision ? time(decision.at, "settled.json") : null;
  const destroyed = files.has("destroyed.json") && (await jsonAt(storage, at(name, "destroyed.json")));
  const row = {
    // With a number but waiting: the report was cut off, and has to be entered once more.
    name, state: files.has("report.json") ? "reported" : "waiting",
    // Without about.json, as when it was cut off: since the first of its files.
    held: isTime(about?.held) ? about.held : (written ?? new Date()).toISOString(),
    arrived: about?.arrived ?? null, because: about?.because ?? null, looked: looked ? time(looked.at, "looked.json") : null,
    pictures: picturesIn(files), report: decision?.number ?? null, reportedAt, until: decision ? (isTime(decision.until) ? decision.until : yearAfter(reportedAt)) : null,
    destroyed: destroyed ? time(destroyed.at, "destroyed.json") : null,
  };
  return { row, about: about ?? {}, decision };
}
/** The same by name, with its files. Throws when there is none any more. */
async function one(storage, name) {
  const files = await filesOf(storage, name);
  const known = files && (await read(storage, name, files));
  if (!known) throw gone();
  return { files, ...known };
}

async function rows(storage, isIt = () => true) {
  const found = [];
  await each([...(await folders(storage))].filter(([, files]) => isIt(files)), async ([name, files]) => {
    const known = await read(storage, name, files);
    if (known) found.push(known.row);
  });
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

/** Whether a photo with this ID is or was here, also one that was cleared. Then nobody can send another one under it. */
export const wasHeld = async (storage, id) => (await folders(storage, `${id}-`)).size > 0;

/** All of them without a picture, the oldest first. */
export const listHeld = (storage) => rows(storage);

/** One of them with everything that is written down about it, or null. */
export async function readHeld(storage, name) {
  const files = await filesOf(storage, name);
  const one = files && (await read(storage, name, files));
  if (!one) return null;
  const { format, ...known } = one.about;
  return { ...known, ...one.row };
}

/** The bytes of a picture, `"drawn"` or `"came"`, or null when there is no such one. That alone isn't a look: whoever shows it clearly calls `sawHeld`. */
export async function lookAtHeld(storage, name, which) {
  await one(storage, name);
  const file = Object.hasOwn(PICTURES, which) ? PICTURES[which] : undefined;
  const there = file && (await storage.get(at(name, file)));
  return there ? new Uint8Array(await there.arrayBuffer()) : null;
}

/** Notes that a person has just seen the picture clearly. The first time counts. A report has to be true about whether somebody did, and nobody can clear it before. */
export async function sawHeld(storage, name) {
  const { files } = await one(storage, name);
  if (!picturesIn(files).length) throw new Problem("noPicture", "No picture of it is kept here, so nobody can have seen it.");
  await once(storage, name, files, "looked.json", JSON.stringify({ format: 1, at: new Date() }));
}

/** Finishes what was cut off after somebody cleared one, or had its picture destroyed. That never changes again, so nothing that anybody needs can be there. */
export async function tidyHeld(storage) {
  const all = await folders(storage);
  for (const [name, files] of all) {
    if (files.has("destroyed.json")) await destroy(storage, all, name);
    else if (files.size > 1 && files.has("settled.json") && isCleared(await decisionOn(storage, name))) await empty(storage, name);
  }
}

/**
 * Deletes its picture, and each copy of it that was kept with another alert. What was written down with the picture in it stays, but for the picture.
 *
 * The ID doesn't say whether a copy is of this picture: once a photo is long gone, somebody can send another one under its ID. So each says itself which
 * photo it is of, by the SHA-256 of that as it came (`copyOthers`), or has the SHA-256 of a picture that was here.
 */
async function destroy(storage, all, name) {
  const [id, came] = name.split("-");
  const [about, destroyed] = await Promise.all(["about.json", "destroyed.json"].map((file) => jsonAt(storage, at(name, file))));
  const own = new Set([came, ...Object.values(about?.files ?? {}).map((file) => file?.sha256), ...(destroyed?.sha256 ?? [])].filter(Boolean));
  await remove(storage, name, Object.values(PICTURES).filter((file) => all.get(name)?.has(file)));
  for (const [folder, files] of all) {
    const gone = [];
    await each([...files.keys()].filter((file) => COPIES.test(file) && file.split("/")[2].startsWith(id)), async (file) => {
      const there = await storage.get(at(folder, file));
      if (!there) return;
      const bytes = new Uint8Array(await there.arrayBuffer());
      if (file.endsWith(".jpg")) return (own.has(there.customMetadata?.photo) || own.has(await nameOf(bytes))) && gone.push(file);
      const text = new TextDecoder().decode(bytes);
      const said = jsonOf(text);
      // Nobody can read this, or tell whether the picture is still in it.
      if (typeof said !== "object" || said === null) return gone.push(file);
      const { picture, ...rest } = said;
      if (picture === undefined) return;
      const drawn = witnessIn(text)?.drawn;
      if (own.has(said.photo?.sha256) || (drawn && own.has(await nameOf(drawn)))) await storage.put(at(folder, file), JSON.stringify(rest));
    });
    await remove(storage, folder, gone);
  }
}
/** So that no copy is left of any that had to be destroyed, wherever it was cut off, or if one was just being made. */
async function destroyAgain(storage) {
  const all = await folders(storage);
  for (const [name, files] of all) if (files.has("destroyed.json")) await destroy(storage, all, name);
}

/**
 * For when the police ask to destroy the picture of one that was reported, as the law has it then (18 U.S.C. § 2258B). All that is known about it stays for
 * its year, and so do the other photos of the account, as nobody asked about those. That it has to go is written first. Cut off after that, the Worker
 * finishes it (`tidyHeld`).
 *
 * Only once the Worker has deleted the photo itself, as it does after a report, and has forgotten its ID, which is at least ten minutes later (gone.js).
 * Until then there is still a picture, or somebody who has read it can still be about to write it down. So it wouldn't be true that it is destroyed.
 */
export async function destroyHeld({ photos, held: storage }, name) {
  const { files, row } = await one(storage, name);
  if (row.state !== "reported") throw new Problem("state", "This photo wasn't reported, or that isn't finished.");
  const id = name.slice(0, 32);
  let isLeft = false;
  await each([AT.received(id), AT.picture(id), AT.photo(id), ...marksOf(id)], async (key) => {
    if (await photos.head(key)) isLeft = true;
  });
  if (isLeft) throw new Problem("later", "The service hasn't deleted all of this photo yet, so nothing was destroyed. It does that by itself after a report. Try again in half an hour.");
  const sha256 = [];
  for (const which of row.pictures) {
    const there = await storage.get(at(name, PICTURES[which]));
    if (there) sha256.push(await nameOf(new Uint8Array(await there.arrayBuffer())));
  }
  await once(storage, name, files, "destroyed.json", JSON.stringify({ format: 1, at: new Date(), sha256 }));
  await destroy(storage, await folders(storage), name);
}

/**
 * It was harmless, or at least nothing to report. Only after somebody looked, unless there is no picture to look at. That it is cleared is written first,
 * and only if nobody has reported it. So either this is written, and a report finds that the alert is gone, or the report is, and nothing is deleted.
 * Cut off after that, the Worker finishes it (`tidyHeld`). Nobody sees it meanwhile.
 */
export async function clearHeld(storage, name) {
  const { files } = await one(storage, name);
  if (!files.has("settled.json") && !files.has("looked.json") && picturesIn(files).length) throw new Problem("unseen", "Nobody has looked at this photo yet.");
  await storage.put(at(name, "settled.json"), JSON.stringify({ format: 1, cleared: true, at: new Date() }), { onlyIf: NOTHING_YET });
  if (!isCleared(await decisionOn(storage, name))) throw new Problem("reported", "This photo was reported. It has to be kept for a year.");
  await empty(storage, name);
}

/** A reported one, once its year is over. The decision is the last to go, and never changes. So where this is cut off, there is nothing else left, or doing it again finishes it. */
export async function forgetHeld(storage, name) {
  const { files, row, decision } = await one(storage, name);
  if (!decision) throw new Problem("state", "This photo wasn't reported.");
  if (!(Date.parse(row.until) <= Date.now())) throw new Problem("early", `This photo has to be kept until ${row.until.slice(0, 10)}.`);
  await remove(storage, name, [...files.keys()].filter((file) => file !== "settled.json"));
  await storage.delete(at(name, "settled.json"));
}

/**
 * Notes that a photo was reported to the CyberTipline, under this number, and that it is kept for a year from then. That is written first, and only if
 * nobody has cleared it, so from then on nobody can. The law asks to keep too what helps to understand it: all that is still there of the account is
 * copied here. Then the account is blocked, and with that the Worker deletes its photos elsewhere. Only after all that it counts as reported. Cut off
 * anywhere, it still waits, with its number, and doing it again finishes it.
 */
export async function reportHeld({ photos, routes, held: storage }, name, number) {
  if (typeof number !== "string" || !/^[0-9]{1,20}$/.test(number)) throw new Problem("number", "The number of a report has only digits, and at most 20.");
  const { files, about } = await one(storage, name);
  const now = new Date();
  const mine = JSON.stringify({ format: 1, number, at: now, until: yearAfter(now) });
  const key = at(name, "settled.json");
  if (!(await storage.put(key, mine, { onlyIf: NOTHING_YET }))) {
    const there = await storage.get(key);
    const decision = there && jsonOf(await there.text());
    if (!there || isCleared(decision)) throw new Problem("gone", "Somebody else has just settled this photo as nothing to report, and it is deleted.");
    // One that can't be read says nothing, and would be in the way for ever.
    if (typeof decision?.number !== "string") await storage.put(key, mine, { onlyIf: { etagMatches: there.etag } });
    else if (decision.number !== number) throw new Problem("reported", "This photo was reported already, under another number.");
  }
  if (files.has("report.json")) return;
  // It is just being put away, or that was cut off and comes again.
  if (!files.has("about.json")) throw new Problem("unreadable", "The report is noted. But this photo isn't all here yet. Enter the number once more in a few minutes.");
  const account = /^[0-9a-f]{64}$/.test(about.account) ? about.account : undefined;
  if (account) {
    await copyOthers({ photos, routes, held: storage }, name, files, account);
    // One of those pictures can have been destroyed while it was copied.
    await destroyAgain(storage);
    await block(routes, account);
  }
  await once(storage, name, files, "report.json", '{"format":1}');
  if (!account) throw new Problem("unreadable", "The report is noted. But nobody can tell whose photo this is, so nothing else was kept and nobody is blocked.");
}

/** The account, and its other photos with their pictures and with all that was said about them. */
async function copyOthers({ photos, routes, held: storage }, name, files, account) {
  const copy = async (from, key, file, photo) => {
    if (files.has(file)) return;
    const there = await from.get(key);
    if (there) await once(storage, name, files, file, new Uint8Array(await there.arrayBuffer()), photo && { photo });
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
  const keys = [];
  await each([...ids], async (id) => {
    const sent = await photos.get(AT.photo(id));
    // Each copy says which photo it is of. Later nothing else may tell: the picture can be damaged by then, and what the check said about it gone.
    const photo = sent && storedPhoto(await sent.text(), id)?.sha256;
    const marks = marksOf(id).filter((key) => !key.startsWith("v1/reports/") || reports.has(key));
    keys.push(...[AT.photo(id), AT.received(id), AT.picture(id), ...marks].map((key) => [key, photo]));
  });
  await copy(routes, ROUTES.account(account), "others/account.json");
  await each(keys, ([key, photo]) => copy(photos, key, `others/${key.slice(3)}`, photo));
}

/**
 * A person who reviews says that a photo has to be reported. It is put away like one that the check holds, and then refused, so that the Worker takes
 * the rest away. Also when its account is blocked or has just taken it back: as long as it is there, it can be kept.
 *
 * That it is handed over is written first, with the picture in it (`witnessed` in photo.js). So whatever becomes of the photo at the same time, and
 * also when it can't be put away now, the Worker does that later from there (gone.js).
 *
 * @param {{ looked?: boolean, sha256?: string }} how `looked`: only `true` when the person has really seen the picture clearly. A report has to be true about
 * that. `sha256`: that of the picture that was shown, as in `readPhoto`. If another one is there by now under the same ID, this is `changed`. If a file
 * is damaged, so that nobody can tell, it is handed over all the same, and nobody has looked at it yet.
 * @returns {Promise<string>} The name of the alert.
 */
export async function handOver({ photos, held: storage }, id, { looked, sha256 } = {}) {
  const there = isID(id) ? await photos.get(AT.photo(id)) : null;
  const said = there && (await photos.get(AT.check(id)));
  const check = said ? storedCheck(await said.text()) : undefined;
  const outcome = check?.outcome ?? said?.customMetadata?.outcome;
  // Nobody has seen one that the check isn't done with.
  if (!isForPeople(outcome)) throw gone();
  if (sha256 !== undefined && check && check.sha256 !== sha256) throw new Problem("changed", "This isn't the photo that was shown.");
  let seen = looked === true ? new Date().toISOString() : undefined;
  const witness = await witnessed(photos, id, async (bytes) => {
    // A look only counts for the very bytes that are put away. They can be damaged, or what was said about them.
    const isIt = bytes ? (await nameOf(bytes)) === sha256 : Boolean(check);
    if (sha256 !== undefined && !isIt) seen = undefined;
    return { looked: seen };
  });
  if (!witness) {
    // The Worker is just deleting it. If somebody handed it over before, it was put away.
    for (const name of (await folders(storage, `${id}-`)).keys()) {
      if (sha256 === undefined || (await jsonAt(storage, at(name, "about.json")))?.files?.[PICTURES.drawn]?.sha256 === sha256) return name;
    }
    throw gone();
  }
  // That somebody has seen it is never written over by somebody who hasn't, nor the picture by nothing.
  await photos.put(AT.handed(id), witness.text, seen && witness.bytes ? {} : { onlyIf: NOTHING_YET });
  const name = await hold(storage, { ...witness.photo, id, arrived: witness.arrived, because: { person: true }, looked: seen }, { drawn: witness.bytes });
  await photos.put(AT.refused(id), JSON.stringify({ format: 1, reason: "other" }));
  return name;
}
