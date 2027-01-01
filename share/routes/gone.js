// How things leave the storage for good: a route that is taken back, and an account with all it has. Each is begun with a mark and ends with
// that mark, so whatever is cut off in between is finished later, by the next try or when the list is made (list.js).
import { AT, each, idOf, inFolder, linesOf, listOf, marksOf, numberOf, random, Refused } from "./route.js";

const NOTHING_YET = new Headers({ "If-None-Match": "*" });
export const sameAs = (object) => (object ? { etagMatches: object.etag } : NOTHING_YET);

/** Changes a JSON file in the storage, and begins again when somebody else did meanwhile. `change` gets null when there is none, and undefined leaves it. */
export async function edit(storage, key, change) {
  for (let turn = 0; turn < 8; turn += 1) {
    const there = await storage.get(key);
    const before = there && JSON.parse(await there.text());
    const after = await change(before);
    if (after === undefined) return before;
    // An account that is being deleted says so in its metadata too. Those come with the names, without reading each account.
    const more = after.deleting && { customMetadata: { deleting: "yes" } };
    if (await storage.put(key, JSON.stringify(after), { onlyIf: sameAs(there), ...more })) return after;
  }
  throw new Error("Too many at once");
}

/** The next version of the list. Its number is higher than that of the one before, whatever the clock says. `swept` is when everything was last looked at. */
export async function putList(storage, lines, before, swept, there) {
  const number = Math.max(Date.now(), before + 1);
  return storage.put(AT.list, listOf(lines, random(8), number), { onlyIf: sameAs(there), customMetadata: { swept: String(swept) } });
}

/**
 * Takes routes off the list. It is written anew even when they aren't on it: `renew` may be about to add them, and sees by that
 * that it has to look again. That isn't a look at everything, so the time of the last one stays as it is.
 */
export async function takeOff(storage, ids) {
  for (let turn = 0; turn < 8; turn += 1) {
    const there = await storage.get(AT.list);
    if (!there) return;
    const text = await there.text();
    const lines = linesOf(text).filter((line) => !ids.has(idOf(line)));
    if (await putList(storage, lines, numberOf(text), there.customMetadata?.swept ?? 0, there)) return;
  }
  throw new Error("Too many at once");
}

/** Routes go first, so that nothing can put them on the list again, and last all marks. */
export async function forget(storage, ids) {
  await each(ids, (id) => storage.delete(AT.route(id)));
  await takeOff(storage, new Set(ids));
  await each(ids, (id) => storage.delete(marksOf(id)));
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

/** Deletes an account and all it has, or goes on where that was cut off. Until it is gone, nobody can sign in or send anything to it. */
export async function leave(storage, account) {
  const by = random(8);
  // Also when there is no account, or one could come while this looks for what is left.
  const { routes } = await edit(storage, AT.account(account), (own) => {
    if (own?.deleting && isTaken(own)) throw notNow();
    return { format: 1, sessions: [], routes: own?.routes ?? {}, gone: [], deleting: { by, at: Date.now() } };
  });
  /** Only if nobody else has taken it over, and with all of the time again for what comes next. */
  const goOn = () => edit(storage, AT.account(account), (own) => {
    if (own?.deleting?.by !== by) throw notNow();
    return { ...own, deleting: { by, at: Date.now() } };
  });
  const ids = new Set(Object.keys(routes));
  // Also what the account doesn't know of, such as from a try that was cut off.
  for (const folder of ["routes", "going"]) {
    for await (const [id, { customMetadata }] of inFolder(storage, folder, { include: ["customMetadata"] })) if (customMetadata?.account === account) ids.add(id);
  }
  // What was found could already be from a new account, if this took so long that somebody else has finished it.
  await goOn();
  if (ids.size) await forget(storage, [...ids]);
  await goOn();
  await storage.delete(AT.account(account));
}

/** Finishes what was cut off, a few at a time. What doesn't work now is there the next time too. */
export async function finish(storage) {
  const begun = async (folder, isIt) => {
    const found = [];
    for await (const [name, { customMetadata }] of inFolder(storage, folder, { include: ["customMetadata"] })) if (isIt(customMetadata)) found.push([name, customMetadata]);
    return found;
  };
  for (const [account] of (await begun("accounts", (more) => more?.deleting)).slice(0, 5)) await leave(storage, account).catch(() => {});

  const going = [];
  await each((await begun("going", () => true)).slice(0, 50), async ([id, more]) => {
    const route = await storage.head(AT.route(id));
    // The mark is made by whoever has the route. So this can only be one that came later, from somebody else.
    if (route && route.customMetadata?.account !== more?.account) return storage.delete(AT.going(id));
    try {
      if (more?.account) await edit(storage, AT.account(more.account), (own) => (own && !own.deleting ? takenBack(own, id) : undefined));
      going.push(id);
    } catch {
      // Too many at once.
    }
  });
  if (going.length) await forget(storage, going);
}
