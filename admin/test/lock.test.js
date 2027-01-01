// Who gets in: the Worker as it is deployed, with files and all, and every token that must not open it.
import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import { after, before, test } from "node:test";
import { claims, newKey, ORIGIN, SECRETS, start, token } from "../try/world.js";

const good = newKey("one");
const other = newKey("one");
const later = newKey("later");

/** What Access says its keys are, and how often it was asked. */
let keys = [good.jwk];
let asked = [];
let isDown = false;
const access = (request) => {
  asked.push(request.url);
  const isKeys = request.url === `https://${SECRETS.ACCESS_TEAM}/cdn-cgi/access/certs`;
  return isKeys && !isDown ? Response.json({ keys, public_cert: {}, public_certs: [] }) : new Response("no", { status: 503 });
};

const said = [];
let site;
before(async () => {
  site = await start({ outside: access, said });
});
after(() => site.dispose());

const ask = (path, jwt, { on = site, headers = {}, ...more } = {}) =>
  on.dispatchFetch(ORIGIN + path, { redirect: "manual", ...more, headers: { ...(jwt && { "Cf-Access-Jwt-Assertion": jwt }), ...headers } });

const now = () => Math.floor(Date.now() / 1000);
/** A file, a picture, a page, something that isn't there, and what the pages ask. */
const PATHS = ["/", "/trails", "/look.css", "/today.js", "/logo.svg", "/robots.txt", "/fonts/OFL.txt", "/index.html", "/nothing", "/api/lines", "/cdn-cgi/whatever"];

/** 403 without a word. */
async function isShut(answer, why) {
  assert.equal(answer.status, 403, why);
  assert.equal(await answer.text(), "", why);
  assert.equal(answer.headers.get("Cache-Control"), "no-store", why);
  assert.equal(answer.headers.get("ETag"), null, why);
  assert.match(answer.headers.get("Content-Security-Policy"), /default-src 'none'/, why);
}

test("the owner gets in, and the key is asked for once", async () => {
  asked = [];
  for (const path of ["/", "/trails", "/look.css", "/robots.txt"]) assert.equal((await (await ask(path, token(good))).arrayBuffer()).byteLength > 0, true, path);
  assert.equal((await ask("/", token(good))).status, 200);
  assert.equal((await ask("/", token(good, claims({ aud: SECRETS.ACCESS_AUDIENCE })))).status, 200);
  assert.equal((await ask("/", token(good, claims({ email: "Owner@Example.com" })))).status, 200);
  assert.equal(asked.length, 1);
});

test("without a token nothing opens, files included", async () => {
  for (const path of PATHS) for (const method of ["GET", "HEAD", "POST", "PUT", "OPTIONS"]) await isShut(await ask(path, null, { method }), `${method} ${path}`);
});

test("a cookie or another header is no token", async () => {
  const jwt = token(good);
  await isShut(await ask("/", null, { headers: { Cookie: `CF_Authorization=${jwt}`, Authorization: `Bearer ${jwt}`, "Cf-Access-Authenticated-User-Email": SECRETS.OWNER_EMAIL } }));
});

test("wrong tokens open nothing, not even a file", async () => {
  const [head, body, signature] = token(good).split(".");
  const written = (what) => Buffer.from(JSON.stringify(what)).toString("base64url");
  const pem = good.publicKey.export({ type: "spki", format: "pem" });
  const hs256 = (secret) => {
    const text = `${written({ alg: "HS256", kid: good.kid, typ: "JWT" })}.${body}`;
    return `${text}.${createHmac("sha256", secret).update(text).digest("base64url")}`;
  };
  const without = (name) => {
    const all = claims();
    delete all[name];
    return token(good, all);
  };
  const wrong = {
    "signed with another key": token(other),
    "alg none, unsigned": `${written({ alg: "none", kid: good.kid })}.${body}.`,
    "alg none, with the signature": `${written({ alg: "none", kid: good.kid })}.${body}.${signature}`,
    "alg None": `${written({ alg: "None", kid: good.kid })}.${body}.${signature}`,
    "HS256 with the public key as PEM": hs256(pem),
    "HS256 with the public key as JWK": hs256(JSON.stringify(good.jwk)),
    "HS256 with the modulus": hs256(Buffer.from(good.jwk.n, "base64url")),
    "RS512": (() => {
      const text = `${written({ alg: "RS512", kid: good.kid })}.${body}`;
      return `${text}.${good.sign(text, "RSA-SHA512")}`;
    })(),
    "signed well, but says another way": token(good, claims(), { alg: "RS512" }),
    "signed well, but says no way": token(good, claims(), { alg: undefined }),
    "another audience": token(good, claims({ aud: ["b2".repeat(32)] })),
    "no audience": without("aud"),
    "a part of the audience": token(good, claims({ aud: SECRETS.ACCESS_AUDIENCE.slice(0, 32) })),
    "another issuer": token(good, claims({ iss: "https://other.cloudflareaccess.com" })),
    "no issuer": without("iss"),
    "over": token(good, claims({ exp: now() - 1 })),
    "no end": without("exp"),
    "an end in words": token(good, claims({ exp: "9999999999" })),
    "not yet": token(good, claims({ nbf: now() + 120 })),
    "no beginning": without("nbf"),
    "no time when it was made": without("iat"),
    "a beginning in words": token(good, claims({ nbf: String(now() - 5) })),
    "nothing as a beginning": token(good, claims({ nbf: null })),
    "a time in words when it was made": token(good, claims({ iat: "1" })),
    "made in the future": token(good, claims({ iat: now() + 120 })),
    "another person": token(good, claims({ email: "other@example.com" })),
    "no person": without("email"),
    "several persons": token(good, claims({ email: [SECRETS.OWNER_EMAIL] })),
    "an address that only begins like it": token(good, claims({ email: `${SECRETS.OWNER_EMAIL}.evil.example` })),
    "no key named": token(good, claims(), { kid: undefined }),
    "a critical field": token(good, claims(), { crit: ["exp"] }),
    "a key of its own": token(other, claims(), { kid: undefined, jwk: other.jwk }),
    "another body": `${head}.${written(claims({ exp: now() + 9999 }))}.${signature}`,
    "no signature": `${head}.${body}.`,
    "two parts": `${head}.${body}`,
    "four parts": `${head}.${body}.${signature}.${signature}`,
    "nonsense": "a.b.c",
    "far too long": `${head}.${"A".repeat(20_000)}.${signature}`,
  };
  for (const [why, jwt] of Object.entries(wrong)) for (const path of ["/", "/look.css", "/api/lines"]) await isShut(await ask(path, jwt), why);
});

