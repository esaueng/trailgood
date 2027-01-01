// Makes the key that signs published routes (../README.md, "The key for the signatures"): pnpm routes:key
import { inWords } from "../plain.js";
import { makeKey, NAME } from "./keychain.js";

try {
  const key = await makeKey();
  console.log(`The private part is in the keychain of this Mac, as "TrailGood routes". Make a backup of it.\n
For routes/keys.js:          "${NAME}": "${key}"
For LibraryInApp.swift:      SigningKey(id: "${NAME}", base64: "${key}")`);
} catch (error) {
  console.error(inWords(error));
  process.exitCode = 1;
}
