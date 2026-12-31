// Deletes lines from the storage once a person has looked at them: a mark takes the place of each (finish.js). The review page
// does the same (README.md). Never delete one by hand.
//
//   node looked.js waiting/<name>.json ...
//
// The tests put `--in <folder>` before that, for a storage on this computer.
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { finish } from "./finish.js";
import { inWords } from "./plain.js";

const files = process.argv.slice(2);
const where = files[0] === "--in" ? ["--local", "--persist-to", files.splice(0, 2)[1]] : ["--remote"];
const names = files.map((file) => /(?:^|\/)([0-9a-f]{64})\.json$/.exec(file)?.[1]);
if (!names.length || names.includes(undefined)) {
  console.error("Usage: node looked.js waiting/<name>.json ...");
  process.exit(2);
}
const wrangler = fileURLToPath(new URL("node_modules/wrangler/bin/wrangler.js", import.meta.url));
const ask = (what, name, input) => {
  const words = [wrangler, "r2", "object", what, `trailgood-shared-hikes/v1/${name}.json`, "--pipe", ...where];
  const { status, stdout } = spawnSync(process.execPath, words, { input, encoding: "utf8", stdio: ["pipe", "pipe", "inherit"] });
  // The ones before it are done. Doing them again does no harm.
  if (status !== 0) process.exit(1);
  return stdout;
};
const storage = { get: async (name) => ask("get", name), put: async (name, text) => void ask("put", name, text) };
for (const name of names) {
  try {
    await finish(name, storage);
  } catch (error) {
    console.error(`${inWords(error)} This line and the ones after it are still there.`);
    process.exit(1);
  }
}
