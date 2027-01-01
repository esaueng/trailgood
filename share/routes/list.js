// Makes the list that phones get, from what the review has decided, and throws away what isn't needed any more.
import { AT, each, entry, idOf, inFolder, linesOf, listOf, marksOf, random, REASONS, storedRoute } from "./route.js";

/** ms. So old may the list get, and so long is a used sign-in remembered. */
const [OLD, USED] = [600_000, 3_600_000];
/** So many a turn, as a Worker may only ask the storage so often. The rest comes the next time. */
const AT_ONCE = 150;
const NOTHING_YET = new Headers({ "If-None-Match": "*" });
const sameAs = (object) => (object ? { etagMatches: object.etag } : NOTHING_YET);

/** Changes a JSON file in the storage, and begins again when somebody else did meanwhile. `change` gets null when there is none, and undefined leaves it. */
export async function edit(storage, key, change) {
  for (let turn = 0; turn < 8; turn += 1) {
    const there = await storage.get(key);
    const before = there && JSON.parse(await there.text());
    const after = await change(before);
    if (after === undefined) return before;
    if (await storage.put(key, JSON.stringify(after), { onlyIf: sameAs(there) })) return after;
  }
  throw new Error("Too many at once");
}

/**
 * Takes routes off the list. It is written anew even when they aren't on it: `renew` may be about to add them, and sees by that
 * that it has to look again.
 */
export async function takeOff(storage, ids) {
  for (let turn = 0; turn < 8; turn += 1) {
    const there = await storage.get(AT.list);
    if (!there) return;
    const lines = linesOf(await there.text()).filter((line) => !ids.has(idOf(line)));
    if (await storage.put(AT.list, listOf(lines, random(8)), { onlyIf: sameAs(there) })) return;
  }
  throw new Error("Too many at once");
}

/** The list, brought up to date when it is old. */
export async function current(storage) {
  const there = await storage.head(AT.list);
  if (!there || Date.now() - there.uploaded.getTime() > OLD) {
    try {
      await renew(storage, there);
    } catch {
      // The old one is still right, but for what was decided since.
    }
  }
  return storage.get(AT.list);
}

async function renew(storage, old) {
  // Whoever writes this first does the work, and the others take the old list meanwhile.
  const before = old && (await storage.get(AT.list, { onlyIf: sameAs(old) }));
  if (old && !before?.body) return;
  const lines = before ? linesOf(await before.text()) : [];
  let held = await storage.put(AT.list, listOf(lines, random(8)), { onlyIf: sameAs(old) });
  for (let turn = 0; held && turn < 3; turn += 1) {
    const now = linesOf(await (await storage.get(AT.list)).text());
    const next = await sweep(storage, now);
    if (next.join() === now.join() || (await storage.put(AT.list, listOf(next, random(8)), { onlyIf: sameAs(held) }))) return;
    // Somebody took a route back meanwhile.
    held = await storage.head(AT.list);
  }
}

/** Carries out what was decided. Gives the lines of the new list. */
async function sweep(storage, lines) {
  const names = async (folder) => {
    const found = new Set();
    for await (const [name] of inFolder(storage, folder)) found.add(name);
    return found;
  };
  // In this order: a mark is made after its route, and a route after its account. So what isn't there when its turn comes is gone.
  const published = await names("published");
  const refused = await names("refused");
  const approved = await names("approved");
  const reports = await names("reports");
  const routes = new Map();
  for await (const [id, { customMetadata }] of inFolder(storage, "routes", { include: ["customMetadata"] })) routes.set(id, customMetadata?.account);
  const accounts = await names("accounts");
  const blocked = await names("blocked");
  const gone = [];

  // Refused: the account gets to know why, then the route goes, and last the mark. Cut off in between, all of it is done again.
  await each([...refused].slice(0, AT_ONCE), async (id) => {
    const account = routes.get(id);
    if (accounts.has(account)) {
      const reason = await reasonIn(await storage.get(AT.refused(id)));
      await edit(storage, AT.account(account), (own) => (own && Object.hasOwn(own.routes, id) ? { ...own, routes: { ...own.routes, [id]: reason } } : undefined));
    }
    await storage.delete(AT.route(id));
    await storage.delete(marksOf(id));
  });
  for (const id of refused) routes.delete(id);

  const emptied = new Set();
  for (const [id, account] of routes) {
    if (accounts.has(account) && !blocked.has(account)) continue;
    if (accounts.has(account)) emptied.add(account);
    routes.delete(id);
    gone.push(AT.route(id));
  }
  await each([...emptied].slice(0, AT_ONCE), (account) => edit(storage, AT.account(account), (own) => own && { ...own, routes: {} }));

  // The refused ones are done, or have to wait for the next turn with their mark.
  const marked = new Set([...published, ...approved, ...[...reports].map((name) => name.split("/")[0])]);
  for (const id of marked) if (!routes.has(id) && !refused.has(id)) gone.push(...marksOf(id));
  for await (const [hash, { uploaded }] of inFolder(storage, "nonces")) if (Date.now() - uploaded.getTime() > USED) gone.push(AT.nonce(hash));
  for (let index = 0; index < gone.length; index += 1000) await storage.delete(gone.slice(index, index + 1000));

  const live = new Set([...published].filter((id) => routes.has(id)));
  const kept = lines.filter((line) => live.has(idOf(line)));
  const have = new Set(kept.map(idOf));
  const fresh = [];
  await each([...live].filter((id) => !have.has(id)).slice(0, AT_ONCE), async (id) => {
    const [mark, text] = [await storage.get(AT.published(id)), await storage.get(AT.route(id))];
    const route = text && storedRoute(await text.text(), id);
    const signature = mark && JSON.parse(await mark.text());
    if (route && /^[a-z0-9-]{1,40}$/.test(signature?.key) && /^[A-Za-z0-9+/]{86}==$/.test(signature.ed25519)) fresh.push(entry(route, signature));
  });
  // By their IDs, which are random. So nothing tells which came first.
  return [...kept, ...fresh].sort();
}

async function reasonIn(mark) {
  try {
    const { reason } = JSON.parse(await mark.text());
    return REASONS.includes(reason) ? reason : "other";
  } catch {
    return "other";
  }
}
