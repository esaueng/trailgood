// What the addresses for routes and those for photos (../photos/service.js) have in common: who may ask how often, what was sent, and whose it is.
import { counted } from "../hike.js";
import { read, say } from "../request.js";
import { AT, Refused, ROUTE, sha256 } from "./route.js";

export const JSON_TYPE = { "Content-Type": "application/json" };
export const tell = (status, what) => say(status, JSON_TYPE, JSON.stringify({ format: 1, ...what }));
export const NOTHING_YET = new Headers({ "If-None-Match": "*" });

/** Answers with the one of `methods` that was asked for, or says why not. `limit` counts whoever asks. */
export async function answer(request, methods, env, context, limit) {
  if (!Object.hasOwn(methods, request.method)) return say(405, { Allow: Object.keys(methods).join(", ") });
  const { success } = await limit(counted(request.headers.get("CF-Connecting-IP")), request.method);
  if (!success) return say(429, { "Retry-After": "60" });
  // Goes on when the phone loses the connection, so that nothing stays half done.
  const work = methods[request.method](request, env);
  context.waitUntil(work.catch(() => {}));
  try {
    return await work;
  } catch (error) {
    if (error instanceof Refused) return error.word ? tell(error.status, { error: error.word }) : say(error.status);
    throw error;
  }
}

/** What was sent, if it has at most `most` bytes. Nothing of it is looked at before that is known. */
export async function sent(request, most = ROUTE.body) {
  if (request.headers.get("Content-Type") !== "application/json") throw new Refused(400, "unreadable");
  const text = await read(request, most).catch(() => undefined);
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
export async function session(request, { ROUTES: storage }) {
  const [, account, secret] = /^Bearer ([0-9a-f]{64})\.([0-9a-f]{64})$/.exec(request.headers.get("Authorization") ?? "") ?? [];
  const there = account && (await storage.get(AT.account(account)));
  const own = there && JSON.parse(await there.text());
  const name = secret && (await sha256(secret));
  if (!own?.sessions.includes(name)) throw new Refused(401, "signIn");
  return { account, own, name };
}
