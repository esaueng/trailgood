// Routes that hikers offer to others (../README.md, "Publishing a route"). Only there while PUBLISHING is "on".
import { counted } from "../hike.js";
import { read, say } from "../request.js";
import { accountOf, endSignIn, personOf } from "./apple.js";
import { current, edit, takeOff } from "./list.js";
import { AT, each, inFolder, isID, listOf, marksOf, random, REASONS, Refused, REPORTS, ROUTE, routeIn, sha256, storedRoute, toStore } from "./route.js";

const JSON_TYPE = { "Content-Type": "application/json" };
const tell = (status, what) => say(status, JSON_TYPE, JSON.stringify({ format: 1, ...what }));
const NOTHING_YET = new Headers({ "If-None-Match": "*" });
/** Sessions of an account, and routes it remembers as taken back. */
const [SESSIONS, GONE] = [5, 100];

const ADDRESSES = {
  "/v1/routes": { GET: list, POST: publish },
  "/v1/routes/take-back": { POST: takeBack },
  "/v1/routes/report": { POST: report },
  "/v1/account": { GET: standing },
  "/v1/account/sign-in": { POST: signIn },
  "/v1/account/delete": { POST: remove },
};

/** The answer, or undefined when the address isn't one of these. */
export function publishing(request, path, env, context) {
  return Object.hasOwn(ADDRESSES, path) ? answer(request, ADDRESSES[path], env, context) : undefined;
}

async function answer(request, methods, env, context) {
  if (!Object.hasOwn(methods, request.method)) return say(405, { Allow: Object.keys(methods).join(", ") });
  const who = counted(request.headers.get("CF-Connecting-IP"));
  // The list by itself, or a house full of hikers couldn't send anything for a minute.
  const { success } = await env.LIMIT.limit({ key: methods[request.method] === list ? `list ${who}` : who });
  if (!success) return say(429, { "Retry-After": "60" });
  // Goes on when the phone loses the connection, so that nothing stays half done.
  const work = methods[request.method](request, env);
  context.waitUntil(work.catch(() => {}));
  try {
    return await work;
  } catch (error) {
    if (error instanceof Refused) return tell(error.status, { error: error.word });
    throw error;
  }
}

/** What was sent. */
async function sent(request) {
  if (request.headers.get("Content-Type") !== "application/json") throw new Refused(400, "unreadable");
  const text = await read(request, ROUTE.body).catch(() => undefined);
  if (text === null) throw new Refused(413, "tooLarge");
  let body;
  try {
    body = JSON.parse(text);
  } catch {
    throw new Refused(400, "unreadable");
  }
  if (body?.format !== 1) throw new Refused(400, "unreadable");
  return body;
}

/** The account of the session in the header, and what is stored of it. */
async function session(request, { ROUTES: storage }) {
  const [, account, secret] = /^Bearer ([0-9a-f]{64})\.([0-9a-f]{64})$/.exec(request.headers.get("Authorization") ?? "") ?? [];
  const there = account && (await storage.get(AT.account(account)));
  const own = there && JSON.parse(await there.text());
  const name = secret && (await sha256(secret));
  if (!own?.sessions.includes(name)) throw new Refused(401, "signIn");
  return { account, own, name };
}

async function list(_, { ROUTES: storage }) {
  const there = await current(storage);
  return say(200, JSON_TYPE, there ? there.body : listOf([], random(8)));
}

/** The account of a token from Apple, which then never works again. */
async function person({ token, nonce }, { ROUTES: storage, ACCOUNT_KEY }) {
  const account = await accountOf(await personOf(token, nonce), ACCOUNT_KEY);
  if (!(await storage.put(AT.nonce(await sha256(nonce)), '{"format":1}', { onlyIf: NOTHING_YET }))) throw new Refused(401, "signIn");
  return account;
}

async function signIn(request, env) {
  const account = await person(await sent(request), env);
  const secret = random(32);
  const name = await sha256(secret);
  await edit(env.ROUTES, AT.account(account), (own) => ({
    format: 1, routes: {}, gone: [], ...own, sessions: [...(own?.sessions ?? []), name].slice(-SESSIONS),
  }));
  return tell(200, { session: `${account}.${secret}` });
}

