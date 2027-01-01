// Looks at the routes that hikers offer, in a terminal (../README.md, "On the command line").
//
//   pnpm routes              what was reported and what waits, and then signs what is approved
//   pnpm routes sign         only signs
//   pnpm routes --invented   the same with invented routes, and without Cloudflare
import { createInterface } from "node:readline";
import { fileURLToPath } from "node:url";
import { inWords } from "../plain.js";
import { Trails } from "./compare.js";

const words = process.argv.slice(2);
const has = (word) => words.includes(word);
if (words.some((word) => !["sign", "--invented"].includes(word))) {
  console.error("Usage: pnpm routes [sign] [--invented]");
  process.exit(2);
}
// Whatever goes wrong in a way nobody thought of: Node would print it, and it could quote the key.
for (const event of ["uncaughtException", "unhandledRejection"]) {
  process.on(event, () => {
    console.error("Something went wrong here. What isn't decided still waits.");
    process.exit(1);
  });
}

const lines = createInterface({ input: process.stdin });
const typed = lines[Symbol.asyncIterator]();
const ask = async (question) => {
  process.stdout.write(question);
  const { value, done } = await typed.next();
  if (done) {
    console.log("\nEnded. What isn't decided still waits.");
    process.exit(0);
  }
  return value;
};

try {
  const [{ Maps }, { talk }] = await Promise.all([import("../review/maps.js"), import("./talk.js")]);
  const maps = new Maps({ folder: fileURLToPath(new URL("../.maps", import.meta.url)) });
  await maps.open();
  if (maps.offline) console.log("No connection to our own server: these are the trails and closures from last time.");
  const features = await maps.features();
  const trails = new Trails(features, await maps.closures());
  let setup;
  if (has("--invented")) setup = await (await import("./invented.js")).invent(features, trails);
  else {
    const [{ RestStorage }, { NAME, privateKey }, { signIn }] = await Promise.all([import("./rest.js"), import("./keychain.js"), import("../review/storage.js")]);
    const key = process.platform === "darwin" ? await privateKey() : null;
    setup = { storage: new RestStorage({ token: signIn, account: process.env.CLOUDFLARE_ACCOUNT_ID }), signer: key && { key: NAME, privateKey: key } };
  }
  await talk({ ...setup, trails, isOnlySigning: has("sign"), tell: console.log, ask });
} catch (error) {
  console.error(inWords(error));
  process.exitCode = 1;
}
lines.close();
