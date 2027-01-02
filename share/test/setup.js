// What wrangler.jsonc sets up, as it is and as it will be with photos.
import { readFileSync } from "node:fs";

export const WRITTEN = readFileSync(new URL("../wrangler.jsonc", import.meta.url), "utf8");
export const setupOf = (text) => JSON.parse(text.replaceAll(/^\s*\/\/.*$/gm, ""));
/** What the README says to do before photos: take the "// PHOTOS: " off each line that has it, and choose a word for the switch. */
export const withPhotos = (word = "on", text = WRITTEN) => text.replaceAll(/^(\s*)\/\/ PHOTOS: /gm, "$1").replace('"PHOTOS": "off"', `"PHOTOS": "${word}"`);
