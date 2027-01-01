// Looks at the hikes that wait, on this computer (../README.md, "Looking at hikes that wait").
//
//   pnpm review              opens the page
//   pnpm review --invented   the same with invented lines, and without Cloudflare
//   pnpm review --count      only says how many lines wait
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";
import { inWords } from "../plain.js";
import { Cloudflare, signIn, waiting } from "./storage.js";

const words = process.argv.slice(2);
const has = (word) => words.includes(word);
if ((has("--count") && has("--invented")) || words.some((word) => !["--invented", "--count", "--no-browser"].includes(word))) {
  console.error("Usage: pnpm review [--invented | --count]");
  process.exit(2);
}
// Whatever goes wrong in a way nobody thought of: Node would print it, and it could quote a line.
for (const event of ["uncaughtException", "unhandledRejection"]) {
  process.on(event, () => {
    console.error("Something went wrong here. Nothing is lost: what isn't finished still waits.");
    process.exit(1);
  });
}

try {
  if (has("--count")) {
    const count = (await waiting(cloudflare())).length;
    console.log(count === 1 ? "1 line waits." : `${count || "No"} lines wait.`);
  } else {
    // Only here, as these need the packages of the page.
    const [{ Maps }, { serve }, { Session }, { saveDraft }] = await Promise.all(["./maps.js", "./server.js", "./session.js", "./draft.js"].map((file) => import(file)));
    const here = (path) => fileURLToPath(new URL(path, import.meta.url));
    const maps = new Maps({ folder: here("../.maps") });
    let storage;
    if (has("--invented")) {
      console.log("Making up lines from our own trails.");
      storage = await (await import("./invented.js")).invent(maps);
    } else storage = cloudflare();
    const save = (draft) => saveDraft(draft, here(has("--invented") ? "../drafts/invented" : "../drafts"));
    const session = new Session({ storage, maps, save, invented: has("--invented") });
    const { address, close } = await serve(session);
    const isOpen = !has("--no-browser") && await open(address);
    console.log(isOpen ? "The page is open in your browser." : `Open this address, which works once: ${address}`);
    console.log("Ctrl+C ends it, and nothing of the lines stays on this computer.");
    process.once("SIGINT", async () => {
      await close();
      process.exit(0);
    });
    await session.start();
    if (session.problem) console.error(session.problem);
  }
} catch (error) {
  console.error(inWords(error));
  process.exitCode = 1;
}

function cloudflare() {
  return new Cloudflare({ token: signIn, account: process.env.CLOUDFLARE_ACCOUNT_ID });
}

/** Opens it in the browser that the person uses. The address goes in through a pipe, as others can read the words of a command. */
function open(address) {
  if (process.platform !== "darwin") return false;
  return new Promise((done) => {
    const child = spawn("/usr/bin/osascript", ["-"], { stdio: ["pipe", "ignore", "ignore"], env: { PATH: "/usr/bin:/bin" } });
    child.once("error", () => done(false)).once("close", (code) => done(code === 0));
    child.stdin.on("error", () => {}).end(`open location "${address}"\n`);
  });
}
