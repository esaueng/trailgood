// What is asked of Cloudflare and Apple, and that nothing about a person comes back.
import assert from "node:assert/strict";
import { generateKeyPairSync, verify } from "node:crypto";
import { after, test } from "node:test";
import { about } from "../app.js";
import { kindOf, nameOf } from "../devices.js";
import { numbers } from "../servers.js";

const real = globalThis.fetch;
after(() => (globalThis.fetch = real));
const answerWith = (answer) => {
  const asked = [];
  globalThis.fetch = async (address, options = {}) => {
    asked.push({ url: new URL(address), ...options });
    return answer(new URL(address), options);
  };
  return asked;
};

const CLOUDFLARE = { CLOUDFLARE_ACCOUNT: "a".repeat(32), CLOUDFLARE_ANALYTICS_TOKEN: "secret-token" };
const NOW = Date.parse("2026-12-31T15:00:00Z");

test("totals are of whole days that are over, and only for a bucket", async () => {
  const asked = answerWith((_, { body }) => {
    const { query } = JSON.parse(body);
    const days = Object.fromEntries([...query.matchAll(/(d\d+):/g)].map(([, name]) => [name, [{ sum: { requests: 100 + Number(name.slice(1)) } }]]));
    return Response.json({ data: { viewer: { accounts: [{ ...days, d2: [{ sum: { requests: 3 } }], d3: [], data: [{ max: { payloadSize: 10, metadataSize: 2 } }], hikes: [], own: [] }] } } });
  });
  const said = await (await numbers(CLOUDFLARE, NOW)).json();
  assert.equal(said.days.length, 14);
  assert.deepEqual(said.days.at(-1), { day: "2026-12-30", files: 101 });
  assert.deepEqual(said.days.at(-2), { day: "2026-12-29", files: "few" });
  assert.deepEqual(said.days.at(-3), { day: "2026-12-28", files: 0 });
  assert.deepEqual(said.stored, { data: 12, hikes: null, own: null });
  const { query } = JSON.parse(asked[0].body);
  // Nothing by which one could tell who or what, and none of the lists with requests.
  assert.doesNotMatch(query, /httpRequests|clientIP|country|userAgent|objectName|ray|edgeResponse|clientRequest|colo/i);
  // No day is split by anything. Only the newest measure of a storage has its time, as Cloudflare refuses to sort by what isn't asked for.
  const groups = [...query.matchAll(/\w+: (r2\w+)\((.*?)\) \{(.*?)\} \}/gs)].map(([, name, how, what]) => ({ name, sorted: /orderBy: \[(\w+)_DESC\]/.exec(how)?.[1], split: /dimensions \{ ([\w ]+) \}/.exec(what)?.[1] }));
  assert.equal(groups.length, 17);
  for (const { name, sorted, split } of groups) {
    assert.deepEqual([sorted, split], name === "r2StorageAdaptiveGroups" ? ["datetime", "datetime"] : [undefined, undefined]);
  }
  assert.equal(query.match(/dimensions/g).length, 3);
  assert.equal(asked.length, 1);
});

test("a key that Cloudflare doesn't take, and answers that can't be read", async () => {
  const problem = async (answer) => {
    answerWith(answer);
    const text = await (await numbers(CLOUDFLARE, NOW)).text();
    assert.doesNotMatch(text, /secret|detail/);
    return JSON.parse(text).problem;
  };
  assert.equal(await problem(() => new Response("detail", { status: 403 })), "refused");
  assert.equal(await problem(() => Response.json({ errors: [{ message: "detail" }], data: null })), "unreadable");
  assert.equal(await problem(() => new Response("detail")), "silent");
  assert.equal(await problem(() => Promise.reject(new Error("detail"))), "silent");
});

