// Puts the mark in place of a line that a person is done with. looked.js and the review page (review/) both do it with this.
//
// Never delete a line: its name would be free again, and a line that is still on its way could come back after the hiker took
// it back (README.md).
import { isMark, LOOKED_AT, rebuild } from "./hike.js";
import { Plain } from "./plain.js";

export const NAME = /^[0-9a-f]{64}$/;

/**
 * @param {string} name The name of a line, without folder and ending.
 * @param {{ get(name: string): Promise<string | null>, put(name: string, text: string): Promise<void> }} storage
 * @returns {Promise<"finished" | "marked" | "gone">} "marked" had a mark already, and "gone" has nothing any more, such as after a year.
 */
export async function finish(name, storage) {
  if (!NAME.test(name)) throw new Plain("That isn't the name of a line.");
  // The hiker may have taken it back since it was fetched, and then that mark stays. If they do it in the second between this
  // and the next step, "looked at" is written over "taken back". The line is gone and its name taken all the same.
  const there = await storage.get(name);
  if (there === null) return "gone";
  if (isMark(there)) return "marked";
  // What the service has not written is not ours to replace.
  if (!isLine(there)) throw new Plain("What is there isn't a line, so it was left alone.");
  await storage.put(name, LOOKED_AT);
  // Either mark will do, as the hiker may have taken it back since.
  if (!isMark((await storage.get(name)) ?? "")) throw new Plain("Cloudflare took the mark, but it isn't there.");
  return "finished";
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
