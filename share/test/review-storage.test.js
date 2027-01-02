// Getting lines and finishing them, against an invented Cloudflare on this computer. The real one is never asked.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, readdirSync, readFileSync, rmSync, statSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { after, beforeEach, test } from "node:test";
import { finish } from "../finish.js";
import { isMark, LOOKED_AT, MARK } from "../hike.js";
import { Plain } from "../plain.js";
import { Cloudflare, fetchLines, finishAll, InMemory, tokenIn, waiting } from "../review/storage.js";
import { inStorage, nameOf, sent, way } from "./review-world.js";

const line = inStorage(sent(way([0, 0], [0, 500], [300, 900])));
const [MINE, OTHER] = ["a".repeat(32), "b".repeat(32)];
const BUCKET = "/r2/buckets/trailgood-shared-hikes";

/** What the API has, what it was asked, and what goes wrong: `(method, name, times) => status` or nothing. */
let objects;
let asked;
let wrong;
let perPage;
let having;
let good;
const api = createServer(async (request, response) => {
  const url = new URL(request.url, "http://api");
  const say = (status, body, headers = {}) => response.writeHead(status, headers).end(typeof body === "string" ? body : JSON.stringify(body));
  const parts = [];
  for await (const part of request) parts.push(part);
  const body = Buffer.concat(parts).toString();
  asked.push({ method: request.method, path: url.pathname, query: url.search, headers: request.headers, body });
  if (request.headers.authorization !== `Bearer ${good}`) return say(401, { success: false });
  if (url.pathname === "/accounts") return say(200, { success: true, result: [{ id: OTHER }, { id: MINE }] });
  const account = url.pathname.split("/")[2];
  const rest = url.pathname.slice(`/accounts/${account}`.length);
  if (rest === BUCKET) return having.includes(account) ? say(200, { success: true, result: { name: "trailgood-shared-hikes" } }) : say(account === OTHER ? 403 : 404, { success: false });
  if (rest === `${BUCKET}/objects`) {
    assert.equal(request.method, "GET");
    const keys = [...objects.keys()].filter((key) => key.startsWith(url.searchParams.get("prefix"))).sort();
    const from = Number(url.searchParams.get("cursor") ?? 0);
    const page = keys.slice(from, from + Math.min(perPage, Number(url.searchParams.get("per_page"))));
    const next = from + page.length;
    return say(200, {
      success: true,
      result: page.map((key) => ({ key, size: objects.get(key).length, last_modified: "2026-12-01T00:00:00Z" })),
      ...(next < keys.length && { result_info: { cursor: String(next), is_truncated: true } }),
    });
  }
  const key = rest.slice(`${BUCKET}/objects/`.length);
  const times = asked.filter(({ method, path }) => method === request.method && path === url.pathname).length;
  const status = wrong(request.method, key, times);
  if (status) return say(status, `secret words about ${key}`, { "Retry-After": "0.01" });
  if (request.method === "GET") return objects.has(key) ? say(200, objects.get(key)) : say(404, {});
  if (request.method === "PUT") {
    objects.set(key, body);
    return say(200, { success: true });
  }
  return say(405, {});
});
// A test that starts wrangler blocks this process for longer than the 5 s after which a server closes an idle connection. The next
// request would then go into one that is being closed.
api.keepAliveTimeout = 0;
await new Promise((ready) => api.listen(0, "127.0.0.1", ready));
after(() => {
  api.close();
  api.closeAllConnections();
});
beforeEach(() => {
  [objects, asked, wrong, perPage, having, good] = [new Map(), [], () => 0, 1000, [MINE], "invented-token"];
});
const cloudflare = (more = {}) => new Cloudflare({ token: async () => good, api: `http://127.0.0.1:${api.address().port}`, ...more });
const put = (number, text) => objects.set(`v1/${nameOf(number)}.json`, text);
const there = (number) => objects.get(`v1/${nameOf(number)}.json`);

test("lists page by page, finds the account, and leaves marks and strangers out", async () => {
  for (let number = 0; number < 7; number += 1) put(number, line);
  put(7, MARK);
  put(8, LOOKED_AT);
  objects.set("v1/notes.json", line);
  objects.set(`v1/${nameOf(1)}.json.bak`, line);
  objects.set("other/file", line);
  perPage = 3;
  const storage = cloudflare();
  assert.deepEqual(await waiting(storage), Array.from({ length: 7 }, (_, number) => nameOf(number)).sort());
  // Counting reads no line.
  assert.equal(asked.some(({ path }) => path.includes("/objects/")), false);
  assert.ok(asked.filter(({ path }) => path.endsWith("/objects")).every(({ path }) => path.includes(MINE)));
  assert.equal(asked.filter(({ path }) => path.endsWith("/objects")).length, 4);
  const { lines, unreadable, more } = await fetchLines(storage);
  assert.deepEqual([lines.size, unreadable, more], [7, 0, 0]);
});

