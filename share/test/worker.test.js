// The service in Cloudflare's own runtime, on this computer: `pnpm test`.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { after, before, test } from "node:test";
import { fileURLToPath } from "node:url";
import { convertV4MiniflareOptions, Miniflare } from "miniflare";
import { MODULES } from "./service-files.js";
import { setupOf, withPhotos, WRITTEN } from "./setup.js";
import { counted, isMark, LIMITS, LOOKED_AT, MARK, rebuild } from "../hike.js";

const example = readFileSync(new URL("example.json", import.meta.url), "utf8");
const folder = fileURLToPath(new URL("..", import.meta.url));

const said = [];
/** The Worker as it is deployed, with the storage and the limit of wrangler.jsonc. */
const start = (buckets, onDisk) =>
  new Miniflare({
    ...convertV4MiniflareOptions({
      modulesRoot: folder,
      modules: MODULES.map((file) => ({ type: "ESModule", path: `${folder}${file}` })),
      compatibilityDate: "2026-12-01",
      r2Buckets: buckets,
      ratelimits: { LIMIT: { namespace_id: "4101", simple: { limit: 20, period: 60 } } },
      stripCfConnectingIp: false,
      handleStructuredLogs: ({ message }) => said.push(message),
    }),
    ...(onDisk ? { resourcePersistencePath: onDisk } : {}),
  });

let service;
let hikes;
before(async () => {
  service = start(["HIKES"]);
  hikes = await service.getR2Bucket("HIKES");
});
after(() => service.dispose());

const newKey = () => {
  const key = randomBytes(32);
  return { key: key.toString("hex"), name: createHash("sha256").update(key).digest("hex") };
};
let guests = 0;
/** Each from another address, unless a test says from where. */
const ask = (method, path, { body, headers = {}, from = `203.0.113.${(guests += 1)}` } = {}) =>
  service.dispatchFetch(`https://share.trailgood.app${path}`, {
    method,
    body,
    headers: { ...(body === undefined ? {} : { "Content-Type": "application/json" }), "CF-Connecting-IP": from, ...headers },
  });
const put = (name, body, more) => ask("PUT", `/v1/hikes/${name}`, { body, ...more });
const takeBack = ({ key, name }) => ask("DELETE", `/v1/hikes/${name}`, { headers: { "TrailGood-Key": key } });
const all = async () => (await hikes.list({ include: ["httpMetadata", "customMetadata"] })).objects;
const text = async (name) => (await hikes.get(`v1/${name}.json`))?.text();
/** The lines, without the marks of those that were taken back. */
const stored = async () => {
  const lines = [];
  for (const hike of await all()) if (!isMark(await (await hikes.get(hike.key)).text())) lines.push(hike);
  return lines;
};

test("keeps the line and nothing else", async () => {
  const { key, name } = newKey();
  const headers = { "User-Agent": "someone", "X-Name": "someone", Cookie: "who=you" };
  assert.equal((await put(name, example, { headers })).status, 201);
  const [hike, ...others] = await stored();
  assert.deepEqual(others, []);
  assert.equal(hike.key, `v1/${name}.json`);
  assert.deepEqual([hike.httpMetadata, hike.customMetadata], [{}, {}]);
  assert.deepEqual(JSON.parse(await (await hikes.get(hike.key)).text()), JSON.parse(example));
  assert.equal((await ask("DELETE", `/v1/hikes/${name}`, { headers: { "TrailGood-Key": key } })).status, 204);
  assert.deepEqual(await stored(), []);
});

test("takes the same hike twice, and no other under its name", async () => {
  const { key, name } = newKey();
  const other = example.replace("44.51234", "44.51235");
  assert.equal((await put(name, example)).status, 201);
  assert.equal((await put(name, example)).status, 200);
  assert.equal((await put(name, other)).status, 409);
  assert.equal(await (await hikes.get(`v1/${name}.json`)).text(), rebuild(example));
  await ask("DELETE", `/v1/hikes/${name}`, { headers: { "TrailGood-Key": key } });
});

