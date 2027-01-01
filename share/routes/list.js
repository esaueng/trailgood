// Makes the list that phones get, from what the review has decided, and throws away what isn't needed any more.
import { edit, finish, putList, sameAs } from "./gone.js";
import { AT, each, entry, idOf, inFolder, linesOf, marksOf, numberOf, REASONS, storedRoute } from "./route.js";

/** ms. So old may the list get, and so long is a used sign-in remembered. */
const [OLD, USED] = [600_000, 3_600_000];
/** ms. After so long somebody else tries to finish a list that nobody can have yet. Whoever is at it needs less. */
const SOON = 60_000;
/** So many a turn, as a Worker may only ask the storage so often. The rest comes the next time. */
const AT_ONCE = 150;

/** The list, brought up to date when it is old. Null while there is none that has all routes. */
export async function current(storage) {
  const there = await storage.head(AT.list);
  const { swept = 0, unfinished } = there?.customMetadata ?? {};
  // Not since it was written: that is also done whenever a route is taken back.
  if (!(Math.abs(Date.now() - Number(swept)) <= (unfinished ? SOON : OLD))) {
    try {
      await renew(storage, there);
    } catch {
      // The old one is still right, but for what was decided since.
    }
  }
  const list = await storage.get(AT.list);
  return list?.customMetadata?.unfinished ? null : list;
}

/** What a list is called that doesn't have all routes yet. */
const UNFINISHED = { unfinished: "yes" };

async function renew(storage, old) {
  // Whoever writes this first does the work, and the others take the old list meanwhile. When there is none, such as the first time or when it was
  // lost, they have to wait: this one is empty, and only says that somebody is at it.
  const before = old && (await storage.get(AT.list, { onlyIf: sameAs(old) }));
  if (old && !before?.body) return;
  const text = before ? await before.text() : "";
  const swept = String(Date.now());
  const isWhole = old && !old.customMetadata?.unfinished;
  if (!(await putList(storage, linesOf(text), numberOf(text), { swept, ...(!isWhole && UNFINISHED) }, old))) return;
  await finish(storage);
  for (let turn = 0; turn < 3; turn += 1) {
    const there = await storage.get(AT.list);
    const text = await there.text();
    const lines = linesOf(text);
    const { next, isAll } = await sweep(storage, lines);
    const wasWhole = !there.customMetadata?.unfinished;
    if (wasWhole && next.join() === lines.join()) return;
    // More than one turn can do: whoever asks next goes on at once. A list that phones already have only gets longer with each turn.
    const state = wasWhole || isAll ? { swept } : { swept: "0", ...UNFINISHED };
    // Not when somebody took a route back meanwhile.
    if (await putList(storage, next, numberOf(text), state, there)) return;
  }
}

/** Carries out what was decided. Gives the lines of the new list, and whether that is all of them. */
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
  const missing = [...live].filter((id) => !have.has(id));
  const fresh = [];
  await each(missing.slice(0, AT_ONCE), async (id) => {
    const [mark, text] = [await storage.get(AT.published(id)), await storage.get(AT.route(id))];
    const route = text && storedRoute(await text.text(), id);
    const signature = mark && JSON.parse(await mark.text());
    if (route && /^[a-z0-9-]{1,40}$/.test(signature?.key) && /^[A-Za-z0-9+/]{86}==$/.test(signature.ed25519)) fresh.push(entry(route, signature));
  });
  // By their IDs, which are random. So nothing tells which came first.
  return { next: [...kept, ...fresh].sort(), isAll: missing.length <= AT_ONCE };
}

async function reasonIn(mark) {
  try {
    const { reason } = JSON.parse(await mark.text());
    return REASONS.includes(reason) ? reason : "other";
  } catch {
    return "other";
  }
}
