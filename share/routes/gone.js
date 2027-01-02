// How things leave the storage for good: a route that is taken back, and an account with all it has. Each is begun with a mark and ends with
// that mark, so whatever is cut off in between is finished later, by the next try or when the list is made (list.js).
import { AT, each, idOf, inFolder, linesOf, listOf, marksOf, numberOf, random, Refused, storedAccount } from "./route.js";

const NOTHING_YET = new Headers({ "If-None-Match": "*" });
export const sameAs = (object) => (object ? { etagMatches: object.etag } : NOTHING_YET);

/** What is stored as an account isn't one. Nobody writes over it, as what is in it would be lost. */
export class Unreadable extends Error {}

/** Changes an account, and begins again when somebody else did meanwhile. `change` gets null when there is none, and undefined leaves it. */
export async function edit(storage, key, change) {
  for (let turn = 0; turn < 8; turn += 1) {
    const there = await storage.get(key);
    const before = there && storedAccount(await there.text());
    if (before === undefined) throw new Unreadable("An account can't be read");
    const after = await change(before);
    if (after === undefined) return before;
    // An account that is being deleted says by which request in its metadata too. Those come with the names, without reading each account.
    const more = after.deleting && { customMetadata: { deleting: after.deleting.by } };
    if (await storage.put(key, JSON.stringify(after), { onlyIf: sameAs(there), ...more })) return after;
  }
  throw new Error("Too many at once");
}

/**
 * The next version of the list. Its number is higher than that of the one before, whatever the clock says. Its state goes into the metadata:
 * `swept` is when everything was last looked at, and `unfinished` is there while it may lack routes that are published, so that nobody gets it.
 */
export async function putList(storage, lines, before, state, there, what) {
  const number = Math.max(Date.now(), before + 1);
  return storage.put(AT.list, listOf(lines, random(8), number, what), { onlyIf: sameAs(there), customMetadata: state });
}

/**
 * Takes routes off the list. It is written anew even when they aren't on it: `renew` may be about to add them, and sees by that
 * that it has to look again. That isn't a look at everything, so the state of the list stays as it is.
 */
export async function takeOff(storage, ids, what) {
  for (let turn = 0; turn < 8; turn += 1) {
    const there = await storage.get(AT.list);
    if (!there) return;
    const text = await there.text();
    const lines = linesOf(text).filter((line) => !ids.has(idOf(line)));
    if (await putList(storage, lines, numberOf(text), there.customMetadata ?? {}, there, what)) return;
  }
  throw new Error("Too many at once");
}

/** Routes go first, so that nothing can put them on the list again, and last all marks. The `open` ones keep the mark that they are being taken back. */
export async function forget(storage, ids, open = []) {
  await each(ids, (id) => storage.delete(AT.route(id)));
  await takeOff(storage, new Set(ids));
  await each(ids, (id) => storage.delete(marksOf(id).filter((mark) => mark !== AT.going(id) || !open.includes(id))));
}

/**
 * From here on a route is being taken back, whatever happens. The mark says which upload of it was there, if any: the same ID can come again, from
 * a new account of the same person.
 */
export const mark = (storage, id, account, version) =>
  storage.put(AT.going(id), '{"format":1}', { customMetadata: { account, ...(version && { version }) } });

/** So many of an account are remembered as taken back. */
const GONE = 100;
export const takenBack = (own, id) => ({
  ...own,
  routes: Object.fromEntries(Object.entries(own.routes).filter(([other]) => other !== id)),
  gone: [...own.gone.filter((other) => other !== id), id].slice(-GONE),
});

/**
 * ms. For so long a deletion belongs to whoever began it, and nobody else goes on with it. R2 can't delete only if nothing has changed. So two that
 * delete the same account could both be at the last step, and the slower one would delete a new account of the same person.
 */
const OWN = 60_000;
const isTaken = (own) => Math.abs(Date.now() - own.deleting.at) < OWN;
/** The app says that it isn't possible now. */
const notNow = () => new Refused(503);

/**
 * ms. R2 writes only if the ETag is the one that was read, and that is made of what is in the file. Two accounts that can be read always differ, but
 * two that can't may be the same. For those the time of the upload counts, as any other is later. R2 ignores it beside an ETag that fits, and may
 * count it in whole seconds. So a file that is younger than that has to wait.
 */
const SECOND = 1000;
const asOldAs = (there) => {
  if (Date.now() - there.uploaded.getTime() < SECOND) throw notNow();
  return { uploadedBefore: new Date(there.uploaded.getTime() + SECOND) };
};

