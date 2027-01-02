// What a person does with the photos that hikers offer (../README.md, "The modules for reviewing photos"). For any page or command: no log, no server,
// nothing but the two storages that are given, `{ photos, routes }`. The Worker carries out what is decided here (timer.js).
import { Problem } from "../routes/problem.js";
import { AT as ROUTES, each, inFolder, isID, namesIn, storedAccount, unreadableIn } from "../routes/route.js";
import { AT, isForPeople, isLocked, keptIn, photosOf, reasonIn, REASONS, REPORTS, reportsIn, reportsOf, storedCheck, storedPhoto } from "./photo.js";
import { nameOf } from "./picture.js";

export { isLocked };

const gone = () => new Problem("gone", "This photo is gone. The hiker may have taken it back.");
const unreadable = (what) => new Problem("unreadable", `${what} can't be read.`);
const textAt = async (storage, key) => (await storage.get(key))?.text();

/**
 * What the account of a photo says about it: "fine", "blocked", or "gone" when it doesn't list it, is being deleted or isn't there. Undefined when it
 * can't be read. Then nobody knows.
 */
async function accountSays(routes, account, id) {
  if (await routes.get(ROUTES.blocked(account))) return "blocked";
  const text = await textAt(routes, ROUTES.account(account));
  if (text === undefined) return "gone";
  const own = storedAccount(text);
  if (own?.deleting) return "gone";
  const mine = own && photosOf(own);
  return mine && (Object.hasOwn(mine.photos, id) ? "fine" : "gone");
}

const shaIn = (text) => {
  try {
    return JSON.parse(text)?.sha256;
  } catch {
    return undefined;
  }
};

/**
 * IDs: what waits for a person, the oldest first, what is published, what was reported and is hidden now, and how many the check isn't done with.
 * Opens no picture. An account is only looked into for those that wait or were reported.
 */
export async function overview({ photos, routes }) {
  const withMore = { include: ["customMetadata"] };
  // A mark comes after its photo. So the photos are last, and what is missing then is gone.
  const [refused, approved, reports] = [new Set([...(await namesIn(photos, "refused")), ...(await namesIn(photos, "handed"))]), await namesIn(photos, "approved"), reportsIn(await namesIn(photos, "reports"))];
  const checks = new Map();
  for await (const [id, { customMetadata }] of inFolder(photos, "checks", withMore)) checks.set(id, customMetadata?.outcome);
  // Not every storage gives the metadata with the names.
  await each([...checks].filter(([, outcome]) => !outcome), async ([id]) => checks.set(id, storedCheck((await textAt(photos, AT.check(id))) ?? "")?.outcome ?? "unreadable"));
  const there = [];
  for await (const [id, { customMetadata, uploaded }] of inFolder(photos, "photos", withMore)) if (isID(id)) there.push({ id, account: customMetadata?.account, uploaded });
  await each(there.filter(({ account }) => !account), async (photo) => (photo.account = storedPhoto((await textAt(photos, AT.photo(photo.id))) ?? "", photo.id)?.account));
  const going = await namesIn(photos, "going");
  const accounts = new Set();
  for await (const [account, { customMetadata }] of inFolder(routes, "accounts", withMore)) if (!customMetadata?.deleting) accounts.add(account);
  const blocked = await namesIn(routes, "blocked");

  const left = there.filter(({ id, account }) => !refused.has(id) && !going.has(id) && (!account || (accounts.has(account) && !blocked.has(account))));
  const checking = left.filter(({ id }) => (checks.get(id) ?? "waits") === "waits").length;
  const isPublic = ({ id }) => checks.get(id) === "person" && approved.has(id);
  const waiting = left.filter((photo) => checks.get(photo.id) === "person" && !isPublic(photo));
  const reported = new Map();
  await each(left.filter((photo) => isPublic(photo) && reports.has(photo.id)), async (photo) => {
    const { reports: open } = await reportsOf(photos, photo.id);
    if (open.length) reported.set(photo.id, open);
  });
  const listed = new Map();
  const mine = [...waiting, ...left.filter(({ id }) => reported.has(id))];
  await each(new Set(mine.map(({ account }) => account).filter(Boolean)), async (account) => {
    const own = storedAccount((await textAt(routes, ROUTES.account(account))) ?? "");
    listed.set(account, own && photosOf(own)?.photos);
  });
  // One whose account can't be read is still there, so that somebody sees it.
  const isListed = ({ id, account }) => !listed.get(account) || Object.hasOwn(listed.get(account), id);
  waiting.sort((a, b) => (a.uploaded ?? 0) - (b.uploaded ?? 0) || (a.id < b.id ? -1 : 1));
  return {
    waiting: waiting.filter(isListed).map(({ id }) => id),
    published: left.filter((photo) => isPublic(photo) && !reported.has(photo.id)).map(({ id }) => id),
    reported: left.filter((photo) => reported.has(photo.id) && isListed(photo)).map(({ id }) => ({ id, reasons: reported.get(id) })),
    checking,
    unreadable: await unreadableIn(photos),
  };
}

/**
 * A photo with its state. Null when it is gone: taken back, deleted, or not listed by its account. And also while the check isn't done with it, as
 * nobody may see it then. Throws when its account is blocked, as all of its photos go by themselves.
 */
