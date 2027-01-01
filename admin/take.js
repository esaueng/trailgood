// Takes the drawings that are ready out of the site's storage and into a checkout of trailgood-data, as files in surveys/ (README.md,
// "Taking drawings into the trail data"). It makes no commit: that is for the owner's own Git.
//
//   pnpm take ~/trailgood-data          writes the files, and writes beside each drawing that it was taken
//   pnpm take ~/trailgood-data --look   only says what it would do
import { readdir, readFile, stat } from "node:fs/promises";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { inWords, Plain } from "../share/plain.js";
import { saveDraft } from "../share/review/draft.js";
import { inWriting, makeDraft, makeSurvey } from "../share/review/drawing.js";
import { Cloudflare, signIn } from "../share/review/storage.js";
import { askedFor } from "./pages/drawn.js";
import { DRAWINGS, hashOf, isMark, recordIn, REMOVED, TAKEN, takenAs } from "./taken.js";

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

/** The file that has exactly this already, such as after a run that was cut off before it could say so. */
async function sameIn(folder, draft) {
  for (const name of await readdir(folder)) {
    if (name.endsWith(".geojson") && (await readFile(`${folder}/${name}`, "utf8")) === inWriting(draft)) return `${folder}/${name}`;
  }
  return null;
}

/**
 * @typedef {{ list(): Promise<{ key: string, size: number }[]>, get(id: string): Promise<string | null>, put(id: string, text: string): Promise<void> }} Folder
 * @param {{ drawings: Folder, taken: Folder }} storage Nothing is ever written into `drawings` (taken.js says why).
 * @param {string} checkout
 * @param {{ look?: boolean, tell?: (words: string) => void, now?: Date }} [more]
 * @returns How many were taken, or with `look` how many would be.
 */
export async function take({ drawings, taken }, checkout, { look = false, tell = () => {}, now = new Date() } = {}) {
  const folder = `${checkout}/surveys`;
  if (!(await isFolder(folder)) || !(await isFolder(`${checkout}/hikes`))) throw new Plain("That isn't a checkout of trailgood-data.");
  const ids = (await drawings.list()).filter((one) => !isMark(one)).map(({ key }) => /^drawings\/([0-9a-f]{16})\.json$/.exec(key)?.[1]).filter(Boolean);
  let count = 0;
  for (const id of ids) {
    const text = await drawings.get(id);
    if (text === null || text === REMOVED) continue;
    try {
      const beside = await taken.get(id);
      if (await takenAs(text, beside)) continue;
      const one = checked(text);
      const { name } = one.draft.features[0].properties;
      if (look) tell(`${name} is ready.`);
      else {
        const path = (await sameIn(folder, one.draft)) ?? (await saveDraft(one.draft, folder));
        const file = path.slice(checkout.length + 1);
        tell(`${name}: ${file}`);
        const old = recordIn(beside)?.file;
        if (old && old !== file) tell(`${name} was changed on the site after it was taken as ${old}. Delete that file, unless it is in use.`);
        await taken.put(id, JSON.stringify({ format: 1, sha256: await hashOf(text), file, taken: now.toISOString() }));
        // Whatever was saved on the site meanwhile is there and still ready. This only says so at once.
        const after = await drawings.get(id);
        if (after === null || after === REMOVED) throw new Plain(`${name} was just removed on the site. Delete ${file}.`);
        if (after !== text) throw new Plain(`${name} was just changed on the site. Delete ${file} and run this again.`);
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
    const at = (folder) => new Cloudflare({ token: () => signIn(new URL(".", import.meta.url)), account: process.env.CLOUDFLARE_ACCOUNT_ID, bucket: "trailgood-admin", folder });
    const count = await take({ drawings: at(DRAWINGS), taken: at(TAKEN) }, resolve(checkout), { look, tell: console.log });
    if (!count) console.log("No drawing is ready.");
    else if (!look) console.log("Look at the files, then commit them on a new branch of trailgood-data and open a pull request.");
  } catch (error) {
    console.error(inWords(error));
    process.exitCode = 1;
  }
}
