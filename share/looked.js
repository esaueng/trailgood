// Deletes lines from the storage once a person has looked at them: a mark takes the place of each (finish.js). The review page
// does the same (README.md). Never delete one by hand.
//
//   node looked.js waiting/<name>.json ...
//
// The files are what was looked at. A line that is no longer exactly that is left alone.
//
// The tests put `--in <folder>` before that, for a storage on this computer.
import { spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { finish } from "./finish.js";
import { inWords, Plain, Unsure } from "./plain.js";

const files = process.argv.slice(2);
const where = files[0] === "--in" ? ["--local", "--persist-to", files.splice(0, 2)[1]] : ["--remote"];
const usage = () => {
  console.error("Usage: node looked.js waiting/<name>.json ...");
  process.exit(2);
};
const seen = files.map((file) => {
  const name = /(?:^|\/)([0-9a-f]{64})\.json$/.exec(file)?.[1] ?? usage();
  try {
    return [name, readFileSync(file, "utf8")];
  } catch {
    return usage();
  }
});
if (!seen.length) usage();
const wrangler = fileURLToPath(new URL("node_modules/wrangler/bin/wrangler.js", import.meta.url));
const ask = (what, name, input) => {
  const words = [wrangler, "r2", "object", what, `trailgood-shared-hikes/v1/${name}.json`, "--pipe", ...where];
  const { status, stdout } = spawnSync(process.execPath, words, { input, encoding: "utf8", stdio: ["pipe", "pipe", "inherit"] });
  if (status !== 0) throw new Plain("wrangler couldn't do it.");
  return stdout;
};
const storage = { get: async (name) => ask("get", name), put: async (name, text) => void ask("put", name, text) };
for (const [name, text] of seen) {
  try {
    await finish(name, text, storage);
  } catch (error) {
    // The ones before it are done. Doing them again does no harm.
    const still = error instanceof Unsure ? "Nobody knows if this line is finished, and the ones after it are still there" : "This line and the ones after it are still there";
    console.error(`${inWords(error)} ${still}. Run it again.`);
    process.exit(1);
  }
}
