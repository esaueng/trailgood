// The Worker as it is deployed, in Cloudflare's own runtime on this computer, for the tests and for `pnpm try`. Its settings are those of
// wrangler.jsonc, read by wrangler itself. Everything outside is invented: the keys of Access, and all servers that it asks.
//
// The lock is the real one too. What gets in here are tokens signed with a key that is made anew for each run, for a team, an audience
// and an owner that don't exist. So there is nothing in the Worker that would let anybody in without a token.
import { build } from "esbuild";
import { createSign, generateKeyPairSync } from "node:crypto";
import { convertV4MiniflareOptions, Miniflare } from "miniflare";
import { fileURLToPath } from "node:url";
import { unstable_getMiniflareWorkerOptions as optionsOf } from "wrangler";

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

let script;
const bundled = () =>
  (script ??= build({ entryPoints: [here("../worker.js")], bundle: true, write: false, format: "esm", target: "es2024", logLevel: "warning" }).then(({ outputFiles }) => outputFiles[0].text));

/**
 * @param {object} setup
 * @param {(request: Request) => Response | Promise<Response>} setup.outside Answers whatever the Worker asks.
 * @param {Record<string, string>} [setup.secrets]
 * @param {string[]} [setup.said] Gets what the Worker logs.
 */
export async function start({ outside, secrets = SECRETS, said = [] }) {
  const { workerOptions } = optionsOf(here("../wrangler.jsonc"));
  return new Miniflare(convertV4MiniflareOptions({
    ...workerOptions,
    rootPath: here(".."),
    modules: [{ type: "ESModule", path: here("../worker.js"), contents: await bundled() }],
    bindings: secrets,
    outboundService: outside,
    handleStructuredLogs: ({ message }) => said.push(message),
  }));
}
