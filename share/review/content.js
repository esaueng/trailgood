// What the signed index of the app's files says. Checking the signature is for those who read it: maps.js on this computer, and the
// admin site (../../admin) in the browser.
import { Plain } from "../plain.js";

/** The same as in LibraryInApp.swift. */
export const KEYS = { "app-1": "pCXJISPteWHR2C21UO6kPI6c4T+IDZKquT/spApDmTI=" };
/** Bytes. */
const LARGEST = 1 << 30;

export const damaged = () => new Plain("The list of maps can't be read.");
export const isFile = (file) =>
  typeof file?.name === "string" && /^[A-Za-z0-9][A-Za-z0-9._-]{0,150}$/.test(file.name) && !file.name.includes("..") && /^[0-9a-f]{64}$/.test(file.sha256) &&
  Number.isInteger(file.bytes) && file.bytes > 0 && file.bytes <= LARGEST;

/** What an index says, from the text that one of our keys has signed. Check that first. */
export function contentOf(payload) {
  let index;
  try {
    index = JSON.parse(payload);
  } catch {
    throw damaged();
  }
  if (index.format !== 1) throw new Plain("The list of maps has a newer format than this page knows.");
  const good = Number.isInteger(index.edition) && isFile(index.attribution) && Array.isArray(index.regions) && index.regions.length > 0 &&
    index.regions.every(({ id, name, bbox, trails, basemap }) =>
      /^[a-z0-9-]{1,60}$/.test(id) && typeof name === "string" && isFile(trails) && isFile(basemap) &&
      Array.isArray(bbox) && bbox.length === 4 && bbox.every(Number.isFinite));
  if (!good) throw damaged();
  return index;
}