/**
 * Deletes an account and all it has, as it is now. Until it is gone, nobody can sign in or send anything to it. Only the person may ask for that.
 * Whoever just goes on where it was cut off says which deletion was `seen`, and does nothing when it isn't there any more.
 *
 * First each route gets the mark that it is being taken back, and then the account is touched, only if it is still the very version that was read.
 * So it can't be a new one of the same person, and what is published later has no mark. From then on the routes go whatever becomes of the account,
 * also when nobody can read it. That never keeps anybody from deleting it: all routes have the account in their metadata.
 *
 * @param photos What goes with the account from the storage for photos (../photos/gone.js), or undefined while there are none.
 * @returns Whether it couldn't be read.
 */
export async function leave(storage, account, seen, photos) {
  const key = AT.account(account);
  const there = await storage.get(key);
  if (seen && there?.customMetadata?.deleting !== seen) return false;
  const own = there && storedAccount(await there.text());
  if (own?.deleting && isTaken(own)) throw notNow();
  const isSame = own === undefined ? asOldAs(there) : sameAs(there);
  const routes = own?.routes ?? {};
  const ids = new Set(Object.keys(routes));
  const uploads = new Map();
  // Also what the account doesn't know of, such as from a try that was cut off.
  for (const folder of ["routes", "going"]) {
    for await (const [id, { customMetadata, version }] of inFolder(storage, folder, { include: ["customMetadata"] })) {
      if (customMetadata?.account !== account) continue;
      ids.add(id);
      if (folder === "routes") uploads.set(id, version);
    }
  }
  const theirs = await photos?.(account);
  // A route comes after its account, and so does a photo. So what was found is from this one, unless there is another by now.
  if ((await storage.head(key))?.version !== there?.version) throw notNow();
  await each(uploads, ([id, version]) => mark(storage, id, account, version));
  await theirs?.mark();

  const by = random(8);
  const begun = { format: 1, sessions: [], routes, gone: [], deleting: { by, at: Date.now() } };
  // Also when there is no account, or one could come while the rest goes.
  if (!(await storage.put(key, JSON.stringify(begun), { onlyIf: isSame, customMetadata: { deleting: by } }))) throw notNow();
  if (ids.size) await forget(storage, [...ids]);
  await theirs?.forget();
  /** Only if nobody else has taken it over, and with all of the time again for the last step. */
  await edit(storage, key, (now) => {
    if (now?.deleting?.by !== by) throw notNow();
    return { ...now, deleting: { by, at: Date.now() } };
  });
  await storage.delete(key);
  return own === undefined;
}

/** Begins somewhere else each time, so that all have a turn when only the first ones do. */
export const turned = (all) => [...all.splice(Math.floor(Math.random() * all.length)), ...all];

/** What a storage has under a folder, with the metadata, of which only some may count. */
export async function begun(storage, folder, isIt = () => true) {
  const found = [];
  for await (const [name, { customMetadata }] of inFolder(storage, folder, { include: ["customMetadata"] })) if (isIt(customMetadata)) found.push([name, customMetadata]);
  return found;
}

/** Finishes the deletions of accounts that were cut off, a few at a time. Gives those that can't be read. */
export async function finishAccounts(storage, photos) {
  const unreadable = new Set();
  for (const [account, { deleting }] of (await begun(storage, "accounts", (more) => more?.deleting)).slice(0, 5)) {
    if (await leave(storage, account, deleting, photos).catch(() => false)) unreadable.add(AT.account(account));
  }
  return unreadable;
}

/**
 * Finishes what was cut off, a few at a time. What doesn't work now is there the next time too. Gives the accounts that can't be read. A route that
 * was taken back from one goes all the same, and its mark stays until the account can be told.
 */
export async function finish(storage, photos) {
  const [going, open, unreadable] = [[], [], await finishAccounts(storage, photos)];

  // Those first whose route is still there, as that always goes. The others only wait for their account, which can be for ever.
  const marks = turned(await begun(storage, "going"));
  const routes = new Set((await begun(storage, "routes")).map(([id]) => id));
  const isThere = ([id]) => routes.has(id);
  await each([...marks.filter(isThere), ...marks.filter((mark) => !isThere(mark))].slice(0, 50), async ([id, more]) => {
    const route = await storage.head(AT.route(id));
    // This one came later than the mark, so the mark is done. Whether it counts is up to its account (list.js).
    if (route && route.version !== more?.version) return storage.delete(AT.going(id));
    try {
      if (more?.account) await edit(storage, AT.account(more.account), (own) => (own && !own.deleting ? takenBack(own, id) : undefined));
      going.push(id);
    } catch (error) {
      // Else it was too many at once.
      if (!(error instanceof Unreadable)) return;
      unreadable.add(AT.account(more.account));
      open.push(id);
    }
  });
  if (going.length || open.length) await forget(storage, [...going, ...open], open);
  return unreadable;
}
