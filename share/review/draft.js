// Writes a drawing (drawing.js) into a folder on this computer.
import { mkdir, writeFile } from "node:fs/promises";
import { Plain } from "../plain.js";
import { isNamedWell, stemOf } from "./data-rules.js";
import { inWriting } from "./drawing.js";

export { makeDraft } from "./drawing.js";

/** Writes it under the name that was typed, and never over another one. Returns the path. */
export async function saveDraft(draft, folder) {
  const start = stemOf(draft.features[0].properties.name);
  await mkdir(folder, { recursive: true });
  for (let count = 1; ; count += 1) {
    // "nature-walk-2" would look like a number of walks, and then "nature-walk-b" does it.
    const stem = count === 1 ? start : [`${start}-${count}`, `${start}-${"abcdefghijklmnopqrstuvwxyz"[count - 1]}`].find(isNamedWell);
    if (!stem || count > 26) throw new Plain("There are too many files with this name.");
    const path = `${folder}/${stem}.geojson`;
    try {
      await writeFile(path, inWriting(draft), { flag: "wx" });
      return path;
    } catch (error) {
      if (error.code !== "EEXIST") throw new Plain("The file can't be written.");
    }
  }
}
