// How photos leave the storage for good, by the same rules as routes (../routes/gone.js): first a mark that it is being taken back, then the account
// forgets it, then it goes, and last the mark. So whatever is cut off in between is finished by the timer (timer.js).
//
// Nothing that may be evidence is lost on the way. R2 can't delete only if nothing has changed, so that is settled before, in one file: checks/<id>. It
// is only changed if it is still the version that was read, and whoever wants a photo to go first writes there that it is `closed`. That decides each race:
//
//   The check looks at it    It has written that there too. So either the photo is closed, and the check never begins, or the check is at it, and then
//                            nothing goes before its answer is there. When that never comes, nobody knows if it was the worst, and it is put away.
//   Somebody reports it, or  They write the picture down with it, in the same file (`witnessed` in photo.js), and only who has looked at that file
//   hands it over            deletes it. So whoever closes a photo sees it in time, or it is left over, and the timer puts it away from there. It doesn't
//                            matter if the photo is gone by then, nor for how long nothing can be put away.
//   The same ID comes again  checks/<id> stays for ten minutes after all else is gone, also when nothing was there, and while it is there nobody can send
//                            a photo under that ID (`send` in service.js). So whoever still deletes, and is slower, is done by then, and never takes
//                            another photo along. And whoever has just sent one writes there too, before the app hears that it is there.
//
// Only the timer frees an ID, and of that there is only ever one turn at a time. It marks the file as `freed` first, only if nobody has closed it anew,
// and from then on nobody touches it or deletes anything under that ID. The end of the next turn deletes it.
//
// What is closed stays so, and is put away again before each try to delete it. held.js knows what a person has settled meanwhile.
import { begun, edit, mark as note, sameAs, takeOff, turned, Unreadable } from "../routes/gone.js";
import { AT as ROUTES, each, inFolder, namesIn, random } from "../routes/route.js";
import { hold } from "./held.js";
import { AT, GRAVE, isAsked, isBusy, isForPeople, isLocked, keptIn, OWN, photosOf, REPORTS, storedCheck, storedPhoto, witnessIn } from "./photo.js";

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
    onlyIf: sameAs(there), customMetadata: { outcome: check.outcome, ...(check.at !== undefined && { at: String(check.at) }), ...(check.closed && { closed: "yes" }), ...(check.freed && { freed: "yes" }) },
  });

/** What is known of a check that can't be read, from its metadata. What isn't counts as the worst. */
function guessed({ outcome, at } = {}) {
  if (outcome === "refused" || outcome === "waits") return { outcome, ...(at !== undefined && { at }) };
  if (isForPeople(outcome)) return { outcome, open: ["child", "sexual"] };
  return { outcome: "held", because: outcome === "held" ? {} : { unanswered: true } };
}

/**
 * Settles that a photo goes, before anything else is looked at, also when there is none: one could just be coming. Gives what the check said about it.
 * Throws while the check looks at it: then it has to wait. It says too which reports it `saw`, as all others came too late for whoever deletes it.
 *
 * @param isSo Whether the reason still holds, for one that can end. It is asked after the file was read. So if it ends after that and the photo is sent
 * (again), that changes the file (`wasSent`), and all is looked at once more. Gives undefined when it has ended, or when the ID is being freed. Then
 * nothing of it may be deleted.
 */
export async function close(storage, id, isSo) {
  for (let turn = 0; turn < 8; turn += 1) {
    const there = await storage.get(AT.check(id));
    const check = there ? (storedCheck(await there.text()) ?? guessed(there.customMetadata)) : { outcome: "waits" };
    if (check.freed) return undefined;
    // Written anew when that is a while ago, as the ID is only kept for so long from then on.
    if (check.closed && Date.now() - there.uploaded.getTime() < OWN / 2) return check;
    if (!check.closed && isAsked(check) && isBusy(check.at)) throw new Error("The check looks at it");
    if (isSo && !check.closed && !(await isSo())) return undefined;
    const { at, by, sent, ...rest } = check;
    // Of one that is gone already nobody knows what was reported.
    const isKnown = there || (await storage.head(AT.photo(id)));
    const saw = check.closed ? check.saw : isKnown ? [...(await namesIn(storage, `reports/${id}`))] : [];
    // `by` makes it another version each time. The ETag is made of what is in the file, so without that nobody would see that it was closed anew.
    const after = { ...rest, ...(isAsked(check) && { outcome: "held", because: { unanswered: true } }), closed: true, saw, by: random(8) };
    if (await putCheck(storage, id, after, there)) return after;
  }
  throw new Error("Too many at once");
}

/**
 * A photo was sent, now or once more, and its app will hear that it is there. Gives whether that is so: not when it was settled before that it goes.
 * While the check is at it nothing is written, as the answer wouldn't count any more. Nobody can close it then either.
 */
export async function wasSent(storage, id) {
  for (let turn = 0; turn < 8; turn += 1) {
    const there = await storage.get(AT.check(id));
    const check = there ? storedCheck(await there.text()) : { outcome: "waits" };
    if (check?.closed) return false;
    if (!check || isAsked(check) || (await putCheck(storage, id, { ...check, sent: random(8) }, there))) return true;
  }
  throw new Error("Too many at once");
}

