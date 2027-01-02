// The whole site on this computer, with invented lines, drawings, dates and services: `pnpm try [state]` (../README.md, "Trying it out").
// It is the deployed Worker with its lock. This server stands before it, as Access does, and signs the tokens with a key of this run.
import { createServer } from "node:http";
import { fileURLToPath } from "node:url";
import { make } from "../build.js";
import { lengthOf } from "../maps/piece.js";
import { DATA, file, github, outside } from "./outside.js";
import { seedPhotos } from "./photos.js";
import { seed, trailsToTry } from "./seed.js";
import { HELPER, newKey, ORIGIN, PHOTO_BUCKETS, SECRETS, start, token } from "./world.js";

export const STATES = {
  much: "much waits",
  nothing: "nothing waits, and nothing is there",
  failing: "jobs fail, and keys aren't taken",
  silent: "no service answers",
  nokeys: "no keys for Cloudflare and Apple, and photos aren't switched on",
};
const KEYS = { CLOUDFLARE_ACCOUNT: "0".repeat(32), CLOUDFLARE_ANALYTICS_TOKEN: "invented", APPLE_KEY_ID: "INVENTED00", APPLE_ISSUER: "invented" };
const GITHUB = "https://api.github.com/repos/esaueng/trailgood-data";

export async function serve(state, { port = 0 } = {}) {
  const key = newKey("invented");
  const { privateKey } = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign"]);
  const pem = `-----BEGIN PRIVATE KEY-----\n${Buffer.from(await crypto.subtle.exportKey("pkcs8", privateKey)).toString("base64")}\n-----END PRIVATE KEY-----`;
  const site = await start({ outside: outside(state, [key.jwk]), secrets: { ...SECRETS, ...(state !== "nokeys" && { ...KEYS, APPLE_KEY: pem }) }, buckets: state === "nokeys" ? {} : PHOTO_BUCKETS });
  const { hikes, own } = await seed(state);
  for (const [name, all] of [["HIKES", hikes], ["OWN", own]]) {
    const bucket = await site.getR2Bucket(name);
    for (const [path, text] of Object.entries(all)) await bucket.put(path, text);
  }

  if (state !== "nokeys" && state !== "nothing") {
    const [photos, routes, held] = await Promise.all(Object.keys(PHOTO_BUCKETS).map((name) => site.getR2Bucket(name)));
    await seedPhotos({ photos, routes, held }, await trailsToTry());
  }

  /** The real map goes whole into the storage of the helper, the first time that a piece of it is asked for. */
  const maps = new Map();
  async function bring(question) {
    const { name, bytes } = JSON.parse(question);
    if (maps.has(name) || lengthOf({ name, from: 0, bytes }) === null) return maps.get(name);
    maps.set(name, put(name).catch(() => maps.delete(name)));
    return maps.get(name);
  }
  async function put(name) {
    const answer = await file(`${DATA}app-files/${name}`);
    if (answer.ok) await (await site.getR2Bucket("DATA", HELPER)).put(`app-files/${name}`, await answer.arrayBuffer());
  }

  let host;
  const server = createServer(async (request, response) => {
    // Only under this name, so that no other website can reach it through one of its own.
    if (request.headers.host !== host) return response.writeHead(403).end();
    if (request.url === "/cdn-cgi/access/logout") return response.writeHead(200, { "Content-Type": "text/plain" }).end("Here Cloudflare Access would sign you out.");
    if (request.url.startsWith("/invented-github/")) {
      const answer = github(request.url, state);
      return response.writeHead(answer.status, { "Content-Type": "application/json" }).end(await answer.text());
    }
    const parts = [];
    for await (const part of request) parts.push(part);
    if (request.url === "/api/files/piece" && state !== "silent") await bring(Buffer.concat(parts)).catch(() => {});
    const headers = { "Cf-Access-Jwt-Assertion": token(key) };
    for (const name of ["content-type", "sec-fetch-site", "if-none-match"]) if (request.headers[name]) headers[name] = request.headers[name];
    if (request.headers.origin) headers.Origin = request.headers.origin === `http://${host}` ? ORIGIN : request.headers.origin;
    const answer = await site.dispatchFetch(ORIGIN + request.url, { method: request.method, headers, body: parts.length ? Buffer.concat(parts) : undefined, redirect: "manual" });
    let body = Buffer.from(await answer.arrayBuffer());
    if (request.url.endsWith(".js")) body = Buffer.from(body.toString().replaceAll(GITHUB, `http://${host}/invented-github`));
    const given = Object.fromEntries([...answer.headers].filter(([name]) => !["content-length", "content-encoding", "transfer-encoding"].includes(name)));
    response.writeHead(answer.status, given).end(request.method === "HEAD" ? undefined : body);
  });
  await new Promise((ready, fail) => server.once("error", fail).listen(port, "127.0.0.1", ready));
  host = `127.0.0.1:${server.address().port}`;
  return {
    address: `http://${host}/`,
    site,
    close: async () => {
      server.closeAllConnections();
      await new Promise((end) => server.close(end));
      await site.dispose();
    },
  };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const state = process.argv[2] ?? "much";
  if (!Object.hasOwn(STATES, state) || process.argv.length > 3) {
    console.error(`Usage: pnpm try [state]\n${Object.entries(STATES).map(([name, words]) => `  ${name.padEnd(8)} ${words}`).join("\n")}`);
    process.exit(2);
  }
  await make();
  const { address, close } = await serve(state, { port: 8790 });
  console.log(`${address} (${STATES[state]}). Ctrl+C ends it.`);
  process.once("SIGINT", () => close().then(() => process.exit(0)));
}
