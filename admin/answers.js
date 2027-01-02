// What every answer has: headers that let the page do no more than it needs, and no word about what went wrong inside.

/** The pages by address. `github` lets one ask GitHub's public API by itself, and is never on a page with lines or photos. `map` is for those with a map. */
export const PAGES = {
  "/": { file: "today", github: true },
  "/trails": { file: "trails", map: true },
  "/data": { file: "data", github: true },
  "/servers": { file: "servers" },
  "/app": { file: "app" },
  "/photos": { file: "photos", map: true },
  // Not in the menu: one alert, whose name stands behind a "#", which no server gets.
  "/alert": { file: "alert", title: "Alert", under: "/photos" },
  "/routes": { file: "routes" },
  "/dates": { file: "dates" },
};

const rules = ({ github, map } = {}) =>
  [
    "default-src 'none'", "script-src 'self'", "style-src 'self'", "font-src 'self'",
    `connect-src 'self'${github ? " https://api.github.com" : ""}`,
    `img-src 'self'${map ? " data: blob:" : ""}`,
    "base-uri 'none'", "form-action 'none'", "frame-ancestors 'none'",
    // The map starts its worker in a way that these two forbid.
    ...(map ? ["worker-src 'self'"] : ["require-trusted-types-for 'script'", "trusted-types 'none'"]),
  ].join("; ");

const ALWAYS = {
  "Cache-Control": "no-store",
  "Cross-Origin-Opener-Policy": "same-origin",
  "Cross-Origin-Resource-Policy": "same-origin",
  "Permissions-Policy": "camera=(), geolocation=(), microphone=()",
  "Referrer-Policy": "no-referrer",
  "Strict-Transport-Security": "max-age=31536000",
  "X-Content-Type-Options": "nosniff",
  "X-Frame-Options": "DENY",
  "X-Robots-Tag": "noindex, nofollow",
};
const NOTHING = "default-src 'none'; frame-ancestors 'none'";

/** An answer with nothing of a page in it. */
export const say = (status, body = null, headers = {}) => new Response(body, { status, headers: { ...ALWAYS, "Content-Security-Policy": NOTHING, ...headers } });
export const tell = (what, status = 200) => say(status, JSON.stringify(what), { "Content-Type": "application/json" });

/** Something that the page may say as it is. Nothing else that goes wrong gets out. With a `code`, the page knows what to do about it. */
export class Problem extends Error {
  constructor(status, words, code) {
    super(words);
    this.status = status;
    this.code = code;
  }
}

/** A file of the site. Only those that are the same for everybody may stay in the browser, and it asks each time if they still are. */
export async function file(request, assets, page) {
  const url = new URL(request.url);
  const answer = await assets.fetch(new Request(new URL(page ? `/${page.file}.html` : url.pathname, url), { method: request.method, headers: pick(request.headers) }));
  if (answer.status !== 200 && answer.status !== 304) {
    await answer.body?.cancel();
    return say(404);
  }
  const headers = new Headers({ ...ALWAYS, "Content-Security-Policy": rules(page ?? { map: url.pathname.startsWith("/maplibre/") }) });
  for (const name of ["Content-Type", "ETag"]) if (answer.headers.has(name)) headers.set(name, answer.headers.get(name));
  if (!page) headers.set("Cache-Control", "private, no-cache");
  return new Response(answer.body, { status: answer.status, headers });
}

/** The token of Access and everything else stays here. */
function pick(headers) {
  const seen = headers.get("If-None-Match");
  return seen ? { "If-None-Match": seen } : {};
}

/** The JSON of a POST, of at most so many bytes. */
export async function asked(request, most = 16_384) {
  const parts = [];
  let size = 0;
  for await (const part of request.body ?? []) {
    size += part.byteLength;
    if (size > most) throw new Problem(413, "That is too much at once.");
    parts.push(part);
  }
  try {
    const body = JSON.parse(await new Blob(parts).text());
    if (body && typeof body === "object" && !Array.isArray(body)) return body;
  } catch {
    // Said below.
  }
  throw new Problem(400, "That can't be read.");
}