/**
 * Looks at all that can be a reason to put a closed photo away: the check has said so, a person has, it is locked (photo.js), or somebody has reported the
 * worst since it was closed. Nobody knows then what others had reported, as that can be deleted already.
 *
 * @returns {{ why?: object, seen: string[], witness?: object }} `why` as `hold` wants it, if there is one. `seen`: what was looked at, and may go after that.
 */
async function lookAt(storage, id, check) {
  const { outcome, because = {}, saw = [] } = check ?? {};
  const handed = await storage.get(AT.handed(id));
  const reports = await namesIn(storage, `reports/${id}`);
  const kept = await storage.get(AT.kept(id));
  const settled = (kept && keptIn(await kept.text())) || [];
  const there = REPORTS.filter((reason) => reports.has(reason) || settled.includes(reason));
  const grave = GRAVE.filter((reason) => reports.has(reason));
  const seen = [...(handed ? [AT.handed(id)] : []), ...[...reports].map((reason) => AT.report(id, reason))];
  let witness = handed && witnessIn(await handed.text());
  const looked = witness?.looked;
  for (const reason of grave) witness ||= witnessIn((await (await storage.get(AT.report(id, reason)))?.text()) ?? "");
  const open = check?.open ?? witness?.open ?? [];
  const from = (question, reason) => (open.includes(question) ? "unsure" : there.includes(reason) ? "reported" : undefined);
  let why;
  if (outcome === "held") why = { because };
  else if (handed) why = { because: { person: true }, looked };
  else if (isLocked({ open, reports: there }) || grave.some((reason) => !saw.includes(reason))) {
    why = { because: { child: from("child", "child"), sexual: from("sexual", "intimate"), reports: there } };
  }
  return { why, seen, witness };
}

/** What may be evidence is put away before anything of it goes, whoever wants it to go. Gives what was looked at for that, and may go too. */
async function putAway({ PHOTOS_STORE: storage, HELD }, id, check) {
  const { why, seen, witness } = await lookAt(storage, id, check);
  if (!why) return seen;
  const there = await storage.get(AT.photo(id));
  const pictures = { came: await bytesAt(storage, AT.received(id)), drawn: (await bytesAt(storage, AT.picture(id))) ?? witness?.drawn };
  // It was put away, and the rest was cut off.
  if (!there && !pictures.came && !pictures.drawn) return seen;
  // A photo that can't be read has its account in the metadata all the same.
  const photo = (there && storedPhoto(await there.text(), id)) ?? witness?.photo ?? { account: there?.customMetadata?.account };
  await hold(HELD, { ...photo, id, arrived: there?.uploaded ?? witness?.arrived, ...why }, pictures);
  return seen;
}

/**
 * Deletes photos and all that is about them, but for what says that they were closed. Whatever says that they have to go is still there until the end.
 * The `open` ones keep the mark that they are being taken back. One that the check looks at, or that has to be put away and can't be now, stays until
 * that works. Nobody sees it meanwhile. What somebody reports after this has looked stays too, and the timer does the same with that.
 *
 * @param isSo As for `close`, with the ID. Whoever goes by what they have seen before says with it that this is still so.
 */
export async function drop(env, ids, { open = [], isSo } = {}) {
  const storage = env.PHOTOS_STORE;
  const all = [];
  const seen = [];
  await each(ids, async (id) => {
    try {
      const check = await close(storage, id, isSo && (() => isSo(id)));
      if (!check) return;
      seen.push(...(await putAway(env, id, check)));
      all.push(id);
    } catch {
      // The timer tries again.
    }
  });
  await remove(storage, all.flatMap((id) => [AT.received(id), AT.picture(id)]));
  await remove(storage, all.map(AT.photo));
  await remove(storage, [...all.flatMap((id) => [AT.approved(id), AT.refused(id), AT.kept(id)]), ...seen]);
  await remove(storage, all.filter((id) => !open.includes(id)).map(AT.going));
}

/** For `drop`: there is no photo under the ID, or the one that is there is from this account. */
export const isFrom = (storage, account) => async (id) => {
  const there = await storage.head(AT.photo(id));
  return !there || there.customMetadata?.account === account;
};

/** The same for what an account has, and off the list at once. That is written anew even when they aren't on it: the timer may be about to add them, and sees by that that it has to look again. */
export async function forget(env, ids, account) {
  await takeOff(env.PHOTOS_STORE, new Set(ids), PHOTOS);
  await drop(env, ids, { isSo: isFrom(env.PHOTOS_STORE, account) });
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
      forget: async () => void (ids.size && (await forget(env, [...ids], account))),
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
  const versions = new Map();
  await each(first, async ([id, more]) => {
    const photo = await storage.head(AT.photo(id));
    // This one came later than the mark, so the mark is done. Whether it counts is up to its account.
    if (photo && photo.version !== more?.version) return storage.delete(AT.going(id));
    versions.set(id, more?.version);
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
  const isSo = async (id) => {
    const photo = await storage.head(AT.photo(id));
    return !photo || photo.version === versions.get(id);
  };
  await drop(env, [...going, ...open], { open, isSo });
  return unreadable;
}
