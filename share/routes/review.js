// What a person does with the routes that hikers offer (../README.md, "The modules for the review"). For any page or command: no log, no
// server, nothing but the storage that is given. The Worker carries out what is decided here (list.js).
import { ROUTE_KEYS } from "./keys.js";
import { Problem } from "./problem.js";
import { AT, decode, inFolder, isID, isListed, message, REASONS, REPORTS, sha256, storedRoute } from "./route.js";
import { isSigned, signRoute } from "./sign.js";

const ACCOUNT = /^[0-9a-f]{64}$/;
const MARK = '{"format":1}';
/** Of what a person has seen. Any other text would have another one. */
const digest = (route) => sha256(new TextDecoder().decode(message(route, "")));

async function jsonAt(storage, key) {
  const there = await storage.get(key);
  if (!there) return null;
  try {
    return JSON.parse(await there.text()) ?? {};
  } catch {
    return {};
  }
}

/** How many files the Worker couldn't read when it made the list. It says so in the metadata, which comes with the names. */
async function unreadableIn(storage) {
  const { objects } = await storage.list({ prefix: AT.list, include: ["customMetadata"] });
  const number = Number(objects.find(({ key }) => key === AT.list)?.customMetadata?.unreadable);
  return Number.isSafeInteger(number) && number > 0 ? number : 0;
}

/** The IDs of what waits, is approved or published, what was reported for what, and how many files are damaged. Reads no route. */
export async function overview(storage) {
  const names = async (folder) => {
    const found = new Set();
    for await (const [name] of inFolder(storage, folder)) found.add(name);
    return found;
  };
  // A mark comes after its route. So the routes are last, and what is missing then is gone.
  const [published, refused, approved, reports, blocked] = [
    await names("published"), await names("refused"), await names("approved"), await names("reports"), await names("blocked"),
  ];
  const routes = [...(await names("routes"))].filter((id) => isID(id) && !refused.has(id)).sort();
  const reported = new Map();
  for (const name of reports) {
    const [id, reason] = name.split("/");
    if (REPORTS.includes(reason) && published.has(id) && routes.includes(id)) reported.set(id, [...(reported.get(id) ?? []), reason]);
  }
  return {
    waiting: routes.filter((id) => !published.has(id) && !approved.has(id)),
    approved: routes.filter((id) => !published.has(id) && approved.has(id)),
    published: routes.filter((id) => published.has(id)),
    reported: [...reported].map(([id, reasons]) => ({ id, reasons })),
    blocked: [...blocked].filter((account) => ACCOUNT.test(account)),
    unreadable: await unreadableIn(storage),
  };
}

/** A route with its state, or null when it is gone, or still there although it is being taken back or its account doesn't list it. */
export async function readRoute(storage, id) {
  const there = isID(id) ? await storage.get(AT.route(id)) : null;
  if (!there) return null;
  const route = storedRoute(await there.text(), id);
  if (!route) throw new Problem("unreadable", "What is stored there isn't a route.");
  const isOwn = await isListed(storage, route.account, id);
  // Whichever upload the mark is about: Cloudflare's REST API doesn't say. If it is another one, the next lists take the mark away.
  if (isOwn === false || (await storage.get(AT.going(id)))) return null;
  const read = { ...route, places: decode(route.line) };
  const refused = await jsonAt(storage, AT.refused(id));
  if (refused) return { ...read, state: "refused", reason: REASONS.includes(refused.reason) ? refused.reason : "other" };
  if (await storage.get(AT.published(id))) return { ...read, state: "published" };
  // One that is published stays, and can be taken down. But nobody decides about one that may have been taken back.
  if (!isOwn) throw new Problem("unreadable", "The account of this route can't be read.");
  return { ...read, state: (await storage.get(AT.approved(id))) ? "approved" : "waiting" };
}