async function publish(request, env) {
  const storage = env.ROUTES;
  const { account, name } = await session(request, env);
  const route = routeIn(await sent(request));
  if (await storage.head(AT.blocked(account))) throw new Refused(403, "blocked");
  const text = toStore(route, account);
  const isSame = async () => {
    const there = await storage.get(AT.route(route.id));
    return there && (await there.text()) === text;
  };
  const isThere = await isSame();
  if (isThere === false) throw new Refused(409, "taken");
  // First the account, as what it doesn't know of couldn't be taken back.
  let wasRefused = false;
  await edit(storage, AT.account(account), (own) => {
    if (!own?.sessions.includes(name)) throw new Refused(401, "signIn");
    if (own.gone.includes(route.id)) throw new Refused(410, "takenBack");
    if (Object.hasOwn(own.routes, route.id)) {
      wasRefused = own.routes[route.id] !== null;
      return undefined;
    }
    if (Object.keys(own.routes).length >= ROUTE.routes) throw new Refused(409, "tooMany");
    return { ...own, routes: { ...own.routes, [route.id]: null } };
  });
  // Somebody has looked at it since. The app hears about that from the account.
  if (isThere || wasRefused) return tell(200);
  if (!(await storage.put(AT.route(route.id), text, { onlyIf: NOTHING_YET, customMetadata: { account } }))) {
    if (await isSame()) return tell(200);
    await edit(storage, AT.account(account), (own) => own && { ...own, routes: without(own.routes, route.id) });
    throw new Refused(409, "taken");
  }
  // It was taken back, or the account deleted, while this was under way.
  const now = await storage.get(AT.account(account));
  const own = now && JSON.parse(await now.text());
  if (!own || !Object.hasOwn(own.routes, route.id)) {
    await storage.delete(AT.route(route.id));
    throw own ? new Refused(410, "takenBack") : new Refused(401, "signIn");
  }
  return tell(201);
}

const without = (routes, id) => Object.fromEntries(Object.entries(routes).filter(([other]) => other !== id));

async function takeBack(request, env) {
  const storage = env.ROUTES;
  const { account } = await session(request, env);
  const { id } = await sent(request);
  if (!isID(id)) throw new Refused(400, "unreadable");
  const there = await storage.get(AT.route(id));
  // A route that can't be read has its account in the metadata all the same.
  if (there && there.customMetadata?.account !== account) throw new Refused(403, "notYours");
  let isKnown = Boolean(there);
  await edit(storage, AT.account(account), (own) => {
    if (!own) throw new Refused(401, "signIn");
    isKnown ||= Object.hasOwn(own.routes, id) || own.gone.includes(id);
    return { ...own, routes: without(own.routes, id), gone: [...own.gone.filter((other) => other !== id), id].slice(-GONE) };
  });
  // One that never came has left nothing. Else all of it again, also when an earlier try was cut off.
  if (isKnown) await forget(storage, [id]);
  return say(204);
}

/** Routes go first, so that nothing can put them on the list again. */
async function forget(storage, ids) {
  await each(ids, (id) => storage.delete(AT.route(id)));
  await takeOff(storage, new Set(ids));
  await each(ids, (id) => storage.delete(marksOf(id)));
}

async function report(request, { ROUTES: storage }) {
  const { id, reason } = await sent(request);
  if (!isID(id) || typeof reason !== "string") throw new Refused(400, "unreadable");
  // Nothing for what isn't there, or anybody could fill the storage.
  if (await storage.head(AT.published(id))) {
    await storage.put(AT.report(id, REPORTS.includes(reason) ? reason : "other"), '{"format":1}', { onlyIf: NOTHING_YET });
  }
  return say(204);
}

async function standing(request, env) {
  const storage = env.ROUTES;
  const { account, own } = await session(request, env);
  const routes = new Map(Object.keys(own.routes).map((id) => [id, null]));
  await each(routes.keys(), async (id) => {
    if (own.routes[id] !== null) return routes.set(id, { id, state: "refused", reason: own.routes[id] });
    const there = await storage.get(AT.route(id));
    const name = there && storedRoute(await there.text(), id)?.name;
    // Just decided: the list isn't made anew yet.
    const mark = await storage.get(AT.refused(id));
    if (mark) {
      const { reason } = JSON.parse(await mark.text());
      return routes.set(id, { id, name, state: "refused", reason: REASONS.includes(reason) ? reason : "other" });
    }
    if (there) routes.set(id, { id, name, state: (await storage.head(AT.published(id))) ? "published" : "waiting" });
  });
  return tell(200, { blocked: Boolean(await storage.head(AT.blocked(account))), routes: [...routes.values()].filter(Boolean) });
}

async function remove(request, env) {
  const storage = env.ROUTES;
  const body = await sent(request);
  const account = await person(body, env);
  // First nobody can send anything more.
  const there = await storage.head(AT.account(account));
  const ids = new Set();
  if (there) await edit(storage, AT.account(account), (own) => own && (Object.keys(own.routes).forEach((id) => ids.add(id)), { format: 1, sessions: [], routes: {}, gone: [] }));
  // Also what the account doesn't know of, such as from a try that was cut off.
  for await (const [id, { customMetadata }] of inFolder(storage, "routes", { include: ["customMetadata"] })) if (customMetadata?.account === account) ids.add(id);
  if (ids.size) await forget(storage, [...ids]);
  await storage.delete(AT.account(account));
  // Last, and the rest is gone whatever Apple says.
  const isCode = typeof body.code === "string" && /^[\x21-\x7e]{1,1024}$/.test(body.code);
  return tell(200, { revoked: isCode && (await endSignIn(body.code, env)) });
}