test("with a setting missing or wrong, nobody gets in", async () => {
  const wrong = [
    {},
    ...Object.keys(SECRETS).map((name) => Object.fromEntries(Object.entries(SECRETS).filter(([one]) => one !== name))),
    ...Object.keys(SECRETS).map((name) => ({ ...SECRETS, [name]: "" })),
    { ...SECRETS, ACCESS_TEAM: "evil.example" },
    { ...SECRETS, ACCESS_TEAM: "evil.example/.cloudflareaccess.com" },
    { ...SECRETS, ACCESS_AUDIENCE: "*" },
  ];
  // Here every address has keys, so that only the setting itself can be what shuts it.
  const everywhere = () => Response.json({ keys: [good.jwk] });
  for (const secrets of wrong) {
    const shut = await start({ outside: everywhere, secrets, said });
    try {
      const body = claims({ iss: `https://${secrets.ACCESS_TEAM}`, aud: [secrets.ACCESS_AUDIENCE], email: secrets.OWNER_EMAIL });
      for (const path of ["/", "/look.css"]) await isShut(await ask(path, token(good, body), { on: shut }), JSON.stringify(Object.keys(secrets)));
      await isShut(await ask("/", token(good), { on: shut }));
    } finally {
      await shut.dispose();
    }
  }
});

test("a new key is asked for, but a wrong one can't make us ask all the time", async () => {
  const fresh = await start({ outside: access, said });
  try {
    asked = [];
    assert.equal((await ask("/", token(good), { on: fresh })).status, 200);
    for (let turn = 0; turn < 20; turn += 1) await isShut(await ask("/", token(later), { on: fresh }));
    // Not asked again right after the first time, so the next key has to wait for its minute.
    assert.equal(asked.length, 1);
    assert.equal((await ask("/", token(good), { on: fresh })).status, 200);
  } finally {
    await fresh.dispose();
  }
});

test("requests that come at once all get in, and wrong ones at once ask only a few times", async () => {
  const fresh = await start({ outside: access, said });
  try {
    asked = [];
    const all = await Promise.all(Array.from({ length: 12 }, () => ask("/look.css", token(good), { on: fresh })));
    assert.deepEqual(all.map(({ status }) => status), Array(12).fill(200));
  } finally {
    await fresh.dispose();
  }
  const flooded = await start({ outside: access, said });
  try {
    asked = [];
    await Promise.all(Array.from({ length: 100 }, () => ask("/", token(later), { on: flooded })));
    assert.ok(asked.length <= 20, `asked ${asked.length} times`);
  } finally {
    await flooded.dispose();
  }
});

test("when Access has no keys for us, nobody gets in", async () => {
  isDown = true;
  const alone = await start({ outside: access, said });
  try {
    for (const path of ["/", "/look.css"]) await isShut(await ask(path, token(good), { on: alone }));
  } finally {
    isDown = false;
    await alone.dispose();
  }
});

test("only under its own address, and only encrypted", async () => {
  for (const origin of ["https://trailgood-admin.example.workers.dev", "http://admin.trailgood.app", "https://admin.trailgood.app:8443"]) {
    await isShut(await site.dispatchFetch(`${origin}/`, { headers: { "Cf-Access-Jwt-Assertion": token(good) } }), origin);
  }
});

test("nothing was written down", () => assert.deepEqual(said, []));
