// How careful the check is comes from a secret. Here only what counts as one, with invented numbers: `pnpm test`.
import assert from "node:assert/strict";
import { test } from "node:test";
import { QUESTIONS_AND_TRAIL } from "../photos/form.js";
import { limitsIn, LOOSEST } from "../photos/limits.js";
import { limitsHere } from "../photos/measure.js";
import { asSecret } from "./workers-ai.js";

const changed = (name, limit) => asSecret({ ...LOOSEST, [name]: { ...LOOSEST[name], ...limit } });

test("reads a limit for each question", () => {
  assert.deepEqual(Object.keys(LOOSEST).sort(), Object.keys(QUESTIONS_AND_TRAIL).sort());
  assert.deepEqual(limitsIn(asSecret(LOOSEST)), LOOSEST);
  assert.deepEqual(limitsIn(`\n ${asSecret(LOOSEST).replaceAll(", ", ",\n")}\n`), LOOSEST);
  for (const name of Object.keys(LOOSEST)) assert.deepEqual(limitsIn(changed(name, name === "trail" ? { yes: 0.9 } : { no: 0.01, yes: 0.0201 }))[name], name === "trail" ? { no: 0.1, yes: 0.9 } : { no: 0.01, yes: 0.0201 });
});

test("takes none that is looser than they once were, so that no setting makes the check less careful", () => {
  for (const [name, most] of Object.entries(LOOSEST)) {
    const loose = name === "trail" ? [{ yes: most.yes - 0.01 }] : [{ no: most.no + 0.01 }, { yes: most.yes + 0.01 }];
    for (const limit of [...loose, { no: most.yes }, { no: 0 }]) assert.equal(limitsIn(changed(name, limit)), null, `${name} ${JSON.stringify(limit)}`);
  }
});

test("takes nothing that isn't whole", () => {
  const whole = asSecret(LOOSEST);
  const [first, ...rest] = whole.split(", ");
  for (const text of [
    undefined, null, "", 1, {}, "{}", JSON.stringify(LOOSEST), rest.join(", "), `${whole},`, `${whole}, ${first}`, `${whole}, constructor 0.01 0.02`, `${whole}, other 0.01 0.02`,
    whole.replace("0.05", "0,05"), whole.replace("0.05", "-0.05"), whole.replace("0.05", "1e-2"), whole.replace("0.05", "NaN"), whole.replace("0.05 ", ""), whole.replace("sexual", "Sexual"),
  ]) assert.equal(limitsIn(text), null, `${text}`);
});

test("measuring takes them from the keychain, and doesn't say them when they are wrong", async () => {
  const keychain = (status, said) => async (words) => {
    assert.deepEqual(words, ["find-generic-password", "-s", "TrailGood photo limits", "-a", "limits", "-w"]);
    return { status, said };
  };
  assert.deepEqual(await limitsHere(keychain(0, `${asSecret(LOOSEST)}\n`)), LOOSEST);
  for (const [status, said] of [[44, ""], [0, ""], [0, changed("child", { yes: 0.9 })], [1, asSecret(LOOSEST)]]) {
    await assert.rejects(limitsHere(keychain(status, said)), ({ message }) => !/\d/.test(message) && /keychain/.test(message));
  }
});
