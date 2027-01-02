// share.trailgood.app: takes the hikes that people send with the TrailGood app, and lets them take a hike back (README.md).
//
//   PUT    /v1/hikes/<SHA-256 of the key>   the line of a hike, as JSON
//   DELETE /v1/hikes/<SHA-256 of the key>   with the key in the header TrailGood-Key: the line goes for good
//
// While PUBLISHING is "on", it also takes routes for other hikers (routes/service.js). While PHOTOS is "on" or "closed", there are photos too
// (photos/service.js), and a timer that looks after them (photos/timer.js). Otherwise those addresses are as unknown as any other.
//
// There is nothing else: nobody can read or list hikes here. What is stored is written anew from the numbers that were checked,
// so nothing else that was in a request can get in. Nothing about a request is written down: no address, no header, no log.

import { counted, LIMITS, LOOKED_AT, MARK, rebuild } from "./hike.js";
import { isThere } from "./photos/gone.js";
import { sharing } from "./photos/service.js";
import { turn } from "./photos/timer.js";
import { read, say } from "./request.js";
import { publishing } from "./routes/service.js";

const PATH = /^\/v1\/hikes\/([0-9a-f]{64})$/;
const KEY = /^[0-9a-f]{64}$/;

const place = (name) => `v1/${name}.json`;

async function put(request, name, hikes) {
  if (request.headers.get("Content-Type") !== "application/json") return say(400);
  const text = await read(request, LIMITS.body).catch(() => undefined);
  if (text === null) return say(413);
  let body;
  try {
    body = rebuild(text);
  } catch {
    return say(400);
  }
  // Only if there is nothing yet, which the storage decides when it writes and not before (README.md). No metadata: the storage
  // itself notes when it came, for deleting it in time.
  if (await hikes.put(place(name), body, { onlyIf: new Headers({ "If-None-Match": "*" }) })) return say(201);
  // The app asks again when it didn't hear the answer. Someone may have looked at the line since.
  const there = await (await hikes.get(place(name)))?.text();
  return say(there === body || there === LOOKED_AT ? 200 : there === MARK ? 410 : 409);
}

async function remove(request, name, hikes) {
  const key = request.headers.get("TrailGood-Key") ?? "";
  if (!KEY.test(key)) return say(403);
  const bytes = Uint8Array.from(key.match(/../g), (pair) => parseInt(pair, 16));
  const hash = Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)), (byte) => byte.toString(16).padStart(2, "0"));
  if (hash.join("") !== name) return say(403);
  // Not deleted but replaced, in one step, by a mark that says nothing but that. The line can still be on its way, as when the
  // phone lost the connection: it would be stored after this, and nobody would have the key to it any more. So also when there
  // is nothing yet.
  await hikes.put(place(name), MARK);
  return say(204);
}

export default {
  async fetch(request, env, context) {
    try {
      const url = new URL(request.url);
      const answer = !url.search &&
        ((env.PUBLISHING === "on" && publishing(request, url.pathname, env, context)) || (isThere(env) && sharing(request, url.pathname, env, context)));
      if (answer) return await answer;
      const name = PATH.exec(url.pathname)?.[1];
      if (!name || url.search) return say(404);
      if (request.method !== "PUT" && request.method !== "DELETE") return say(405, { Allow: "PUT, DELETE" });
      // Cloudflare counts this for a minute, in memory. It isn't stored.
      const { success } = await env.LIMIT.limit({ key: counted(request.headers.get("CF-Connecting-IP")) });
      if (!success) return say(429, { "Retry-After": "60" });
      return await (request.method === "PUT" ? put : remove)(request, name, env.HIKES);
    } catch {
      // Without a word about why, here or in a log.
      return say(503);
    }
  },
  /** Every five minutes, once there is a timer in wrangler.jsonc. It does nothing while there are no photos. */
  scheduled: (_, env) => turn(env),
};