async function routeIn(storage, id, states) {
  const route = await readRoute(storage, id);
  if (!route) throw new Problem("gone", "This route is gone. The hiker may have taken it back.");
  if (!states.includes(route.state)) throw new Problem("state", `This route is ${route.state}, so that can't be done.`);
  return route;
}

const write = async (storage, key, what) => void (await storage.put(key, typeof what === "string" ? what : JSON.stringify({ format: 1, ...what })));

/** A person has seen this route and wants it published. Nobody gets it before it is signed. */
export async function approve(storage, route) {
  const now = await routeIn(storage, route.id, ["waiting", "approved"]);
  if (await storage.get(AT.blocked(now.account))) throw new Problem("blocked", "The account of this route is blocked.");
  const seen = await digest(route);
  if (seen !== (await digest(now))) throw new Problem("changed", "The route isn't the one that was shown.");
  await write(storage, AT.approved(route.id), { sha256: seen });
}

const refuse = (states) => async (storage, id, reason) => {
  if (!REASONS.includes(reason)) throw new Problem("reason", "There is no such reason.");
  await routeIn(storage, id, states);
  await write(storage, AT.refused(id), { reason });
};
/** It isn't used. The Worker deletes it, and the hiker reads why. */
export const decline = refuse(["waiting", "approved", "refused"]);
/** The same for one that is published already. */
export const takeDown = refuse(["published", "refused"]);

/** Forgets what a route was reported for. */
export async function settle(storage, id) {
  if (!isID(id)) throw new Problem("gone", "That isn't the ID of a route.");
  await storage.delete(REPORTS.map((reason) => AT.report(id, reason)));
}

/** It can't publish any more. The Worker deletes its routes when it makes the list the next time. Unblocking before that keeps them, and after that brings nothing back. */
export async function block(storage, account) {
  if (!ACCOUNT.test(account)) throw new Problem("gone", "That isn't an account.");
  await write(storage, AT.blocked(account), MARK);
}
export async function unblock(storage, account) {
  if (!ACCOUNT.test(account)) throw new Problem("gone", "That isn't an account.");
  await storage.delete(AT.blocked(account));
}

/** Puts a signature there, and with that the route on the next list. */
export async function publish(storage, route, signature, keys = ROUTE_KEYS) {
  const now = await routeIn(storage, route.id, ["approved", "published"]);
  if (await storage.get(AT.blocked(now.account))) throw new Problem("blocked", "The account of this route is blocked.");
  const approved = now.state === "published" ? null : (await jsonAt(storage, AT.approved(route.id)))?.sha256;
  const own = await digest(route);
  if (own !== (await digest(now)) || (approved !== null && own !== approved)) throw new Problem("changed", "The route isn't what was approved.");
  if (!(await isSigned(route, signature, keys))) throw new Problem("key", "The app wouldn't take this signature.");
  await write(storage, AT.published(route.id), { key: signature.key, ed25519: signature.ed25519 });
}

/**
 * Signs and publishes what is approved. One that can't be read, or whose account can't, is `unreadable`, and not among those that were `left` on purpose.
 *
 * @param {{ key: string, privateKey: string | CryptoKey }} signer
 * @param {(route: object) => boolean | Promise<boolean>} look The last look at each. Whatever isn't `true` leaves it as it is.
 */
export async function signApproved(storage, signer, look, keys = ROUTE_KEYS) {
  const done = { signed: [], left: [], unreadable: [] };
  for (const id of (await overview(storage)).approved) {
    let route;
    try {
      route = await readRoute(storage, id);
    } catch (error) {
      if (error.code !== "unreadable") throw error;
      // The others are signed all the same.
      done.unreadable.push(id);
      continue;
    }
    if (route?.state !== "approved") continue;
    const isWanted = (await look(route)) === true;
    if (isWanted) await publish(storage, route, await signRoute(route, signer), keys);
    (isWanted ? done.signed : done.left).push(id);
  }
  return done;
}
