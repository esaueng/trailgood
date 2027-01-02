// admin.trailgood.app: the private site of TrailGood's owner (README.md).
//
// Every request, also one for a picture, first has to come from the owner (lock.js). Nothing about a request is written down, and
// no error says more than that there was one. What is about lines or photos never stands in an address.
import { asked, file, PAGES, Problem, say, tell } from "./answers.js";
import * as app from "./app.js";
import * as dates from "./dates.js";
import * as drawings from "./drawings.js";
import * as files from "./files.js";
import * as held from "./held.js";
import * as lines from "./lines.js";
import { isOwner } from "./lock.js";
import * as photos from "./photos.js";
import * as servers from "./servers.js";

const HOST = "admin.trailgood.app";

/** What only reads, and has nothing in its address that says more than that. */
const GET = {
  "/api/lines": ({ HIKES }) => lines.list(HIKES),
  "/api/lines/count": ({ HIKES }) => lines.count(HIKES),
  "/api/photos": (env) => photos.list(env),
  "/api/photos/count": (env) => photos.count(env),
  "/api/photos/published": (env) => photos.published(env),
  "/api/held": (env) => held.list(env),
  "/api/held/count": (env) => held.count(env),
  "/api/drawings": ({ OWN }) => drawings.list(OWN),
  "/api/dates": ({ OWN }) => dates.get(OWN),
  "/api/files/index": () => files.index("index"),
  "/api/files/weather": () => files.index("weather"),
  "/api/files/index-source": () => files.index("index-source"),
  "/api/files/weather-source": () => files.index("weather-source"),
  "/api/servers": () => servers.check(),
  "/api/servers/numbers": (env) => servers.numbers(env),
  "/api/app": (env) => app.about(env),
};

/** What changes something, and what reads something whose name belongs in no address. */
const POST = {
  "/api/lines/read": ({ HIKES }, body) => lines.read(HIKES, body),
  "/api/lines/finish": ({ HIKES }, body) => lines.finish(HIKES, body),
  "/api/photos/read": photos.read,
  "/api/photos/picture": photos.picture,
  "/api/photos/approve": photos.show,
  "/api/photos/decline": photos.refuse,
  "/api/photos/keep": photos.keepIt,
  "/api/photos/take-down": photos.down,
  "/api/photos/block": photos.stop,
  "/api/photos/unblock": photos.unstop,
  "/api/held/read": held.read,
  "/api/held/look": held.look,
  "/api/held/saw": held.saw,
  "/api/held/clear": held.clear,
  "/api/held/report": held.report,
  "/api/held/destroy": held.destroy,
  "/api/held/forget": held.forget,
  "/api/held/take": held.take,
  "/api/drawings/read": ({ OWN }, body) => drawings.read(OWN, body),
  "/api/drawings/save": ({ OWN }, body) => drawings.save(OWN, body),
  "/api/drawings/remove": ({ OWN }, body) => drawings.remove(OWN, body),
  "/api/dates": ({ OWN }, body) => dates.save(OWN, body),
  "/api/files/whole": (_, body) => files.whole(body),
  "/api/files/piece": ({ MAPS }, body) => files.piece(MAPS, body),
};

/** Bytes. A drawing of 5,000 points has about 200,000. */
const LARGEST = 512 * 1024;

async function answer(request, env) {
  const url = new URL(request.url);
  const { method, headers } = request;
  const from = headers.get("Sec-Fetch-Site");
  if (url.host !== HOST || url.protocol !== "https:") return say(403);
  if (url.search) return say(404);

  if (url.pathname.startsWith("/api/")) {
    // Only our own page asks here, and no other website through the owner's browser.
    if (from !== "same-origin") return say(403);
    if (method === "GET") {
      const route = Object.hasOwn(GET, url.pathname) ? GET[url.pathname] : null;
      return route ? route(env) : say(Object.hasOwn(POST, url.pathname) ? 405 : 404);
    }
    if (method !== "POST") return say(405);
    if (headers.get("Origin") !== `https://${HOST}`) return say(403);
    if (headers.get("Content-Type") !== "application/json") return say(415);
    const route = Object.hasOwn(POST, url.pathname) ? POST[url.pathname] : null;
    return route ? route(env, await asked(request, LARGEST)) : say(Object.hasOwn(GET, url.pathname) ? 405 : 404);
  }

  if (method !== "GET" && method !== "HEAD") return say(405);
  if (Object.hasOwn(PAGES, url.pathname)) return file(request, env.ASSETS, PAGES[url.pathname]);
  // The pages have one address each.
  if (url.pathname.endsWith(".html")) return say(404);
  return file(request, env.ASSETS);
}

export default {
  async fetch(request, env) {
    if (!(await isOwner(request, env))) return say(403);
    try {
      return await answer(request, env);
    } catch (error) {
      if (error instanceof Problem) return tell({ problem: error.message, code: error.code }, error.status);
      // Without a word about why, here or in a log: it could quote a line or a photo.
      return tell({ problem: "Something went wrong here. Try again." }, 500);
    }
  },
};
