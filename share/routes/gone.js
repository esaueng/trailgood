// How things leave the storage for good: a route that is taken back, and an account with all it has. Each is begun with a mark and ends with
// that mark, so whatever is cut off in between is finished later, by the next try or when the list is made (list.js).
import { AT, each, idOf, inFolder, linesOf, listOf, marksOf, numberOf, random, Refused, storedAccount } from "./route.js";

const NOTHING_YET = new Headers({ "If-None-Match": "*" });
export const sameAs = (object) => (object ? { etagMatches: object.etag } : NOTHING_YET);

/** What is stored as an account isn't one. Nobody writes over it, as what is in it would be lost, but for a deletion that the person asked for. */
export class Unreadable extends Error {}

/**
 * Changes an account, and begins again when somebody else did meanwhile. `change` gets null when there is none, and undefined leaves it. Only with
 * `isOver` it is also asked about an account that can't be read, and gets what is stored there after the null.
 */
export async function edit(storage, key, change, { isOver = false } = {}) {
  for (let turn = 0; turn < 8; turn += 1) {
    const there = await storage.get(key);
    const before = there && storedAccount(await there.text());
    if (before === undefined && !isOver) throw new Unreadable("An account can't be read");
    const after = await change(before ?? null, before === undefined ? there : null);
    if (after === undefined) return before ?? null;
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
export async function putList(storage, lines, before, state, there) {
  const number = Math.max(Date.now(), before + 1);
  return storage.put(AT.list, listOf(lines, random(8), number), { onlyIf: sameAs(there), customMetadata: state });
}

/**
 * Takes routes off the list. It is written anew even when they aren't on it: `renew` may be about to add them, and sees by that
 * that it has to look again. That isn't a look at everything, so the state of the list stays as it is.
 */
export async function takeOff(storage, ids) {
  for (let turn = 0; turn < 8; turn += 1) {
    const there = await storage.get(AT.list);
    if (!there) return;
    const text = await there.text();
    const lines = linesOf(text).filter((line) => !ids.has(idOf(line)));
    if (await putList(storage, lines, numberOf(text), there.customMetadata ?? {}, there)) return;
  }
  throw new Error("Too many at once");
}

/** Routes go first, so that nothing can put them on the list again, and last all marks. The `open` ones keep the mark that they are being taken back. */
export async function forget(storage, ids, open = []) {
  await each(ids, (id) => storage.delete(AT.route(id)));
  await takeOff(storage, new Set(ids));
  await each(ids, (id) => storage.delete(marksOf(id).filter((mark) => mark !== AT.going(id) || !open.includes(id))));
}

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
 * Deletes an account and all it has. Until it is gone, nobody can sign in or send anything to it. Only the person may ask for that. Whoever just
 * goes on where it was cut off says which deletion was `seen`, and does nothing when it isn't there any more: then somebody else has finished it,
 * and the account can be a new one.
 *
 * What nobody can read goes too: all routes have the account in their metadata. That the person has asked for it is written down in the metadata of
 * the account, and before that in a mark of its own, as a file that is damaged can lose both what is in it and its metadata.
 */
export async function leave(storage, account, seen) {
  const by = random(8);
  if (!seen) await storage.put(AT.leaving(account), '{"format":1}');
  // Also when there is no account, or one could come while this looks for what is left.
  const begun = await edit(storage, AT.account(account), async (own, damaged) => {
    const isIt = async () => (damaged ? damaged.customMetadata?.deleting || (await storage.head(AT.leaving(account))) : own?.deleting?.by === seen);
    if (seen && !(await isIt())) return undefined;
    if (own?.deleting && isTaken(own)) throw notNow();
    // In a moment nothing is damaged any more, and the owner should know that something was.
    if (damaged) await storage.put(AT.damaged, '{"format":1}');
    return { format: 1, sessions: [], routes: own?.routes ?? {}, gone: [], deleting: { by, at: Date.now() } };
  }, { isOver: true });
  if (begun?.deleting?.by !== by) return;
  /** Only if nobody else has taken it over, and with all of the time again for what comes next. */
  const goOn = () => edit(storage, AT.account(account), (own) => {
    if (own?.deleting?.by !== by) throw notNow();
    return { ...own, deleting: { by, at: Date.now() } };
  });
  const ids = new Set(Object.keys(begun.routes));
  // Also what the account doesn't know of, such as from a try that was cut off.
  for (const folder of ["routes", "going"]) {
    for await (const [id, { customMetadata }] of inFolder(storage, folder, { include: ["customMetadata"] })) if (customMetadata?.account === account) ids.add(id);
  }
  // What was found could already be from a new account, if this took so long that somebody else has finished it.
  await goOn();
  if (ids.size) await forget(storage, [...ids]);
  // Before the account, so that none is left when the person comes back.
  await storage.delete(AT.leaving(account));
  await goOn();
  await storage.delete(AT.account(account));
}

/** For a deletion that was cut off. When the account can't be read, it goes all the same. */
async function goOnLeaving(storage, account) {
  const there = await storage.get(AT.account(account));
  const own = there && storedAccount(await there.text());
  if (own === undefined || own?.deleting) return leave(storage, account, own?.deleting.by ?? "damaged");
  // It was cut off before it began, so nothing was deleted and the person knows. But whoever made the mark just now may still be at it.
  const mark = await storage.head(AT.leaving(account));
  if (mark && Date.now() - mark.uploaded.getTime() > OWN) await storage.delete(AT.leaving(account));
}

/**
 * Finishes what was cut off, a few at a time. What doesn't work now is there the next time too. Gives the accounts that a route was taken back from
 * and that can't be read: the route goes all the same, and its mark stays until the account can be told.
 */
export async function finish(storage) {
  const begun = async (folder, isIt) => {
    const found = [];
    for await (const [name, { customMetadata }] of inFolder(storage, folder, { include: ["customMetadata"] })) if (isIt(customMetadata)) found.push([name, customMetadata]);
    return found;
  };
  const leaving = new Set([...(await begun("accounts", (more) => more?.deleting)), ...(await begun("leaving", () => true))].map(([account]) => account));
  for (const account of [...leaving].slice(0, 5)) await goOnLeaving(storage, account).catch(() => {});

  const [going, open, unreadable] = [[], [], new Set()];
  await each((await begun("going", () => true)).slice(0, 50), async ([id, more]) => {
    const route = await storage.head(AT.route(id));
    // The mark is made by whoever has the route. So this can only be one that came later, from somebody else.
    if (route && route.customMetadata?.account !== more?.account) return storage.delete(AT.going(id));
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
