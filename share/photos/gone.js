// How photos leave the storage for good, by the same rules as routes (../routes/gone.js): first a mark that it is being taken back, then the account
// forgets it, then it goes, and last the mark. So whatever is cut off in between is finished by the timer (timer.js).
import { begun, edit, mark as note, takeOff, turned, Unreadable } from "../routes/gone.js";
import { AT as ROUTES, each, inFolder, jsonOf } from "../routes/route.js";
import { hold } from "./held.js";
import { AT, isLocked, keptIn, marksOf, photosOf, reportsOf, storedCheck, storedPhoto } from "./photo.js";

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

/** Why a photo may not go before it was put away, as `hold` wants it, or undefined: the check has said so, or it is locked (photo.js). */
async function becauseOf(storage, id) {
  const said = await storage.get(AT.check(id));
  const check = said && storedCheck(await said.text());
  if ((check?.outcome ?? said?.customMetadata?.outcome) === "held") return check?.because ?? {};
  const open = check?.open ?? [];
  const { reports, settled } = await reportsOf(storage, id);
  if (!isLocked({ open, reports, settled })) return undefined;
  // A person has just put it away, and maybe settled that too.
  const mark = await storage.get(AT.refused(id));
  if (mark && jsonOf(await mark.text())?.held === true) return undefined;
  const from = (question) => (open.includes(question) ? "unsure" : "reported");
  return { child: from("child"), sexual: from("sexual"), reports: [...new Set([...reports, ...settled])] };
}

/** What may be evidence is put away before anything of it goes, whoever wants it to go. */
async function putAway({ PHOTOS_STORE: storage, HELD }, id) {
  const because = await becauseOf(storage, id);
  if (!because) return;
  const there = await storage.get(AT.photo(id));
  const pictures = { came: await bytesAt(storage, AT.received(id)), drawn: await bytesAt(storage, AT.picture(id)) };
  // It was put away, and the rest was cut off.
  if (!there && !pictures.came && !pictures.drawn) return;
  // A photo that can't be read has its account in the metadata all the same.
  const photo = (there && storedPhoto(await there.text(), id)) ?? { account: there?.customMetadata?.account };
  await hold(HELD, { ...photo, id, arrived: there?.uploaded, because }, pictures);
}

/**
 * Deletes photos and all that is about them. Whatever says that they have to go is still there until the end. The `open` ones keep the mark that they
 * are being taken back. One that has to be held and can't be put away now stays until that works. Nobody sees it meanwhile.
 */
export async function drop(env, ids, open = []) {
  const storage = env.PHOTOS_STORE;
  const all = [];
  await each(ids, async (id) => {
    try {
      await putAway(env, id);
      all.push(id);
    } catch {
      // The timer tries again.
    }
  });
  await remove(storage, all.flatMap((id) => [AT.received(id), AT.picture(id)]));
  await remove(storage, all.map(AT.photo));
  await remove(storage, all.flatMap(marksOf));
  await remove(storage, all.filter((id) => !open.includes(id)).map(AT.going));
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