export async function readPhoto(stores, id) {
  const { photos, routes } = stores;
  const text = isID(id) ? await textAt(photos, AT.photo(id)) : undefined;
  if (text === undefined) return null;
  const photo = storedPhoto(text, id);
  if (!photo) throw unreadable("This photo");
  const { account, trail, at, month } = photo;
  const says = await accountSays(routes, account, id);
  // Whichever upload the mark is about: Cloudflare's REST API doesn't say.
  if (says === "gone" || (await photos.get(AT.going(id)))) return null;
  if (says === "blocked") throw new Problem("blocked", "The account of this photo is blocked. The photo goes by itself.");
  const said = await textAt(photos, AT.check(id));
  const check = said === undefined ? { outcome: "waits" } : storedCheck(said);
  if (!check) throw unreadable("What the check said about this photo");
  // Closed: it is settled that it goes.
  if (!isForPeople(check.outcome) || check.closed) return null;

  const { open, sha256, bytes, width, height } = check;
  const read = { id, trail, at, month, account, state: "waiting", open, ...(await reportsOf(photos, id)), sha256, bytes, width, height };
  const refused = await textAt(photos, AT.refused(id));
  if (await photos.get(AT.handed(id))) return { ...read, state: "refused", reason: "other" };
  if (refused !== undefined) return { ...read, state: "refused", reason: reasonIn(refused) };
  const approved = await textAt(photos, AT.approved(id));
  if (approved !== undefined && shaIn(approved) === sha256) {
    return { ...read, state: read.reports.length ? "hidden" : "published" };
  }
  // One that is published stays, and can be taken down. But nobody decides about one that may have been taken back.
  if (!says) throw unreadable("The account of this photo");
  return read;
}

async function photoIn(stores, id, states) {
  const photo = await readPhoto(stores, id);
  if (!photo) throw gone();
  if (states && !states.includes(photo.state)) throw new Problem("state", `This photo is ${photo.state}, so that can't be done.`);
  return photo;
}

/** The picture as it was drawn anew. Null whenever `readPhoto` gives that. */
export async function readPicture(stores, id) {
  if (!(await readPhoto(stores, id))) return null;
  const there = await stores.photos.get(AT.picture(id));
  return there && new Uint8Array(await there.arrayBuffer());
}

const write = async (storage, key, what) => void (await storage.put(key, JSON.stringify({ format: 1, ...what })));
const changed = (message) => new Problem("changed", message);
const isSame = (one, other) => one.sha256 === other.sha256 && one.trail === other.trail && one.month === other.month && one.at?.join() === other.at.join();

/** The photo as it is now, if it is still the one that was shown. */
async function shown(stores, photo) {
  const now = await photoIn(stores, photo?.id);
  if (!isSame(photo, now)) throw changed("The photo isn't the one that was shown.");
  return now;
}
/** Whether what is left open to decide was all shown. */
const hasOther = (photo, reports) => reports.some((reason) => !photo.reports?.includes(reason));

/** A person has seen this photo and wants others to see it. The Worker looks once more, and puts it onto the next list. */
export async function approve(stores, photo) {
  const now = await shown(stores, photo);
  if (hasOther(photo, now.reports)) throw changed("Somebody has reported this photo since it was shown.");
  if (now.state !== "waiting" && now.state !== "published") throw new Problem("state", `This photo is ${now.state}, so that can't be done.`);
  await write(stores.photos, AT.approved(now.id), { sha256: now.sha256 });
}

/** Others may have it already. */
const isPublic = async (photos, id) => Boolean(await photos.get(AT.approved(id)));

const refuse = (states) => async (stores, id, reason, { sha256 } = {}) => {
  if (!REASONS.includes(reason)) throw new Problem("reason", "There is no such reason.");
  let photo;
  try {
    photo = await photoIn(stores, id, states);
    if (sha256 !== undefined && photo.sha256 !== sha256) throw changed("The photo isn't the one that was shown.");
  } catch (error) {
    // A damaged file may not keep a photo on the phones of others.
    if (!(error.code === "unreadable" && states.includes("published") && (await isPublic(stores.photos, id)))) throw error;
    // Also then only the picture that was shown, if one was.
    const picture = sha256 !== undefined && (await stores.photos.get(AT.picture(id)));
    if (sha256 !== undefined && !(picture && (await nameOf(new Uint8Array(await picture.arrayBuffer()))) === sha256)) throw changed("Nobody can tell whether this is the photo that was shown.");
    const check = storedCheck((await textAt(stores.photos, AT.check(id))) ?? "");
    photo = { open: check?.open, ...(await reportsOf(stores.photos, id)) };
  }
  if (await stores.photos.get(AT.handed(id))) throw new Problem("locked", "Somebody has handed this photo over to those that are held.");
  if (isLocked(photo)) throw new Problem("locked", "This photo may be evidence, as it may show a child and something sexual. It can only be handed over to those that are held.");
  await write(stores.photos, AT.refused(id), { reason });
};
/** It isn't used. The Worker deletes it, and the hiker reads why. With `sha256`, only if that is still the picture that is there. */
export const decline = refuse(["waiting", "refused"]);
/** The same for one that is published already, or hidden. */
export const takeDown = refuse(["published", "hidden", "refused"]);

/** A person has looked at what this photo was reported for, and leaves it as it is. Only for the reports that were shown with it. */
export async function keep(stores, photo) {
  const now = await shown(stores, photo);
  if (now.state !== "hidden" && now.state !== "published") throw new Problem("state", `This photo is ${now.state}, so that can't be done.`);
  // What shows a photo again needs an account that says so. What takes one away doesn't.
  if (!(await accountSays(stores.routes, now.account, now.id))) throw unreadable("The account of this photo");
  const before = await textAt(stores.photos, AT.kept(now.id));
  const settled = [...((before !== undefined && keptIn(before)) || []), ...(photo.reports ?? [])];
  const reasons = REPORTS.filter((reason) => settled.includes(reason));
  if (reasons.length) await write(stores.photos, AT.kept(now.id), { reasons });
  // After that, so that none is missed. It stays hidden for the other one.
  if ((await reportsOf(stores.photos, now.id)).reports.length) throw changed("Somebody has reported this photo for something else since it was shown.");
}