test("takes the account it is told, and says when it can't know", async () => {
  await waiting(cloudflare({ account: MINE }));
  assert.equal(asked.length, 1);
  having = [MINE, OTHER];
  await assert.rejects(waiting(cloudflare()), /More than one account.*CLOUDFLARE_ACCOUNT_ID/);
  having = [];
  await assert.rejects(waiting(cloudflare()), /No account/);
  assert.throws(() => cloudflare({ account: "../x" }), Plain);
});

test("a sign-in that ran out is asked for once more", async () => {
  let times = 0;
  const token = async () => ((times += 1) === 1 ? "old" : good);
  assert.deepEqual(await waiting(cloudflare({ token, account: MINE })), []);
  assert.equal(times, 2);
  await assert.rejects(waiting(cloudflare({ token: async () => "never", account: MINE })), /doesn't let this sign-in/);
});

test("the token is taken from what wrangler says, and never quoted", () => {
  assert.equal(tokenIn('{\n  "type": "oauth",\n  "token": "abc.def-1"\n}\n'), "abc.def-1");
  for (const said of ["", "Not logged in", '{"type":"api_key","key":"sesame"}', '{"token":"sesame', '{"token":"a\\nb"}']) {
    assert.throws(() => tokenIn(said), (error) => error instanceof Plain && !error.message.includes("sesame"));
  }
});

test("wrangler is asked for the sign-in, and writes none of it down", () => {
  // A home where nobody is signed in, so this never finds the sign-in of whoever runs the tests.
  const home = mkdtempSync(`${tmpdir()}/review-home-`);
  const inHome = (words, more = {}) =>
    spawnSync(process.execPath, words, { cwd: home, encoding: "utf8", env: { PATH: process.env.PATH, HOME: home, XDG_CONFIG_HOME: `${home}/config`, ...more } });
  try {
    const module = new URL("../review/storage.js", import.meta.url).href;
    const code = `import { signIn } from ${JSON.stringify(module)}; signIn().then(() => console.log("signed in"), (error) => console.log(error.message))`;
    assert.match(inHome(["--input-type=module", "-e", code]).stdout, /^Not signed in at Cloudflare\. .*wrangler login\n$/);
    // Which words it understands, and that the setting against its log still works, can change with its version.
    const wrangler = new URL("../node_modules/wrangler/bin/wrangler.js", import.meta.url).pathname;
    const said = inHome([wrangler, "auth", "token", "--json"], { CLOUDFLARE_API_TOKEN: "invented-token", WRANGLER_WRITE_LOGS: "false", WRANGLER_LOG: "log", WRANGLER_SEND_METRICS: "false" });
    assert.equal(tokenIn(said.stdout), "invented-token");
    const files = readdirSync(home, { recursive: true }).map((name) => `${home}/${name}`).filter((name) => statSync(name).isFile());
    assert.deepEqual(files.filter((name) => readFileSync(name, "utf8").includes("invented-token")), []);
  } finally {
    rmSync(home, { recursive: true });
  }
});

test("finishing puts the mark there, asks again before and looks after", async () => {
  put(1, line);
  assert.equal(await finish(nameOf(1), line, cloudflare({ account: MINE })), "finished");
  assert.equal(there(1), LOOKED_AT);
  assert.deepEqual(asked.map(({ method }) => method), ["GET", "PUT", "GET"]);
  // Nothing but the mark is stored: a type would be kept with it.
  assert.equal(asked[1].headers["content-type"], undefined);
  assert.equal(asked[1].body, LOOKED_AT);
});

test("a mark that came in between stays", async () => {
  put(1, line);
  const storage = cloudflare({ account: MINE });
  await fetchLines(storage);
  put(1, MARK);
  assert.equal(await finish(nameOf(1), line, storage), "marked");
  assert.equal(there(1), MARK);
  put(2, LOOKED_AT);
  assert.equal(await finish(nameOf(2), line, storage), "marked");
  assert.equal(await finish(nameOf(3), line, storage), "gone");
  assert.equal(there(3), undefined);
  assert.equal(asked.some(({ method }) => method === "PUT"), false);
});

test("one that is taken back right after it was looked at is finished too", async () => {
  const storage = new InMemory({ [nameOf(1)]: line });
  const { put } = storage;
  storage.put = async (name) => put.call(storage, name, MARK);
  assert.equal(await finish(nameOf(1), line, storage), "finished");
});

test("leaves a line alone that is no longer the one that was looked at", async () => {
  const other = inStorage(sent(way([0, 0], [0, 700])));
  put(1, line);
  const storage = cloudflare({ account: MINE });
  const { lines } = await fetchLines(storage);
  assert.equal(lines.get(nameOf(1)), line);
  put(1, other);
  assert.deepEqual(await finishAll(lines, storage), { done: [], unsure: [], problems: ["What is there now isn't what was looked at, so it was left alone."] });
  assert.equal(there(1), other);
  assert.equal(asked.some(({ method }) => method === "PUT"), false);
});

test("looks again when the answer to the mark was lost, before it says anything", async () => {
  for (const number of [1, 2, 3, 4]) put(number, line);
  const storage = cloudflare({ account: MINE });
  const { lines } = await fetchLines(storage);
  // 1 got through, but not its answer. 2 didn't get through. Of 3 and 4 nothing can be heard afterwards, whether the mark was taken or not.
  const [lost, failed, silent, quiet] = [1, 2, 3, 4].map((number) => `v1/${nameOf(number)}.json`);
  asked.length = 0;
  wrong = (method, key, times) => {
    if (method === "PUT" && [lost, silent].includes(key)) objects.set(key, LOOKED_AT);
    if (method === "PUT") return key === quiet ? 0 : 502;
    return [silent, quiet].includes(key) && times > 1 ? 503 : 0;
  };
  const { done, unsure, problems } = await finishAll(lines, storage);
  assert.deepEqual([done, unsure.toSorted()], [[nameOf(1)], [nameOf(3), nameOf(4)].sort()]);
  assert.deepEqual(problems, ["Cloudflare answered with an error (502)."]);
  assert.equal(objects.get(failed), line);
  // Asked again, it says what is so.
  wrong = () => 0;
  assert.equal((await finishAll(lines, storage)).done.length, 4);
});

test("touches nothing that isn't a line", async () => {
  const storage = cloudflare({ account: MINE });
  const strange = '{"format":2,"what":"something else"}';
  put(1, strange);
  await assert.rejects(finish(nameOf(1), strange, storage), /isn't a line/);
  for (const name of ["", "notes", `../${nameOf(1)}`, nameOf(1).toUpperCase(), `${nameOf(1)}.json`]) {
    await assert.rejects(finish(name, line, storage), Plain);
  }
  assert.equal(asked.some(({ method }) => method !== "GET"), false);
  const { lines, unreadable } = await fetchLines(storage);
  assert.deepEqual([lines.size, unreadable], [0, 1]);
});

test("says so when the mark isn't there after all", async () => {
  const storage = new InMemory({ [nameOf(1)]: line });
  storage.put = async () => {};
  await assert.rejects(finish(nameOf(1), line, storage), /isn't there/);
});

test("of many lines, those that work are finished and the others stay", async () => {
  for (let number = 0; number < 40; number += 1) put(number, line);
  const seen = Array.from({ length: 40 }, (_, number) => [nameOf(number), line]);
  const bad = new Set([3, 17, 39].map((number) => `v1/${nameOf(number)}.json`));
  wrong = (method, key) => method === "PUT" && bad.has(key) && 500;
  const storage = cloudflare({ account: MINE });
  const { done, problems } = await finishAll(seen, storage);
  assert.equal(done.length, 37);
  assert.deepEqual(problems, ["Cloudflare answered with an error (500)."]);
  for (let number = 0; number < 40; number += 1) assert.equal(isMark(there(number)), ![3, 17, 39].includes(number));
  wrong = () => 0;
  assert.equal((await finishAll([3, 17, 39].map((number) => seen[number]), storage)).done.length, 3);
  assert.equal(asked.some(({ method }) => method !== "GET" && method !== "PUT"), false);
});

test("waits when Cloudflare has had enough, and no error quotes a name, a line or the token", async () => {
  put(1, line);
  wrong = (method, key, times) => times === 1 && 429;
  assert.equal((await fetchLines(cloudflare({ account: MINE }))).lines.size, 1);
  for (const status of [403, 429, 500, 503]) {
    wrong = () => status;
    await assert.rejects(fetchLines(cloudflare({ account: MINE })), (error) => {
      assert.ok(error instanceof Plain);
      assert.doesNotMatch(`${error.message} ${error.stack} ${JSON.stringify(error)} ${error.cause ?? ""}`, /secret words|[0-9a-f]{64}|invented-token|44\.5/);
      return true;
    });
  }
  const nobody = new Cloudflare({ token: async () => good, account: MINE, api: "http://127.0.0.1:1" });
  await assert.rejects(waiting(nobody), /^Error: No answer from Cloudflare\.$/);
});
