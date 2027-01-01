// The private key for the routes in the keychain of this Mac. It goes through pipes only: others can read the words of a command.
import { spawn } from "node:child_process";
import { createPublicKey, createPrivateKey, generateKeyPairSync } from "node:crypto";
import { Plain } from "../plain.js";

export const NAME = "routes-1";
const SERVICE = "TrailGood routes";
/** What `security` says when there is no such item. */
const MISSING = 44;

/** Runs the keychain tool. `input` are commands for it. */
export function security(words, input) {
  if (process.platform !== "darwin") throw new Plain("The key is in the keychain of a Mac.");
  return new Promise((done, fail) => {
    const child = spawn("/usr/bin/security", words, { stdio: ["pipe", "pipe", "ignore"] });
    let said = "";
    child.stdout.setEncoding("utf8").on("data", (text) => (said += text));
    child.once("error", () => fail(new Plain("The keychain can't be asked."))).once("close", (status) => done({ status, said }));
    child.stdin.on("error", () => {}).end(input ?? "");
  });
}

/** The private part as PKCS #8 in base64, or null when there is none. */
export async function privateKey(ask = security) {
  const { status, said } = await ask(["find-generic-password", "-s", SERVICE, "-a", NAME, "-w"]);
  if (status === MISSING) return null;
  const key = said.trim();
  if (status !== 0 || !/^[A-Za-z0-9+/=]{64}$/.test(key)) throw new Plain("The keychain doesn't give the key.");
  return key;
}

/** The public part, as the app has it. */
export const publicPart = (key) =>
  Buffer.from(createPublicKey(createPrivateKey({ key: Buffer.from(key, "base64"), format: "der", type: "pkcs8" })).export({ format: "jwk" }).x, "base64url").toString("base64");

/** Makes the key and gives its public part. Never takes the place of one that is there: all routes would lose their signature. */
export async function makeKey(ask = security) {
  if ((await privateKey(ask)) !== null) throw new Plain(`There is a key ${NAME} in the keychain already, and it stays.`);
  const key = generateKeyPairSync("ed25519").privateKey.export({ format: "der", type: "pkcs8" }).toString("base64");
  await ask(["-i"], `add-generic-password -s "${SERVICE}" -a ${NAME} -l "TrailGood: signs published routes" -w ${key}\n`);
  if ((await privateKey(ask)) !== key) throw new Plain("The keychain didn't take the key. There is none now.");
  return publicPart(key);
}