test("deletes only with the key", async () => {
  const [mine, theirs] = [newKey(), newKey()];
  await put(mine.name, example);
  for (const key of [undefined, "", theirs.key, mine.name, mine.key.toUpperCase(), `${mine.key}00`]) {
    const headers = key === undefined ? {} : { "TrailGood-Key": key };
    assert.equal((await ask("DELETE", `/v1/hikes/${mine.name}`, { headers })).status, 403, key);
  }
  assert.equal((await stored()).length, 1);
  for (let twice = 0; twice < 2; twice += 1) {
    assert.equal((await ask("DELETE", `/v1/hikes/${mine.name}`, { headers: { "TrailGood-Key": mine.key } })).status, 204);
  }
  assert.deepEqual(await stored(), []);
});

test("a line that comes late doesn't come back", async () => {
  // The phone lost the connection while its line was on the way, and took it back before that had arrived.
  const late = newKey();
  assert.equal((await takeBack(late)).status, 204);
  assert.equal((await put(late.name, example)).status, 410);
  assert.equal((await put(late.name, example)).status, 410);
  assert.deepEqual(await stored(), []);
  assert.equal(await text(late.name), MARK);

  // In every order, also at the same time.
  for (let round = 0; round < 25; round += 1) {
    const both = newKey();
    const asked = [() => put(both.name, example), () => takeBack(both), () => put(both.name, example)];
    const turned = [...asked.slice(round % 3), ...asked.slice(0, round % 3)];
    const statuses = (await Promise.all(turned.map((one) => one()))).map(({ status }) => status);
    assert.ok(statuses.includes(204) && statuses.every((status) => [200, 201, 204, 410].includes(status)), statuses.join());
    assert.equal(await text(both.name), MARK);
  }
});

