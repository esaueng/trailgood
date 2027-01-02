// The page's own server. Only this computer can reach it, and only the page that it opened itself gets anything about a line:
//
// - It listens on 127.0.0.1 and answers only to that name, so no other website can point a name of its own at it.
// - Whatever is about lines needs a secret of this run in a header. Another page can't send one without asking first, and is
//   told no. The page gets it once, from an address that works a single time, and takes that out of the address bar. A cookie
//   would go to every other program on 127.0.0.1 too.
// - Nothing may be kept: no cache, no log, and errors say nothing about a line.
import { randomBytes, timingSafeEqual } from "node:crypto";
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { fileURLToPath } from "node:url";
import { inWords, Plain } from "../plain.js";

const here = (path) => fileURLToPath(new URL(path, import.meta.url));
const APP = here("../../App/Resources/MapAssets");
const [JS, CSS, FONT] = ["text/javascript; charset=utf-8", "text/css; charset=utf-8", "font/woff2"];
/** The only files there are. None is about a line. */
const FILES = {
  "/page.js": [here("page/page.js"), JS],
  "/map.js": [here("page/map.js"), JS],
  "/views.js": [here("page/views.js"), JS],
  "/parts.js": [here("page/parts.js"), JS],
  "/page.css": [here("page/page.css"), CSS],
  "/views.css": [here("page/views.css"), CSS],
  "/maplibre/maplibre-gl.mjs": [here("node_modules/maplibre-gl/dist/maplibre-gl.mjs"), JS],
  "/maplibre/maplibre-gl-worker.mjs": [here("node_modules/maplibre-gl/dist/maplibre-gl-worker.mjs"), JS],
  "/maplibre/maplibre-gl.css": [here("node_modules/maplibre-gl/dist/maplibre-gl.css"), CSS],
  "/style-light.json": [`${APP}/style-light.json`, "application/json"],
  "/style-dark.json": [`${APP}/style-dark.json`, "application/json"],
  "/national-park-bold.woff2": [here("../../site/public/fonts/national-park-bold.woff2"), FONT],
  "/national-park-extrabold.woff2": [here("../../site/public/fonts/national-park-extrabold.woff2"), FONT],
};
const LETTERS = /^\/fonts\/(Noto Sans (?:Medium|Italic))\/(\d{1,5}-\d{1,5})\.pbf$/;
const TILE = /^\/api\/tiles\/([a-z0-9-]{1,60})\/(\d{1,2})\/(\d{1,6})\/(\d{1,6})$/;

const HEADERS = {
  "Cache-Control": "no-store",
  "Content-Security-Policy": [
    "default-src 'none'", "script-src 'self'", "style-src 'self'", "font-src 'self'", "connect-src 'self'", "worker-src 'self'",
    "img-src 'self' data: blob:", "base-uri 'none'", "form-action 'none'", "frame-ancestors 'none'",
  ].join("; "),
  "Cross-Origin-Opener-Policy": "same-origin",
  "Cross-Origin-Resource-Policy": "same-origin",
  "Permissions-Policy": "geolocation=(), camera=(), microphone=()",
  "Referrer-Policy": "no-referrer",
  "X-Content-Type-Options": "nosniff",
  "X-Frame-Options": "DENY",
};
/** Bytes. A drawing is far smaller. */
const LARGEST = 1 << 20;

/**
 * @param {import("./session.js").Session} session
 * @returns The `address` to open, which works once, and how to `close` it.
 */
export async function serve(session, { port = 0 } = {}) {
  const secret = randomBytes(32).toString("hex");
  let ticket = randomBytes(32).toString("hex");
  const equal = (given, wanted) => typeof given === "string" && given.length === wanted.length && timingSafeEqual(Buffer.from(given), Buffer.from(wanted));
  let host;

  const server = createServer({ maxHeaderSize: 16_384 }, async (request, response) => {
    const say = (status, body = "", type = "text/plain; charset=utf-8") => {
      response.writeHead(status, { ...HEADERS, "Content-Type": type });
      response.end(request.method === "HEAD" ? undefined : body);
    };
    const tell = (what) => say(200, JSON.stringify(what), "application/json");
    try {
      const { method, headers } = request;
      if (headers.host !== host) return say(403);
      if (headers.origin !== undefined && headers.origin !== `http://${host}`) return say(403);
      // Browsers say where a request is from. "none" is the person: a typed address, or the one that we open.
      if (!["same-origin", "none", undefined].includes(headers["sec-fetch-site"])) return say(403);
      // Not URL, which would tidy up what isn't one of ours.
      const path = decodeURIComponent(request.url);

      if (path.startsWith("/api/")) {
        if (!equal(headers["trailgood-review"], secret)) return say(403);
        if (method === "GET") {
          if (path === "/api/overview") return tell(session.overview());
          if (path === "/api/attribution") return say(200, await session.attribution());
          const place = /^\/api\/places\/(\d{1,6})$/.exec(path);
          if (place) {
            const found = session.place(Number(place[1]));
            return found ? tell(found) : say(404);
          }
          const tile = TILE.exec(path);
          if (tile) {
            const data = session.hasMap(tile[1]) && Number(tile[2]) <= 15 ? await session.tile(tile[1], ...tile.slice(2).map(Number)) : null;
            return data ? say(200, data, "application/x-protobuf") : say(204);
          }
          return say(404);
        }
        if (method !== "POST" || headers.origin === undefined || headers["content-type"] !== "application/json") return say(405);
        const asked = await read(request);
        if (path === "/api/finish") return tell(await session.finish(asked.lines));
        const draft = /^\/api\/places\/(\d{1,6})\/draft$/.exec(path);
        if (draft) return tell({ path: await session.saveDraft(Number(draft[1]), asked) });
        return say(404);
      }

      if (method !== "GET" && method !== "HEAD") return say(405);
      const html = "text/html; charset=utf-8";
      if (path === "/") return say(200, await page(""), html);
      const start = /^\/start\/([0-9a-f]{64})$/.exec(path);
      if (start) {
        if (method !== "GET" || !ticket || !equal(start[1], ticket)) return say(403, "This address worked once. Run pnpm review again.");
        ticket = null;
        return say(200, await page(secret), html);
      }
      if (Object.hasOwn(FILES, path)) return say(200, await readFile(FILES[path][0]), FILES[path][1]);
      const letters = LETTERS.exec(path);
      if (letters) return say(200, await readFile(`${APP}/fonts/${letters[1]}/${letters[2]}.pbf`).catch(() => ""), "application/x-protobuf");
      return say(404);
    } catch (error) {
      if (response.headersSent) return response.destroy();
      return say(error instanceof Plain ? 400 : 500, inWords(error));
    }
  });
  await new Promise((ready, fail) => server.once("error", fail).listen(port, "127.0.0.1", ready));
  host = `127.0.0.1:${server.address().port}`;
  return {
    address: `http://${host}/start/${ticket}`,
    close: () => new Promise((end) => {
      server.close(end);
      server.closeAllConnections();
    }),
  };
}

const page = async (secret) => (await readFile(here("page/index.html"), "utf8")).replace("{SECRET}", secret);

async function read(request) {
  const parts = [];
  let size = 0;
  for await (const part of request) {
    size += part.length;
    if (size > LARGEST) throw new Plain("That is too much for one drawing.");
    parts.push(part);
  }
  try {
    const asked = JSON.parse(Buffer.concat(parts));
    if (asked && typeof asked === "object") return asked;
  } catch {
    // Said below.
  }
  throw new Plain("That can't be read.");
}
