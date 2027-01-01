// The public files of the app, as the page gets them through the Worker (../files.js). Nothing from there is used before it is checked:
// an index by our signature, and the files that it names by their hash.
import { contentOf, damaged, KEYS } from "../../share/review/content.js";
import { Plain } from "../../share/plain.js";
import { ask } from "./ask.js";

const bytesOf = (text) => Uint8Array.from(atob(text), (letter) => letter.charCodeAt(0));

/** What is in a signed index, once one of `keys` has signed for all of it. */
export async function opened(signed, keys = KEYS) {
  try {
    const { payload, signatures } = JSON.parse(signed);
    const bytes = bytesOf(payload);
    for (const { key, ed25519 } of signatures) {
      if (!Object.hasOwn(keys, key)) continue;
      const known = await crypto.subtle.importKey("raw", bytesOf(keys[key]), { name: "Ed25519" }, false, ["verify"]);
      if (await crypto.subtle.verify({ name: "Ed25519" }, known, bytesOf(ed25519), bytes)) return new TextDecoder().decode(bytes);
    }
  } catch {
    throw damaged();
  }
  throw new Plain("The list isn't signed by TrailGood, so nothing of it is used.");
}

/** "index" or "index-source". The second is where the first is copied from. */
export const openIndex = async (which = "index", keys = KEYS) => contentOf(await opened(await (await ask(`/api/files/${which}`)).text(), keys));

/** "weather" or "weather-source". */
export async function openWeather(which = "weather") {
  const index = JSON.parse(await opened(await (await ask(`/api/files/${which}`)).text()));
  if (index.kind !== "weather" || !Number.isInteger(index.edition)) throw new Plain("The list of the weather can't be read.");
  return index;
}

const hex = (buffer) => Array.from(new Uint8Array(buffer), (byte) => byte.toString(16).padStart(2, "0")).join("");

/** The bytes of a file that the index names. */
export async function whole({ name, bytes, sha256 }) {
  const data = await (await ask("/api/files/whole", { name })).arrayBuffer();
  if (data.byteLength !== bytes || hex(await crypto.subtle.digest("SHA-256", data)) !== sha256) throw new Plain("A file came damaged, so it isn't used.");
  return data;
}

export const unpacked = async (data) => new Uint8Array(await new Response(new Blob([data]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer());

export const json = async (file) => JSON.parse(new TextDecoder().decode(await unpacked(await whole(file))));