test("the line is only written if there is still nothing when it is written", async () => {
  // What R2 does with the condition, asked of the same storage: README.md says where that is written.
  const { name } = newKey();
  const only = { onlyIf: new Headers({ "If-None-Match": "*" }) };
  await hikes.put(`v1/${name}.json`, MARK);
  assert.equal(await hikes.put(`v1/${name}.json`, example, only), null);
  assert.equal(await text(name), MARK);
  const code = readFileSync(`${folder}worker.js`, "utf8");
  // Nothing may ever make a name free again, and only a mark is written without the condition.
  assert.doesNotMatch(code, /hikes\.delete/);
  assert.deepEqual(code.match(/hikes\.put\(.*$/gm).filter((call) => !call.includes("If-None-Match")), ["hikes.put(place(name), MARK);"]);
});

test("what stays of a line that was taken back says nothing about it", async () => {
  const hike = newKey();
  await put(hike.name, example);
  await takeBack(hike);
  assert.equal(MARK, '{"format":1,"takenBack":true}');
  const mark = (await all()).find(({ key }) => key === `v1/${hike.name}.json`);
  assert.deepEqual([mark.httpMetadata, mark.customMetadata], [{}, {}]);
  assert.equal(await text(hike.name), MARK);
  // Nobody can send one.
  assert.throws(() => rebuild(MARK));
  assert.equal((await put(newKey().name, MARK)).status, 400);
});

test("whoever looks at the lines doesn't see the marks", () => {
  const waiting = mkdtempSync(`${tmpdir()}/waiting-`);
  try {
    writeFileSync(`${waiting}/line.json`, rebuild(example));
    writeFileSync(`${waiting}/mark.json`, MARK);
    writeFileSync(`${waiting}/looked.json`, LOOKED_AT);
    const { status, stdout } = spawnSync(process.execPath, [`${folder}look.js`, ...["mark", "looked", "line"].map((file) => `${waiting}/${file}.json`)], { encoding: "utf8" });
    assert.equal(status, 0);
    assert.deepEqual(JSON.parse(stdout).features.map(({ properties }) => properties.file), ["line.json"]);
  } finally {
    rmSync(waiting, { recursive: true });
  }
});

test("a line that was looked at doesn't come back either", async () => {
  // The storage as wrangler has it on this computer, and the command as in README.md.
  const storage = mkdtempSync(`${tmpdir()}/storage-`);
  const [mine, theirs] = [newKey(), newKey()];
  const file = ({ name }) => `${storage}/${name}.json`;
  const looked = (...files) => spawnSync(process.execPath, [`${folder}looked.js`, "--in", storage, ...files], { encoding: "utf8" });
  const withStorage = async (work) => {
    const service = start({ HIKES: "trailgood-shared-hikes" }, `${storage}/v3`);
    const send = (method, { key, name }) =>
      service.dispatchFetch(`https://share.trailgood.app/v1/hikes/${name}`, method === "PUT"
        ? { method, body: example, headers: { "Content-Type": "application/json" } }
        : { method, headers: { "TrailGood-Key": key } });
    try {
      await work(async (...request) => (await send(...request)).status, await service.getR2Bucket("HIKES"));
    } finally {
      await service.dispose();
    }
  };
  try {
    await withStorage(async (send) => {
      assert.equal(await send("PUT", mine), 201);
      assert.equal(await send("PUT", theirs), 201);
      // Taken back after somebody has fetched it to look at.
      assert.equal(await send("DELETE", theirs), 204);
    });
    // Not what is there: somebody has looked at another line.
    writeFileSync(file(mine), rebuild(example.replace("44.51234", "44.51235")));
    const refused = looked(file(mine));
    assert.deepEqual([refused.status, /isn't what was looked at/.test(refused.stderr)], [1, true]);
    writeFileSync(file(mine), rebuild(example));
    writeFileSync(file(theirs), rebuild(example));
    assert.equal(looked(file(mine), file(theirs)).status, 0);
    await withStorage(async (send, hikes) => {
      const text = async ({ name }) => (await hikes.get(`v1/${name}.json`)).text();
      // One that comes late, or again as the phone didn't hear the answer.
      for (const [hike, mark, status] of [[mine, LOOKED_AT, 200], [theirs, MARK, 410]]) {
        assert.equal(await text(hike), mark);
        assert.equal(await send("PUT", hike), status);
        assert.equal(await text(hike), mark);
      }
      assert.equal(await send("DELETE", mine), 204);
      assert.equal(await text(mine), MARK);
      assert.equal(await send("PUT", mine), 410);
    });
    // Nothing else can be meant by mistake.
    for (const files of [[], ["waiting/hikes.geojson"], [file(mine), "waiting/*.json"], [`waiting/${mine.name}.json`]]) assert.equal(looked(...files).status, 2);
  } finally {
    rmSync(storage, { recursive: true });
  }
  assert.throws(() => rebuild(LOOKED_AT));
  // Nobody is told to delete one.
  assert.doesNotMatch(readFileSync(`${folder}README.md`, "utf8"), /r2 object delete/);
});

test("nobody can read or list", async () => {
  const { key, name } = newKey();
  await put(name, example);
  for (const method of ["GET", "HEAD", "POST", "PATCH", "OPTIONS"]) {
    const answer = await ask(method, `/v1/hikes/${name}`, { headers: { "TrailGood-Key": key, Origin: "https://example.com" } });
    assert.equal(answer.status, 405, method);
    assert.equal(await answer.text(), "");
    assert.equal(answer.headers.get("Access-Control-Allow-Origin"), null);
  }
  for (const path of ["/", "/v1/hikes", "/v1/hikes/", `/v1/hikes/${name}/`, `/v1/hikes/${name}?list`, `/v2/hikes/${name}`,
    `/v1/hikes/${name.toUpperCase()}`, "/v1/hikes/..%2f", `/v1/hikes/${name.slice(1)}`]) {
    for (const method of ["GET", "PUT", "DELETE"]) {
      assert.equal((await ask(method, path, method === "PUT" ? { body: example } : {})).status, 404, `${method} ${path}`);
    }
  }
  await ask("DELETE", `/v1/hikes/${name}`, { headers: { "TrailGood-Key": key } });
});

const line = (points, step = 0.0001) => Array.from({ length: points }, (_, index) => [Number((42 + index * step).toFixed(5)), -84.5]);
const hike = (...pieces) => JSON.stringify({ format: 1, pieces });

test("refuses whatever isn't a line in Michigan", async () => {
  const good = JSON.parse(example);
  const wrong = {
    "not JSON": "{",
    "not an object": "[]",
    nothing: "null",
    "another format": JSON.stringify({ ...good, format: 2 }),
    "no format": JSON.stringify({ pieces: good.pieces }),
    "one field more": JSON.stringify({ ...good, name: "Home" }),
    "no pieces": hike(),
    "a piece that isn't one": hike("piece"),
    "a lone place": hike(line(100), [[42, -84]]),
    "a time with each place": hike(line(100).map((place) => [...place, 1798460000])),
    "a name in a place": hike(line(100).map(([lat]) => [lat, "-84.5"])),
    "places with fields": hike(line(100).map(([lat, lon]) => ({ lat, lon }))),
    "more decimals": hike(line(100).map(([lat, lon]) => [lat + 0.000001, lon])),
    nowhere: hike([[null, null], [null, null]]),
    Chicago: hike([[41.5, -87.6], [41.55, -87.6]]),
    "too short": hike([[42, -84.5], [42.0034, -84.5]]),
    "too many pieces": hike(...Array(LIMITS.pieces + 1).fill(line(2))),
    "too many places": hike(line(LIMITS.points + 1, 0)),
  };
  for (const [what, body] of Object.entries(wrong)) {
    assert.throws(() => rebuild(body), undefined, what);
    const { name } = newKey();
    assert.equal((await put(name, body)).status, 400, what);
  }
  assert.equal((await put(newKey().name, example, { headers: { "Content-Type": "text/plain" } })).status, 400);
  assert.deepEqual(await stored(), []);
});

test("refuses what is too large before it is read", async () => {
  assert.equal((await put(newKey().name, " ".repeat(LIMITS.body) + example)).status, 413);
  assert.deepEqual(await stored(), []);
});

test("takes the longest hike that the app sends", async () => {
  const { key, name } = newKey();
  const body = `{"format":1,"pieces":[[${Array.from({ length: LIMITS.points }, (_, index) => `[${(42 + (index % 2) / 1e4).toFixed(5)},-84.50000]`)}]]}`;
  assert.ok(body.length < LIMITS.body, `${body.length}`);
  assert.equal((await put(name, body)).status, 201);
  await ask("DELETE", `/v1/hikes/${name}`, { headers: { "TrailGood-Key": key } });
});

test("has enough of one address after a while, and not of the next", async () => {
  const statuses = [];
  for (let count = 0; count < 25; count += 1) {
    // All of these are one home.
    statuses.push((await ask("DELETE", `/v1/hikes/${newKey().name}`, { from: `2001:db8:1:2::${count + 1}` })).status);
  }
  assert.ok(statuses.slice(0, 15).every((status) => status === 403), statuses.join());
  assert.equal(statuses.at(-1), 429);
  assert.equal((await ask("DELETE", `/v1/hikes/${newKey().name}`, { from: "2001:db8:1:3::1" })).status, 403);
});

test("counts a home once", () => {
  assert.equal(counted("203.0.113.7"), "203.0.113.7");
  assert.equal(counted("2001:db8:1:2:3:4:5:6"), "2001:db8:1:2");
  assert.equal(counted("2001:db8:1:2::6"), "2001:db8:1:2");
  assert.equal(counted("2001:db8::6"), "2001:db8:0:0");
  assert.equal(counted("::1"), "0:0:0:0");
  assert.equal(counted(null), "none");
});

test("says nothing about a request, here or in a log", async () => {
  // A storage that is broken is the only thing that could make it talk.
  const broken = start([]);
  const answer = await broken.dispatchFetch(`https://share.trailgood.app/v1/hikes/${newKey().name}`, {
    method: "PUT", body: example, headers: { "Content-Type": "application/json" },
  });
  assert.equal(answer.status, 503);
  assert.equal(await answer.text(), "");
  await broken.dispose();
  assert.deepEqual(said, []);
  for (const file of ["worker.js", "hike.js"]) assert.doesNotMatch(readFileSync(folder + file, "utf8"), /console\./);
});

test("is set up to keep nothing about requests, with photos and without", () => {
  for (const setup of [setupOf(WRITTEN), setupOf(withPhotos())]) {
    assert.equal(setup.observability.enabled, false);
    assert.equal(setup.observability.logs.enabled, false);
    assert.equal(setup.logpush, false);
    assert.equal(setup.workers_dev, false);
    assert.equal(setup.preview_urls, false);
    assert.equal(setup.account_id, undefined);
    assert.equal(setup.tail_consumers, undefined);
  }
});

test("publishing routes is switched on, photos are not, and each kind of thing has its own storage", () => {
  const setup = setupOf(WRITTEN);
  assert.deepEqual(setup.vars, { PUBLISHING: "on", PHOTOS: "off", EVERY_PHOTO_TO_A_PERSON: "yes" });
  assert.deepEqual(setup.r2_buckets, [
    { binding: "HIKES", bucket_name: "trailgood-shared-hikes" },
    { binding: "ROUTES", bucket_name: "trailgood-routes" },
  ]);
  assert.deepEqual(setup.ratelimits.map(({ name }) => name), ["LIMIT"]);
  for (const key of ["services", "triggers"]) assert.equal(setup[key], undefined);
});

test("the lines that switch photos on fit, and wrangler takes them", () => {
  const [now, later] = [setupOf(WRITTEN), setupOf(withPhotos())];
  const { services, triggers, ...rest } = later;
  assert.deepEqual(services, [{ binding: "CHECK", service: setupOf(readFileSync(`${folder}photos/wrangler.jsonc`, "utf8")).name }]);
  assert.deepEqual(triggers, { crons: ["*/5 * * * *"] });
  assert.deepEqual(rest, {
    ...now,
    vars: { ...now.vars, PHOTOS: "on" },
    r2_buckets: [{ binding: "PHOTOS_STORE", bucket_name: "trailgood-photos" }, { binding: "HELD", bucket_name: "trailgood-held-photos" }, ...now.r2_buckets],
    ratelimits: [{ name: "PICTURES", namespace_id: "4102", simple: { limit: 300, period: 60 } }, ...now.ratelimits],
  });
  const built = mkdtempSync(`${tmpdir()}/built-`);
  const file = `${built}/wrangler.jsonc`;
  writeFileSync(file, withPhotos().replace('"main": "worker.js"', `"main": ${JSON.stringify(`${folder}worker.js`)}`));
  try {
    const { status, stdout, stderr } = spawnSync("pnpm", ["exec", "wrangler", "deploy", "--dry-run", "--config", file, "--outdir", `${built}/out`], {
      cwd: folder, encoding: "utf8", env: { ...process.env, WRANGLER_SEND_METRICS: "false", WRANGLER_WRITE_LOGS: "false", WRANGLER_HIDE_BANNER: "true" },
    });
    assert.equal(status, 0, stderr);
    assert.doesNotMatch(stdout + stderr, /warning|unexpected/i);
    for (const binding of ["PHOTOS_STORE", "HELD", "CHECK", "PICTURES"]) assert.ok(stdout.includes(`env.${binding} `), binding);
  } finally {
    rmSync(built, { recursive: true });
  }
});
