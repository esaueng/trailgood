// Takes the drawings that are ready out of the site's storage and into a checkout of trailgood-data, as files in surveys/ (README.md,
// "Taking drawings into the trail data"). It makes no commit: that is for the owner's own Git.
//
//   pnpm take ~/trailgood-data          writes the files, and marks the drawings as taken
//   pnpm take ~/trailgood-data --look   only says what it would do
import { readdir, readFile, stat } from "node:fs/promises";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { inWords, Plain } from "../share/plain.js";
import { saveDraft } from "../share/review/draft.js";
import { inWriting, makeDraft, makeSurvey } from "../share/review/drawing.js";
import { Cloudflare, signIn } from "../share/review/storage.js";
import { FOLDER } from "./drawings.js";
import { askedFor } from "./pages/drawn.js";

const isFolder = (path) => stat(path).then((one) => one.isDirectory(), () => false);

/** The drawing made anew with the same rules, so that nothing else can get into a file. Throws when it isn't the same. */
function checked(text) {
  const wrong = new Plain("A drawing can't be read. Nothing was done with it.");
  let one;
  let draft;
  try {
    one = JSON.parse(text);
    const { kind, drawn, several } = askedFor(one.draft);
    const rules = { hikes: { has: (id) => typeof id === "string" }, several, year: Number(one.draft.dated) };
    draft = kind === "hikers" ? makeDraft(drawn, rules) : makeSurvey(drawn);
  } catch {
    throw wrong;
  }
  if (one.format !== 1 || inWriting(draft) !== inWriting(one.draft)) throw wrong;
  return { ...one, draft };
}

/** The file that has exactly this already, such as after a run that was cut off before the mark. */
async function sameIn(folder, draft) {
  for (const name of await readdir(folder)) {
    if (name.endsWith(".geojson") && (await readFile(`${folder}/${name}`, "utf8")) === inWriting(draft)) return `${folder}/${name}`;
  }
  return null;
}

/**
 * @param {{ list(): Promise<{ key: string }[]>, get(id: string): Promise<string | null>, put(id: string, text: string): Promise<void> }} storage
 * @param {string} checkout
 * @param {{ look?: boolean, tell?: (words: string) => void, now?: Date }} [more]
 * @returns How many were taken, or with `look` how many would be.
 */
export async function take(storage, checkout, { look = false, tell = () => {}, now = new Date() } = {}) {
  const folder = `${checkout}/surveys`;
  if (!(await isFolder(folder)) || !(await isFolder(`${checkout}/hikes`))) throw new Plain("That isn't a checkout of trailgood-data.");
  const ids = (await storage.list()).map(({ key }) => /^drawings\/([0-9a-f]{16})\.json$/.exec(key)?.[1]).filter(Boolean);
  let count = 0;
  for (const id of ids) {
    const text = await storage.get(id);
    if (text === null) continue;
    try {
      const one = checked(text);
      if (one.state !== "ready") continue;
      const { name } = one.draft.features[0].properties;
      if (look) tell(`${name} is ready.`);
      else {
        const path = (await sameIn(folder, one.draft)) ?? (await saveDraft(one.draft, folder));
        const file = path.slice(checkout.length + 1);
        tell(`${name}: ${file}`);
        // It may have been changed on the site in this moment. Then the next run takes it again.
        if ((await storage.get(id)) !== text) throw new Plain(`${name} was just changed on the site. Delete ${file} and run this again.`);
        await storage.put(id, JSON.stringify({ ...one, state: "taken", taken: now.toISOString(), file }));
      }
      count += 1;
    } catch (error) {
      tell(inWords(error));
    }
  }
  return count;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const words = process.argv.slice(2).filter((word) => word !== "--");
  const look = words.includes("--look");
  const [checkout, ...more] = words.filter((word) => word !== "--look");
  if (!checkout || more.length || checkout.startsWith("-")) {
    console.error("Usage: pnpm take <checkout of trailgood-data> [--look]");
    process.exit(2);
  }
  try {
    const storage = new Cloudflare({ token: () => signIn(new URL(".", import.meta.url)), account: process.env.CLOUDFLARE_ACCOUNT_ID, bucket: "trailgood-admin", folder: FOLDER });
    const count = await take(storage, resolve(checkout), { look, tell: console.log });
    if (!count) console.log("No drawing is ready.");
    else if (!look) console.log("Look at the files, then commit them on a new branch of trailgood-data and open a pull request.");
  } catch (error) {
    console.error(inWords(error));
    process.exitCode = 1;
  }
}
