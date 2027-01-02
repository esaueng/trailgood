// Routes that hikers offer to others (../README.md, "Publishing a route"). Only there while PUBLISHING is "on".
import { leaving } from "../photos/gone.js";
import { standingOf } from "../photos/standing.js";
import { say } from "../request.js";
import { answer, JSON_TYPE, NOTHING_YET, sent, session, tell } from "./answer.js";
import { accountOf, endSignIn, personOf } from "./apple.js";
import { edit, forget, leave, mark, takenBack } from "./gone.js";
import { current } from "./list.js";
import { AT, each, isID, random, reasonIn, Refused, REPORTS, ROUTE, routeIn, sha256, storedRoute, toStore } from "./route.js";

/** Of an account. */
const SESSIONS = 5;

/** For routes and photos together. */
export const ACCOUNT = {
  "/v1/account": { GET: standing },
  "/v1/account/sign-in": { POST: signIn },
  "/v1/account/delete": { POST: remove },
};
const ADDRESSES = {
  "/v1/routes": { GET: list, POST: publish },
  "/v1/routes/take-back": { POST: takeBack },
  "/v1/routes/report": { POST: report },
  ...ACCOUNT,
};

/** The answer, or undefined when the address isn't one of these. */
export function publishing(request, path, env, context) {
  if (!Object.hasOwn(ADDRESSES, path)) return undefined;
  const methods = ADDRESSES[path];
  // The list by itself, or a house full of hikers couldn't send anything for a minute.
  return answer(request, methods, env, context, (who, method) => env.LIMIT.limit({ key: methods[method] === list ? `list ${who}` : who }));
}

async function list(_, env) {
  const there = await current(env.ROUTES, leaving(env));
  // Not an empty one, or one that lacks some: phones would take it for the newest, and throw away what they have.
  return there ? say(200, JSON_TYPE, there.body) : say(503);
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
  const there = await env.ROUTES.head(AT.account(account));
  // A deletion that was cut off is finished first. While one is under way, this says "not now".
  const seen = there?.customMetadata?.deleting;
  if (seen) await leave(env.ROUTES, account, seen, leaving(env));
  await edit(env.ROUTES, AT.account(account), (own) => {
    if (own?.deleting) throw new Refused(503);
    return { format: 1, routes: {}, gone: [], ...own, sessions: [...(own?.sessions ?? []), name].slice(-SESSIONS) };
  });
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
  if (!own || own.deleting || !Object.hasOwn(own.routes, route.id)) {
    await storage.delete(AT.route(route.id));
    throw own && !own.deleting ? new Refused(410, "takenBack") : new Refused(401, "signIn");
  }
  return tell(201);
}

const without = (routes, id) => Object.fromEntries(Object.entries(routes).filter(([other]) => other !== id));

async function takeBack(request, env) {
  const storage = env.ROUTES;
  const { account, name } = await session(request, env);
  const { id } = await sent(request);
  if (!isID(id)) throw new Refused(400, "unreadable");
  const there = await storage.get(AT.route(id));
  // A route that can't be read has its account in the metadata all the same.
  if (there && there.customMetadata?.account !== account) throw new Refused(403, "notYours");
  let isKnown = Boolean(there);
  // From here on it is taken back, whatever happens: once the account has forgotten it, nobody else would know.
  await mark(storage, id, account, there?.version);
  try {
    await edit(storage, AT.account(account), (own) => {
      // Not in a new account of the same person either.
      if (!own?.sessions.includes(name)) throw new Refused(401, "signIn");
      isKnown ||= Object.hasOwn(own.routes, id) || own.gone.includes(id);
      return takenBack(own, id);
    });
  } catch (error) {
    // The account is being deleted, and its routes with it.
    if (error instanceof Refused) await storage.delete(AT.going(id));
    throw error;
  }
  // One that never came has left nothing. Else all of it again, also when an earlier try was cut off.
  await (isKnown ? forget(storage, [id]) : storage.delete(AT.going(id)));
  return say(204);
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
    if (mark) return routes.set(id, { id, name, state: "refused", reason: reasonIn(await mark.text()) });
    if (there) routes.set(id, { id, name, state: (await storage.head(AT.published(id))) ? "published" : "waiting" });
  });
  const photos = await standingOf(env, own);
  return tell(200, { blocked: Boolean(await storage.head(AT.blocked(account))), routes: [...routes.values()].filter(Boolean), ...(photos && { photos }) });
}

async function remove(request, env) {
  const body = await sent(request);
  const account = await person(body, env);
  await leave(env.ROUTES, account, undefined, leaving(env));
  // Last, and the rest is gone whatever Apple says.
  const isCode = typeof body.code === "string" && /^[\x21-\x7e]{1,1024}$/.test(body.code);
  return tell(200, { revoked: isCode && (await endSignIn(body.code, env)) });
}