const { publicKey, privateKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
const APPLE = { APPLE_KEY_ID: "KEY", APPLE_ISSUER: "issuer", APPLE_KEY: privateKey.export({ type: "pkcs8", format: "pem" }) };
const person = { firstName: "Alex", lastName: "Someone", email: "alex@example.com" };
const apple = ({ pathname }, total = 12, deviceModel = "iPhone18_1") => {
  const attributes = { createdDate: "2026-12-30T10:00:00Z", comment: "Good", deviceModel, osVersion: "27", ...person };
  const data = pathname === "/v1/apps" ? [{ id: "7" }]
    : pathname === "/v1/builds" ? [{ id: "b", attributes: { version: "1", expirationDate: "2027-03-01T00:00:00Z", uploadedDate: "2026-12-01T00:00:00Z" } }]
    : pathname.endsWith("betaBuildUsages") ? [{ dataPoints: [{ values: { installCount: 2, crashCount: 1, sessionCount: 5 } }, { values: { installCount: 1 } }] }]
    : [{ attributes }];
  return Response.json({ data, meta: { paging: { total } }, included: [{ type: "betaTesters", attributes: person }] });
};

test("Apple: each question has a short token for itself alone, and no name or address comes through", async () => {
  const asked = answerWith((url) => apple(url));
  const text = await (await about(APPLE)).text();
  assert.doesNotMatch(text, /Alex|Someone|@/);
  const said = JSON.parse(text);
  assert.equal(said.testers, 12);
  assert.deepEqual([said.build.installs, said.build.crashes], [3, 1]);
  assert.equal(said.feedback[0].words, "Good");
  for (const { url, headers, method } of asked) {
    assert.equal(method, undefined);
    const [head, body, signature] = headers.Authorization.slice("Bearer ".length).split(".");
    const { scope, exp, iat, aud } = JSON.parse(Buffer.from(body, "base64url"));
    assert.deepEqual(scope, [`GET ${url.pathname}${decodeURIComponent(url.search)}`]);
    assert.ok(exp - iat <= 120);
    assert.equal(aud, "appstoreconnect-v1");
    assert.ok(verify("sha256", Buffer.from(`${head}.${body}`), { key: publicKey, dsaEncoding: "ieee-p1363" }, Buffer.from(signature, "base64url")));
    assert.doesNotMatch(decodeURIComponent(url.search), /email|firstName|lastName/i);
  }
});

test("Apple: with few testers, nothing comes that can be about one of them", async () => {
  const told = async (...given) => {
    answerWith((url) => apple(url, ...given));
    return (await about(APPLE)).text();
  };
  for (const total of [9, 1, 0, null, "12 or so"]) {
    const text = await told(total);
    const said = JSON.parse(text);
    assert.equal(said.build.installs, null, String(total));
    // Crashes are there to be fixed.
    assert.equal(said.build.crashes, 1);
    assert.deepEqual([said.feedback[0].device, said.feedback[0].system], ["iPhone", "27"]);
    assert.doesNotMatch(text, /iPhone18|iPhone 17/);
  }
  const many = JSON.parse(await told(10));
  assert.deepEqual([many.build.installs, many.feedback[0].device], [3, "iPhone 17 Pro"]);
  // How often somebody opened the app is never passed on.
  for (const total of [3, 500]) assert.doesNotMatch(await told(total), /session|opened|[^0-9]5[^0-9]/i);
});

test("devices are called what people call them, or only by their kind", () => {
  for (const [model, name, kind] of [
    ["iPhone18_1", "iPhone 17 Pro", "iPhone"], ["iPhone17,5", "iPhone 16e", "iPhone"], ["Watch6_18", "Apple Watch Ultra", "Apple Watch"], ["Watch7_5", "Apple Watch Ultra 2", "Apple Watch"],
    ["iPhone99_1", "iPhone", "iPhone"], ["iPhone19_1", "iPhone", "iPhone"], ["Watch99,1", "Apple Watch", "Apple Watch"], ["iPad16_3", "iPad", "iPad"], ["constructor_1", null, null], ["Alex's phone", null, null], [null, null, null], [["iPhone18_1"], null, null],
  ]) assert.deepEqual([nameOf(model), kindOf(model)], [name, kind], String(model));
});

test("Apple: a wrong key or no answer says nothing about why", async () => {
  for (const [answer, problem] of [[() => new Response("detail", { status: 401 }), "refused"], [() => Promise.reject(new Error("detail")), "silent"]]) {
    answerWith(answer);
    assert.deepEqual(await (await about(APPLE)).json(), { connected: true, problem });
  }
  assert.deepEqual(await (await about({ ...APPLE, APPLE_KEY: "nonsense" })).json(), { connected: true, problem: "silent" });
});
