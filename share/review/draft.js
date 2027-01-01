// Writes a drawing (drawing.js) into a folder on this computer.
import { mkdir, writeFile } from "node:fs/promises";
import { Plain } from "../plain.js";
import { inWriting } from "./drawing.js";

export { makeDraft } from "./drawing.js";

/** Writes it under the name that was typed, and never over another one. Returns the path. */
export async function saveDraft(draft, folder) {
  const { name } = draft.features[0].properties;
  const plain = name.normalize("NFKD").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 60) || "trail";
  // trailgood-data takes no name that begins with a number.
  const start = /^[a-z]/.test(plain) ? plain : `trail-${plain}`;
  await mkdir(folder, { recursive: true });
  for (let count = 1; ; count += 1) {
    const path = `${folder}/${start}${count > 1 ? `-${count}` : ""}.geojson`;
    try {
      await writeFile(path, inWriting(draft), { flag: "wx" });
      return path;
    } catch (error) {
      if (error.code !== "EEXIST") throw new Plain("The file can't be written.");
    }
  }
}
