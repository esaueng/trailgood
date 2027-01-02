// Sign in with Apple: whether a token is from Apple, for our app, new, and for this sign-in. And ending a sign-in at Apple.
// https://developer.apple.com/documentation/signinwithapple/verifying-a-user, read on December 31, 2026.
import { Refused, sha256 } from "./route.js";

const APPLE = "https://appleid.apple.com";
const APP = "app.trailgood";
/** Seconds. A token is used at once. Clocks can differ a little. */
const [OLDEST, AHEAD] = [600, 60];
/** ms. Apple changes its keys now and then. One we don't know is asked for, but not more often than this. */
const [STALE, AGAIN] = [86_400_000, 60_000];

const bytesOf = (base64url) => Uint8Array.from(atob(base64url.replaceAll("-", "+").replaceAll("_", "/")), (letter) => letter.charCodeAt(0));
const textOf = (base64url) => JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytesOf(base64url)));
const toBase64url = (bytes) => btoa(String.fromCharCode(...new Uint8Array(bytes))).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");

// Public, and the same for everybody, so they can stay in memory.
let known = { at: -Infinity, keys: [] };
async function keyOf(kid) {
  const find = () => known.keys.find((key) => key.kid === kid && key.kty === "RSA" && (key.alg ?? "RS256") === "RS256");
  const age = Date.now() - known.at;
  if (age < STALE && (find() || age < AGAIN)) return find();
  const answer = await fetch(`${APPLE}/auth/keys`, { redirect: "manual", signal: AbortSignal.timeout(10_000) });
  // Not the fault of whoever signs in: they can try again.
  if (!answer.ok) throw new Error("No keys from Apple");
  const { keys } = await answer.json();
  known = { at: Date.now(), keys };
  return find();
}

/**
 * Apple's ID for the person who signed in with this token. Throws `Refused` for any other token. Whether it was used before is for the caller.
 *
 * @param {unknown} token
 * @param {unknown} nonce What the app made for this sign-in. Apple was given its hash.
 */
export async function personOf(token, nonce) {
  const no = new Refused(401, "signIn");
  if (typeof token !== "string" || token.length > 8192 || typeof nonce !== "string" || !/^[0-9a-f]{64}$/.test(nonce)) throw no;
  const parts = token.split(".");
  if (parts.length !== 3) throw no;
  let head, claims, signature;
  try {
    [head, claims, signature] = [textOf(parts[0]), textOf(parts[1]), bytesOf(parts[2])];
  } catch {
    throw no;
  }
  // Only this one, whatever the token says: "none" and HMAC are how tokens are forged.
  if (head?.alg !== "RS256" || typeof head.kid !== "string") throw no;
  const jwk = await keyOf(head.kid);
  if (!jwk) throw no;
  const algorithm = { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" };
  const key = await crypto.subtle.importKey("jwk", { kty: "RSA", n: jwk.n, e: jwk.e }, algorithm, false, ["verify"]);
  if (!(await crypto.subtle.verify(algorithm, key, signature, new TextEncoder().encode(`${parts[0]}.${parts[1]}`)))) throw no;
  const now = Date.now() / 1000;
  const isGood = claims?.iss === APPLE && claims.aud === APP && claims.exp > now && claims.iat <= now + AHEAD && claims.iat >= now - OLDEST &&
    claims.nonce === (await sha256(nonce)) && typeof claims.sub === "string" && claims.sub.length > 0 && claims.sub.length <= 255;
  if (!isGood) throw no;
  return claims.sub;
}

/** The name of an account: nobody without our key can tell whose it is. */
export async function accountOf(person, secret) {
  // Without one, everybody could work out the names. So nobody gets in.
  if (!/^[0-9a-f]{64}$/.test(secret?.trim())) throw new Error("No key for the accounts");
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret.trim()), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const name = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(`TrailGood account 1\n${person}`));
  return Array.from(new Uint8Array(name), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

/** Whether Apple has ended the sign-in that this fresh code is from. What Apple gives us for that is used here and then forgotten. */
export async function endSignIn(code, env) {
  try {
    const own = { client_id: APP, client_secret: await clientSecret(env) };
    const given = await post("token", { ...own, code, grant_type: "authorization_code" });
    const { refresh_token: token } = await given.json();
    if (!given.ok || typeof token !== "string") return false;
    return (await post("revoke", { ...own, token, token_type_hint: "refresh_token" })).ok;
  } catch {
    return false;
  }
}

const post = (what, fields) =>
  fetch(`${APPLE}/auth/${what}`, { method: "POST", body: new URLSearchParams(fields), redirect: "manual", signal: AbortSignal.timeout(10_000) });

/** Shows Apple that we are who we are, for five minutes. */
async function clientSecret({ APPLE_TEAM, APPLE_KEY_ID, APPLE_KEY }) {
  const der = Uint8Array.from(atob(APPLE_KEY.replace(/-----[^-]+-----|\s/g, "")), (letter) => letter.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const now = Math.floor(Date.now() / 1000);
  const part = (what) => toBase64url(new TextEncoder().encode(JSON.stringify(what)));
  const body = `${part({ alg: "ES256", kid: APPLE_KEY_ID.trim() })}.${part({ iss: APPLE_TEAM.trim(), iat: now, exp: now + 300, aud: APPLE, sub: APP })}`;
  return `${body}.${toBase64url(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(body)))}`;
}
