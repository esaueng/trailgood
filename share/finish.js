// Puts the mark in place of a line that a person is done with. looked.js and the review page (review/) both do it with this.
//
// Never delete a line: its name would be free again, and a line that is still on its way could come back after the hiker took
// it back (README.md).
import { isMark, LOOKED_AT, rebuild } from "./hike.js";
import { Plain, Unsure } from "./plain.js";

export const NAME = /^[0-9a-f]{64}$/;
const UNKNOWN = "Cloudflare didn't say whether the mark is there.";

/**
 * @param {string} name The name of a line, without folder and ending.
 * @param {string} seen The text that was looked at. Nothing else is ever replaced.
 * @param {{ get(name: string): Promise<string | null>, put(name: string, text: string): Promise<void> }} storage
 * @param {boolean} [isUnsure] Whether nobody knows since an earlier try if it is finished. Then only an answer about what is there changes that.
 * @returns {Promise<"finished" | "marked" | "gone">} "marked" had a mark already, and "gone" has nothing any more, such as after a year.
 *   Throws when the line is still there, and `Unsure` when nobody knows.
 */
export async function finish(name, seen, storage, isUnsure = false) {
  if (!NAME.test(name)) throw new Plain("That isn't the name of a line.");
  // The hiker may have taken it back since it was fetched, and then that mark stays. If they do it in the second between this
  // and the next step, "looked at" is written over "taken back". The line is gone and its name taken all the same.
  let there;
  try {
    there = await storage.get(name);
  } catch (error) {
    throw isUnsure ? new Unsure(UNKNOWN) : error;
  }
  if (there === null) return "gone";
  if (isMark(there)) return "marked";
  if (there !== seen) throw new Plain("What is there now isn't what was looked at, so it was left alone.");
  // What the service has not written is not ours to replace.
  if (!isLine(there)) throw new Plain("What is there isn't a line, so it was left alone.");
  let problem = new Plain("Cloudflare took the mark, but it isn't there.");
  try {
    await storage.put(name, LOOKED_AT);
  } catch (error) {
    // The mark can be there all the same, when only the answer was lost.
    problem = error;
  }
  let now;
  try {
    now = await storage.get(name);
  } catch {
    throw new Unsure(UNKNOWN);
  }
  // Either mark will do, as the hiker may have taken it back since.
  if (now !== null && isMark(now)) return "finished";
  throw problem;
}

/** Whether it is a line as the service stores it. Says nothing about why not, as that could quote the line. */
export function isLine(text) {
  try {
    rebuild(text);
    return true;
  } catch {
    return false;
  }
}
