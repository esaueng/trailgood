// Signing in, and deleting the account: `pnpm test`.
import assert from "node:assert/strict";
import { createHmac, generateKeyPairSync } from "node:crypto";
import { after, before, test } from "node:test";
import { invented, world } from "./routes-world.js";

let here;
before(async () => (here = await world()));
after(() => here.close());
const signInWith = (proof) => here.ask("POST", "account/sign-in", proof);

test("signs in with a token of Apple, and stores neither it nor the ID of the person", async () => {
  const proof = here.proof("000123.person.wxyz");
  const { status, body } = await signInWith(proof);
  assert.equal(status, 200);
  assert.match(body.session, /^[0-9a-f]{64}\.[0-9a-f]{64}$/);
  assert.deepEqual(await here.standing(body.session), { format: 1, blocked: false, routes: [] });
  const all = await here.everything();
  // Nothing that could be in a hash by chance.
  for (const secret of ["person", "wxyz", proof.token, proof.nonce, body.session.split(".")[1], "trailgood"]) assert.ok(!all.includes(secret), secret);
  const name = createHmac("sha256", "5".repeat(64)).update("TrailGood account 1\n000123.person.wxyz").digest("hex");
  assert.ok((await here.files()).includes(`v1/accounts/${name}.json`));
});

test("the same person gets the same account again, and another one another", async () => {
  const [one, again, other] = [await here.signIn("same"), await here.signIn("same"), await here.signIn("other")];
  assert.equal(one.split(".")[0], again.split(".")[0]);
  assert.notEqual(one, again);
  assert.notEqual(one.split(".")[0], other.split(".")[0]);
  assert.equal((await here.ask("GET", "account", undefined, { session: one })).status, 200);
});

test("the sixth session ends the oldest", async () => {
  const sessions = [];
  for (let turn = 0; turn < 6; turn += 1) sessions.push(await here.signIn("often"));
  const status = async (session) => (await here.ask("GET", "account", undefined, { session })).status;
  assert.deepEqual([await status(sessions[0]), await status(sessions[1]), await status(sessions[5])], [401, 200, 200]);
});

test("takes a token only once, also for deleting", async () => {
  const proof = here.proof("once");
  const both = await Promise.all([signInWith(proof), signInWith(proof)]);
  assert.deepEqual(both.map(({ status }) => status).sort(), [200, 401]);
  const again = await here.ask("POST", "account/delete", { ...proof, code: here.apple.code("once") });
  assert.deepEqual([again.status, again.error], [401, "signIn"]);
});

test("refuses a token that is forged, old, for another app or for another sign-in", async () => {
  const now = Math.floor(Date.now() / 1000);
  const stranger = generateKeyPairSync("rsa", { modulusLength: 2048 }).privateKey;
  const with_ = (claims) => here.proof("x", { claims });
  const good = here.proof("x");
  const [head, , signature] = good.token.split(".");
  const other = Buffer.from(JSON.stringify({ ...JSON.parse(Buffer.from(good.token.split(".")[1], "base64url")), sub: "y" })).toString("base64url");
  const none = `${Buffer.from('{"alg":"none","kid":"one"}').toString("base64url")}.${good.token.split(".")[1]}.`;
  const publicPem = here.apple.key.publicKey.export({ format: "pem", type: "spki" });
  const hmacBody = `${Buffer.from('{"alg":"HS256","kid":"one"}').toString("base64url")}.${good.token.split(".")[1]}`;
  const bad = {
    "signed by somebody else": here.proof("x", { key: stranger }),
    "another person put in": { ...good, token: `${head}.${other}.${signature}` },
    "no signature": { ...good, token: none },
    "signed with the public key as a secret": { ...good, token: `${hmacBody}.${createHmac("sha256", publicPem).update(hmacBody).digest("base64url")}` },
    "a key that Apple doesn't have": here.proof("x", { head: { kid: "two" } }),
    "over": with_({ exp: now - 1 }),
    "no end": with_({ exp: undefined }),
    "from long ago": with_({ iat: now - 700 }),
    "from tomorrow": with_({ iat: now + 3600 }),
    "without a time": with_({ iat: undefined }),
    "for another app": with_({ aud: "com.example.other" }),
    "for several": with_({ aud: ["app.trailgood"] }),
    "from somebody else": with_({ iss: "https://appleid.example.com" }),
    "for another sign-in": { ...good, nonce: "0".repeat(64) },
    "no nonce in it": with_({ nonce: undefined }),
    "the nonce itself and not its hash": (() => {
      const proof = here.proof("x");
      return { nonce: proof.nonce, token: here.apple.token("x", proof.nonce, { claims: { nonce: proof.nonce } }) };
    })(),
    "nobody": with_({ sub: "" }),
    "not a token": { ...good, token: "a.b.c" },
    "nothing": {},
    "a number": { token: 1, nonce: 2 },
    "far too long": { ...good, token: "a".repeat(9000) },
  };
  const before = await here.files();
  for (const [what, proof] of Object.entries(bad)) {
    const { status, error } = await signInWith(proof);
    assert.deepEqual([status, error], [401, "signIn"], what);
  }
  assert.deepEqual(await here.files(), before);
  // None of that has used up the good one.
  assert.equal((await signInWith(good)).status, 200);
});

