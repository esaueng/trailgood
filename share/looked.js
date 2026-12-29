// Deletes lines from the storage once a person has looked at them: a mark takes the place of each (README.md). Never delete one
// by hand. Its name would be free again, and a line that is still on its way could come back after the hiker took it back.
//
//   node looked.js waiting/<name>.json ...
//
// The tests put `--in <folder>` before that, for a storage on this computer.
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { isMark, LOOKED_AT } from "./hike.js";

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
for (const name of names) {
  // The hiker may have taken it back since it was fetched, and then that mark stays. If they do it in the second between these
  // two, "looked at" is written over "taken back". The line is gone and its name taken all the same.
  if (!isMark(ask("get", name))) ask("put", name, LOOKED_AT);
}
