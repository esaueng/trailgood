// The lock over time: when keys are asked for again, and how long old ones are good.
import assert from "node:assert/strict";
import { afterEach, test } from "node:test";
import { isOwner } from "../lock.js";
import { claims, newKey, SECRETS, token } from "../try/world.js";

const [one, two] = [newKey("one"), newKey("two")];
const real = globalThis.fetch;
afterEach(() => (globalThis.fetch = real));

let team = 0;
/** A team of its own for each test, as keys stay in memory. */
function world(keys) {
  const name = `team-${(team += 1)}.cloudflareaccess.com`;
  const state = { keys, asked: 0, fails: false };
  globalThis.fetch = async (address, { redirect }) => {
    assert.equal(address, `https://${name}/cdn-cgi/access/certs`);
    assert.equal(redirect, "manual");
    state.asked += 1;
    if (state.fails) throw new Error("no connection");
    return Response.json({ keys: state.keys });
  };
  const env = { ...SECRETS, ACCESS_TEAM: name };
  const start = 1_800_000_000;
  const is = (key, after, more = {}) => {
    const now = start + after;
    const body = claims({ iss: `https://${name}`, iat: now - 1, nbf: now - 1, exp: now + 60, ...more });
    return isOwner(new Request("https://admin.trailgood.app/", { headers: { "Cf-Access-Jwt-Assertion": token(key, body) } }), env, now);
  };
  return { state, is };
}

test("a key that is new at Access gets in after a minute at most", async () => {
  const { state, is } = world([one.jwk]);
  assert.equal(await is(one, 0), true);
  state.keys = [one.jwk, two.jwk];
  assert.equal(await is(two, 30), false);
  assert.equal(state.asked, 1);
  assert.equal(await is(two, 61), true);
  assert.equal(state.asked, 2);
});

test("keys are asked for again after an hour, and one that is gone is no good then", async () => {
  const { state, is } = world([one.jwk, two.jwk]);
  assert.equal(await is(one, 0), true);
  assert.equal(await is(one, 3599), true);
  assert.equal(state.asked, 1);
  state.keys = [two.jwk];
  assert.equal(await is(one, 3602), false);
  assert.equal(state.asked, 2);
});

test("without an answer from Access, known keys are good for a day and no longer", async () => {
  const { state, is } = world([one.jwk]);
  assert.equal(await is(one, 0), true);
  state.fails = true;
  assert.equal(await is(one, 7200), true);
  assert.equal(await is(one, 86_000), true);
  assert.equal(await is(one, 86_401), false);
});

test("the clock of Access may be a little ahead, and the end isn't stretched", async () => {
  const { is } = world([one.jwk]);
  const now = 1_800_000_000;
  assert.equal(await is(one, 0, { nbf: now + 9, iat: now + 9 }), true);
  assert.equal(await is(one, 0, { nbf: now + 11 }), false);
  assert.equal(await is(one, 0, { exp: now }), false);
});

test("keys of another kind are left alone", async () => {
  const { is } = world([{ kid: "one", kty: "oct", k: "AAAA" }, { ...two.jwk, alg: "RS512" }]);
  assert.equal(await is(one, 0), false);
  assert.equal(await is(two, 10), false);
});
