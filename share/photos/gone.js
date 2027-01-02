// How photos leave the storage for good, by the same rules as routes (../routes/gone.js): first a mark that it is being taken back, then the account
// forgets it, then it goes, and last the mark. So whatever is cut off in between is finished by the timer (timer.js).
//
// Nothing that may be evidence is lost on the way. R2 can't delete only if nothing has changed, so that is settled before, in one file: checks/<id>. It
// is only changed if it is still the version that was read, and whoever wants a photo to go first writes there that it is `closed`. That decides each race:
//
//   The check looks at it    It has written that there too. So either the photo is closed, and the check never begins, or the check is at it, and then
//                            nothing goes before its answer is there. When that never comes, nobody knows if it was the worst, and it is put away.
//   Somebody reports it, or  They write their file first and then look here. Whoever closes a photo looks for those files after that. So one of them sees
//   hands it over            the other: the photo is put away before it is deleted, or by whoever came too late, as long as there is a picture.
//
// What is closed stays so, and is put away again before each try to delete it. held.js knows what a person has settled meanwhile. checks/<id> goes after
// everything else. While it is there, no other photo can come under that ID (`send` in service.js).
import { begun, edit, mark as note, sameAs, takeOff, turned, Unreadable } from "../routes/gone.js";
import { AT as ROUTES, each, inFolder, jsonOf } from "../routes/route.js";
import { hold } from "./held.js";
import { AT, isAsked, isBusy, isForPeople, isLocked, keptIn, marksOf, photosOf, reportsOf, storedCheck, storedPhoto } from "./photo.js";

/** "closed" takes nothing in and shows nothing, but all that takes something away goes on. Anything else is as if there were no photos. */
export const isThere = (env) => env.PHOTOS === "on" || env.PHOTOS === "closed";
/** What the list has. */
export const PHOTOS = "photos";

/** R2 deletes so many at a time. */
export async function remove(storage, keys) {
  for (let index = 0; index < keys.length; index += 1000) await storage.delete(keys.slice(index, index + 1000));
}

/**
 * Changes what an account has of photos. `change` gets that and the whole account, and undefined leaves it. An account that isn't there, or is being
 * deleted, is left alone unless `otherwise` throws. Gives what it has then, or undefined.
 */
export async function editPhotos(env, account, change, otherwise = () => undefined) {
  const own = await edit(env.ROUTES, ROUTES.account(account), async (own) => {
    if (!own || own.deleting) return otherwise();
    const mine = photosOf(own);
    if (!mine) throw new Unreadable("The photos of an account can't be read");
    const after = await change(mine, own);
    return after && { ...own, ...mine, ...after };
  });
  return own && !own.deleting ? photosOf(own) : undefined;
}

/** So many of an account are remembered as taken back. */
const GONE = 100;
export const without = (photos, ids) => Object.fromEntries(Object.entries(photos).filter(([id]) => !ids.includes(id)));
export const takenBack = ({ photos, gonePhotos }, ids) => ({
  photos: without(photos, ids),
  gonePhotos: [...gonePhotos.filter((id) => !ids.includes(id)), ...ids].slice(-GONE),
});

/** Those of the `reports` that no person has looked at. */
export async function openReports(storage, id, reports = []) {
  if (!reports.length) return [];
  const kept = await storage.get(AT.kept(id));
  const looked = (kept && keptIn(await kept.text())) || [];
  return reports.filter((reason) => !looked.includes(reason));
}

const bytesAt = async (storage, key) => {
  const there = await storage.get(key);
  return there ? new Uint8Array(await there.arrayBuffer()) : undefined;
};

/** Only if it is still the version that was seen. What counts for finding it is in the metadata too, as that comes with the names. */
export const putCheck = (storage, id, check, there) =>
  storage.put(AT.check(id), JSON.stringify({ format: 1, ...check }), {
    onlyIf: sameAs(there), customMetadata: { outcome: check.outcome, ...(check.at !== undefined && { at: String(check.at) }), ...(check.closed && { closed: "yes" }) },
  });

/** What is known of a check that can't be read, from its metadata. What isn't counts as the worst. */
function guessed({ outcome, at } = {}) {
  if (outcome === "refused" || outcome === "waits") return { outcome, ...(at !== undefined && { at }) };
  if (isForPeople(outcome)) return { outcome, open: ["child", "sexual"] };
  return { outcome: "held", because: outcome === "held" ? {} : { unanswered: true } };
}

/**
 * Settles that a photo goes, before anything else is looked at. Gives what the check said about it, or null when there is no photo any more. Throws while
 * the check looks at it: then it has to wait.
 */
async function close(storage, id) {
  for (let turn = 0; turn < 8; turn += 1) {
    const there = await storage.get(AT.check(id));
    if (!there && !(await storage.head(AT.photo(id)))) return null;
    const check = there ? (storedCheck(await there.text()) ?? guessed(there.customMetadata)) : { outcome: "waits" };
    if (check.closed) return check;
    if (isAsked(check) && isBusy(check.at)) throw new Error("The check looks at it");
    const { at, by, ...rest } = check;
    const after = { ...rest, ...(isAsked(check) && { outcome: "held", because: { unanswered: true } }), closed: true };
    if (await putCheck(storage, id, after, there)) return after;
  }
  throw new Error("Too many at once");
}

