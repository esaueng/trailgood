// The signature without which no phone takes a route (../README.md, "The signature"). Where the private key is from is the caller's matter.
import { ROUTE_KEYS } from "./keys.js";
import { Problem } from "./problem.js";
import { message } from "./route.js";

const bytesOf = (base64) => Uint8Array.from(atob(base64), (letter) => letter.charCodeAt(0));

/**
 * Signs a route. Touches nothing else, and keeps the key nowhere.
 *
 * @param {{ id: string, name: string, length: number, line: string }} route
 * @param {{ key: string, privateKey: string | CryptoKey }} signer The name of the key, and the private part as PKCS #8 in base64.
 * @returns {Promise<{ key: string, ed25519: string }>}
 */
export async function signRoute(route, { key, privateKey }) {
  let signature;
  try {
    const own = typeof privateKey === "string" ? await crypto.subtle.importKey("pkcs8", bytesOf(privateKey), "Ed25519", false, ["sign"]) : privateKey;
    signature = await crypto.subtle.sign("Ed25519", own, message(route, key));
  } catch {
    // Without the reason, which could quote the key.
    throw new Problem("key", "The private key can't be used.");
  }
  return { key, ed25519: btoa(String.fromCharCode(...new Uint8Array(signature))) };
}

/** Whether the app would take it: the same check, with the same keys. */
export async function isSigned(route, signature, keys = ROUTE_KEYS) {
  try {
    if (!Object.hasOwn(keys, signature.key)) return false;
    const key = await crypto.subtle.importKey("raw", bytesOf(keys[signature.key]), "Ed25519", false, ["verify"]);
    return await crypto.subtle.verify("Ed25519", key, bytesOf(signature.ed25519), message(route, signature.key));
  } catch {
    return false;
  }
}
