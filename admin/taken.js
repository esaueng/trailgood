// When a drawing counts as taken into the trail data, and when as removed. The Worker and `pnpm take` both go by this.
//
//   drawings/<id>.json   { format: 1, saved, draft }, or the mark below. Only the site writes it.
//   taken/<id>.json      { format: 1, sha256, file, taken }. Only `pnpm take` writes it.
//
// Cloudflare's API for the command can't write a thing only if nobody changed it meanwhile. So the command never writes a drawing. What it
// writes beside it holds only for exactly the text that it took: a drawing that was saved after that isn't taken, whoever was first.

export const DRAWINGS = "drawings/";
export const TAKEN = "taken/";

/**
 * Takes the place of a drawing that was removed, as the storage can't delete a thing only if it is still the one that was seen.
 * It has nothing of the drawing, is never changed again, and stays: a thousand of them are 30 KB.
 */
export const REMOVED = '{"format":1,"removed":true}';
/** By its size, so that it needn't be read. The shortest drawing has many times more. */
export const isMark = ({ size }) => size <= REMOVED.length;

export async function hashOf(text) {
  const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)));
  return Array.from(hash, (byte) => byte.toString(16).padStart(2, "0")).join("");
}

/** What is written beside a drawing, or null. One that can't be read counts as none: then the drawing is taken again, and nothing is lost. */
export function recordIn(text) {
  try {
    const { format, sha256, file, taken } = JSON.parse(text);
    return format === 1 && [sha256, file, taken].every((one) => typeof one === "string") ? { sha256, file, taken } : null;
  } catch {
    return null;
  }
}

/** The same, only if it is about exactly this text of the drawing. */
export async function takenAs(text, beside) {
  const record = recordIn(beside);
  return record?.sha256 === (await hashOf(text)) ? record : null;
}