/** Why a closed photo may not go before it was put away, as `hold` wants it, or undefined: the check has said so, a person has, or it is locked (photo.js). */
async function becauseOf(storage, id, { outcome, because = {}, open = [] }) {
  if (outcome === "held") return { because };
  const handed = await storage.get(AT.handed(id));
  if (handed) return { because: { person: true }, looked: jsonOf(await handed.text())?.looked };
  const { reports, settled } = await reportsOf(storage, id);
  if (!isLocked({ open, reports, settled })) return undefined;
  const from = (question) => (open.includes(question) ? "unsure" : "reported");
  return { because: { child: from("child"), sexual: from("sexual"), reports: [...new Set([...reports, ...settled])] } };
}

/** What may be evidence is put away before anything of it goes, whoever wants it to go. `isLate` when somebody else may be deleting it already. */
async function putAway({ PHOTOS_STORE: storage, HELD }, id, check, isLate) {
  const why = await becauseOf(storage, id, check);
  if (!why) return;
  const there = await storage.get(AT.photo(id));
  const pictures = { came: await bytesAt(storage, AT.received(id)), drawn: await bytesAt(storage, AT.picture(id)) };
  // It was put away, and the rest was cut off.
  if ((!there || isLate) && !pictures.came && !pictures.drawn) return;
  // A photo that can't be read has its account in the metadata all the same.
  const photo = (there && storedPhoto(await there.text(), id)) ?? { account: there?.customMetadata?.account };
  await hold(HELD, { ...photo, id, arrived: there?.uploaded, ...why }, pictures);
}

/** For whoever has just written something about a photo that can be a reason to put it away. Whether it was closed before that is what this asks. */
export async function putAwayIfClosed(env, id) {
  const there = await env.PHOTOS_STORE.get(AT.check(id));
  const check = there && storedCheck(await there.text());
  if (check?.closed) await putAway(env, id, check, true);
}

/**
 * Deletes photos and all that is about them. Whatever says that they have to go is still there until the end. The `open` ones keep the mark that they
 * are being taken back. One that the check looks at, or that has to be put away and can't be now, stays until that works. Nobody sees it meanwhile.
 */
export async function drop(env, ids, open = []) {
  const storage = env.PHOTOS_STORE;
  const all = [];
  await each(ids, async (id) => {
    try {
      const check = await close(storage, id);
      if (check) await putAway(env, id, check);
      all.push(id);
    } catch {
      // The timer tries again.
    }
  });
  await remove(storage, all.flatMap((id) => [AT.received(id), AT.picture(id)]));
  await remove(storage, all.map(AT.photo));
  await removeMarks(storage, all);
  await remove(storage, all.filter((id) => !open.includes(id)).map(AT.going));
}

/** All that is about photos that are gone, and last what says that they were closed. */
export async function removeMarks(storage, ids) {
  await remove(storage, ids.flatMap((id) => marksOf(id).filter((key) => key !== AT.check(id))));
  await remove(storage, ids.map(AT.check));
}

/** The same, and off the list at once. That is written anew even when they aren't on it: the timer may be about to add them, and sees by that that it has to look again. */
export async function forget(env, ids) {
  await takeOff(env.PHOTOS_STORE, new Set(ids), PHOTOS);
  await drop(env, ids);
}

/** From here on a photo is being taken back, whatever happens. */
export const mark = note;

/** What goes together with an account (`leave` in ../routes/gone.js). Undefined while there are no photos, and then nothing of them is read. */
export function leaving(env) {
  if (!isThere(env)) return undefined;
  const storage = env.PHOTOS_STORE;
  return async (account) => {
    const [ids, uploads] = [new Set(), new Map()];
    // Also what the account doesn't know of, such as from a try that was cut off.
    for (const [folder, ending] of [["received", ".jpg"], ["photos"], ["going"]]) {
      for await (const [id, { customMetadata, version }] of inFolder(storage, folder, { include: ["customMetadata"] }, ending)) {
        if (customMetadata?.account !== account) continue;
        ids.add(id);
        if (folder === "photos") uploads.set(id, version);
      }
    }
    return {
      mark: () => each(uploads, ([id, version]) => mark(storage, id, account, version)),
      forget: async () => void (ids.size && (await forget(env, [...ids]))),
    };
  };
}

/** Finishes what was cut off while it was taken back, a few at a time. Gives the accounts that can't be read: then the photos go all the same, and only their marks stay. */
export async function finish(env) {
  const storage = env.PHOTOS_STORE;
  const marks = turned(await begun(storage, "going"));
  const photos = new Set((await begun(storage, "photos")).map(([id]) => id));
  const isHere = ([id]) => photos.has(id);
  // Those first whose photo is still there, as that always goes. The others only wait for their account, which can be for ever.
  const first = [...marks.filter(isHere), ...marks.filter((mark) => !isHere(mark))].slice(0, 50);
  const due = new Map();
  await each(first, async ([id, more]) => {
    const photo = await storage.head(AT.photo(id));
    // This one came later than the mark, so the mark is done. Whether it counts is up to its account.
    if (photo && photo.version !== more?.version) return storage.delete(AT.going(id));
    due.set(more?.account, [...(due.get(more?.account) ?? []), id]);
  });
  const [going, open, unreadable] = [[], [], new Set()];
  await each(due, async ([account, ids]) => {
    try {
      if (account) await editPhotos(env, account, (mine) => takenBack(mine, ids));
      going.push(...ids);
    } catch (error) {
      // Else it was too many at once, and there is a next time.
      if (!(error instanceof Unreadable)) return;
      unreadable.add(ROUTES.account(account));
      open.push(...ids);
    }
  });
  await drop(env, [...going, ...open], open);
  return unreadable;
}