test("says not now, and not no, when Apple doesn't answer", async () => {
  const fresh = await world();
  try {
    fresh.apple.isDown = true;
    const proof = fresh.proof("patient");
    const answer = await fresh.ask("POST", "account/sign-in", proof);
    assert.deepEqual([answer.status, answer.text], [503, ""]);
    fresh.apple.isDown = false;
    assert.equal((await fresh.ask("POST", "account/sign-in", proof)).status, 200);
    assert.deepEqual(fresh.apple.said, ["/auth/keys", "/auth/keys"]);
  } finally {
    await fresh.close();
  }
});

test("without a session, or with one that isn't ours, there is nothing", async () => {
  const [mine, other] = [await here.signIn("one"), await here.signIn("two")];
  const mixed = `${mine.split(".")[0]}.${other.split(".")[1]}`;
  const unknown = `${"a".repeat(64)}.${"b".repeat(64)}`;
  for (const session of [undefined, mixed, unknown, "x", `${mine}0`, mine.toUpperCase()]) {
    for (const [method, path, body] of [["GET", "account"], ["POST", "routes", invented()], ["POST", "routes/take-back", { id: "0".repeat(32) }]]) {
      const { status, error } = await here.ask(method, path, body, { session });
      assert.deepEqual([status, error], [401, "signIn"], `${path} ${session}`);
    }
  }
});

test("deleting the account leaves nothing of it behind", async () => {
  const fresh = await world();
  try {
    const session = await fresh.signIn("leaving");
    const neighbour = await fresh.signIn("staying");
    const [waiting, published, refused, back, kept] = [1, 2, 3, 4, 5].map((number) => invented(number));
    for (const route of [waiting, published, refused, back]) assert.equal((await fresh.publish(route, session)).status, 201);
    await fresh.publish(kept, neighbour);
    await fresh.takeBack(back.id, session);
    const mark = { key: "routes-1", ed25519: `${"A".repeat(86)}==` };
    for (const { id } of [published, kept]) await fresh.storage.put(`v1/published/${id}.json`, JSON.stringify({ format: 1, ...mark }));
    await fresh.storage.put(`v1/approved/${published.id}.json`, '{"format":1,"sha256":""}');
    await fresh.storage.put(`v1/refused/${refused.id}.json`, '{"format":1,"reason":"name"}');
    // One of which the account doesn't know, as when something was cut off.
    const lost = invented(6);
    const account = session.split(".")[0];
    await fresh.storage.put(`v1/routes/${lost.id}.json`, "{}", { customMetadata: { account } });
    assert.equal((await fresh.list()).length, 2);
    await fresh.ask("POST", "routes/report", { id: published.id, reason: "name" });

    const wrong = await fresh.ask("POST", "account/delete", { ...fresh.proof("leaving", { claims: { aud: "x" } }), code: "c" });
    assert.equal(wrong.status, 401);
    const { status, body } = await fresh.ask("POST", "account/delete", { ...fresh.proof("leaving"), code: fresh.apple.code("leaving") });
    assert.deepEqual([status, body], [200, { format: 1, revoked: true }]);
    assert.deepEqual(fresh.apple.ended, ["leaving"]);

    const files = (await fresh.files()).filter((key) => !key.startsWith("v1/nonces/"));
    assert.deepEqual(files, [`v1/accounts/${neighbour.split(".")[0]}.json`, "v1/list.json", `v1/published/${kept.id}.json`, `v1/routes/${kept.id}.json`].sort());
    const all = await fresh.everything();
    for (const what of [account, ...[waiting, published, refused, back, lost].flatMap(({ id, name }) => [id, name])]) assert.ok(!all.includes(what), what);
    assert.equal((await fresh.ask("GET", "account", undefined, { session })).status, 401);
    assert.equal((await fresh.publish(invented(7), session)).status, 401);
    // The refresh token of Apple isn't anywhere.
    assert.ok(!all.includes("refresh"));
  } finally {
    await fresh.close();
  }
});

test("everything is deleted too when Apple doesn't answer, and it says so", async () => {
  const session = await here.signIn("unlucky");
  const route = invented(8);
  await here.publish(route, session);
  // With the keys of Apple in memory, only the end of the sign-in fails.
  here.apple.isDown = true;
  const { status, body } = await here.ask("POST", "account/delete", { ...here.proof("unlucky"), code: here.apple.code("unlucky") });
  here.apple.isDown = false;
  assert.deepEqual([status, body.revoked], [200, false]);
  assert.ok(!(await here.everything()).includes(route.id));
  for (const code of [undefined, "", "not one", 7]) {
    assert.equal((await here.ask("POST", "account/delete", { ...here.proof("unlucky"), code })).body.revoked, false);
  }
});

test("a blocked account stays blocked when it is deleted", async () => {
  const session = await here.signIn("trouble");
  const account = session.split(".")[0];
  await here.storage.put(`v1/blocked/${account}.json`, '{"format":1}');
  assert.equal((await here.publish(invented(9), session)).error, "blocked");
  await here.ask("POST", "account/delete", { ...here.proof("trouble"), code: here.apple.code("trouble") });
  assert.deepEqual((await here.files()).filter((key) => key.includes(account)), [`v1/blocked/${account}.json`]);
  const again = await here.signIn("trouble");
  assert.equal((await here.standing(again)).blocked, true);
  assert.equal((await here.publish(invented(9), again)).error, "blocked");
});
