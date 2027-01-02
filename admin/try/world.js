// The Worker and its helper as they are deployed, in Cloudflare's own runtime on this computer, for the tests and for `pnpm try`. Their settings
// are those of the two wrangler.jsonc, read by wrangler itself. Everything outside is invented: the keys of Access, and all servers that it asks.
//
// The lock is the real one too. What gets in here are tokens signed with a key that is made anew for each run, for a team, an audience
// and an owner that don't exist. So there is nothing in the Worker that would let anybody in without a token.
import { build } from "esbuild";
import { createSign, generateKeyPairSync } from "node:crypto";
import { convertV4MiniflareOptions, Miniflare } from "miniflare";
import { fileURLToPath } from "node:url";
import { unstable_getMiniflareWorkerOptions as optionsOf, unstable_readConfig as readConfig } from "wrangler";

const here = (path) => fileURLToPath(new URL(path, import.meta.url));

export const ORIGIN = "https://admin.trailgood.app";
export const SECRETS = { ACCESS_TEAM: "invented.cloudflareaccess.com", ACCESS_AUDIENCE: "a1".repeat(32), OWNER_EMAIL: "owner@example.com" };

const base64url = (what) => Buffer.from(typeof what === "string" ? what : JSON.stringify(what)).toString("base64url");

/** A key as Access has them, and how to sign with it. */
export function newKey(kid) {
  const { publicKey, privateKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
  return {
    kid,
    publicKey,
    jwk: { ...publicKey.export({ format: "jwk" }), kid, alg: "RS256", use: "sig" },
    sign: (text, hash = "RSA-SHA256") => createSign(hash).update(text).sign(privateKey).toString("base64url"),
  };
}

export const claims = (more = {}) => {
  const now = Math.floor(Date.now() / 1000);
  return { iss: `https://${SECRETS.ACCESS_TEAM}`, aud: [SECRETS.ACCESS_AUDIENCE], email: SECRETS.OWNER_EMAIL, iat: now - 5, nbf: now - 5, exp: now + 600, type: "app", ...more };
};

/** A token with this head and body. What is undefined is left out. */
export function token(key, body = claims(), head = {}) {
  const text = `${base64url({ alg: "RS256", kid: key.kid, typ: "JWT", ...head })}.${base64url(body)}`;
  return `${text}.${key.sign(text)}`;
}

/** The name of the helper, whose storage DATA has the base maps. */
export const HELPER = "trailgood-maps";
/** What wrangler.jsonc has only as comments, as a deploy fails while these storages don't exist. */
export const PHOTO_BUCKETS = { PHOTOS_STORE: "trailgood-photos", ROUTES: "trailgood-routes", HELD: "trailgood-held-photos" };

const scripts = new Map();
/** The Worker in this folder, as Miniflare takes it. */
async function worker(folder, more) {
  const path = here(`${folder}worker.js`);
  if (!scripts.has(path)) {
    scripts.set(path, build({ entryPoints: [path], bundle: true, write: false, format: "esm", target: "es2024", external: ["cloudflare:workers"], logLevel: "warning" }).then(({ outputFiles }) => outputFiles[0].text));
  }
  const settings = here(`${folder}wrangler.jsonc`);
  const options = optionsOf(settings).workerOptions;
  return { ...options, name: readConfig({ config: settings }).name, rootPath: here(folder), modules: [{ type: "ESModule", path, contents: await scripts.get(path) }], ...more, ...(more.r2Buckets && { r2Buckets: { ...options.r2Buckets, ...more.r2Buckets } }) };
}

/**
 * @param {object} setup
 * @param {(request: Request) => Response | Promise<Response>} setup.outside Answers whatever the Worker asks.
 * @param {Record<string, string>} [setup.secrets]
 * @param {Record<string, string>} [setup.buckets] More storages for the site by their binding, such as PHOTO_BUCKETS.
 * @param {string[]} [setup.said] Gets what the Worker logs.
 */
export async function start({ outside, secrets = SECRETS, buckets = {}, said = [] }) {
  const workers = await Promise.all([
    worker("../", { bindings: secrets, r2Buckets: buckets, outboundService: outside }),
    worker("../maps/", { outboundService: () => new Response("The helper asks nobody.", { status: 500 }) }),
  ]);
  return new Miniflare(convertV4MiniflareOptions({ workers, handleStructuredLogs: ({ message }) => said.push(message) }));
}
