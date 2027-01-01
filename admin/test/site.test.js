// What the Worker does for the owner, and for nobody else's page: origin and method, lines and marks, drawings, dates, files.
import assert from "node:assert/strict";
import { after, before, beforeEach, test } from "node:test";
import { LOOKED_AT, MARK } from "../../share/hike.js";
import { inStorage, nameOf, sent, way } from "../../share/test/review-world.js";
import { PAGES } from "../answers.js";
import { list as listed } from "../drawings.js";
import { hashOf, REMOVED } from "../taken.js";
import { newKey, ORIGIN, SECRETS, start, token } from "../try/world.js";

const key = newKey("one");
const said = [];
let site;
let hikes;
let own;
/** What the servers outside answer, by the beginning of the address. */
let outside = {};
let asked = [];
before(async () => {
  site = await start({
    said,
    outside: async (request) => {
      if (request.url === `https://${SECRETS.ACCESS_TEAM}/cdn-cgi/access/certs`) return Response.json({ keys: [key.jwk] });
      asked.push({ url: request.url, headers: Object.fromEntries(request.headers), method: request.method });
      const answer = Object.entries(outside).find(([begin]) => request.url.startsWith(begin))?.[1];
      if (!answer) throw new Error("nobody there");
      return answer(request);
    },
  });
  [hikes, own] = await Promise.all([site.getR2Bucket("HIKES"), site.getR2Bucket("OWN")]);
});
after(() => site.dispose());
beforeEach(async () => {
  asked = [];
  outside = {};
  for (const bucket of [hikes, own]) for (const { key: name } of (await bucket.list()).objects) await bucket.delete(name);
});

const SAME = { "Sec-Fetch-Site": "same-origin" };
const get = (path, headers = SAME) => site.dispatchFetch(ORIGIN + path, { redirect: "manual", headers: { "Cf-Access-Jwt-Assertion": token(key), ...headers } });
const post = (path, body, { headers = {}, method = "POST" } = {}) =>
  site.dispatchFetch(ORIGIN + path, {
    method,
    redirect: "manual",
    headers: { "Cf-Access-Jwt-Assertion": token(key), ...SAME, Origin: ORIGIN, "Content-Type": "application/json", ...headers },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });

const LINE = inStorage(sent(way([0, 0], [300, 100], [700, 0])));
const OTHER = inStorage(sent(way([0, 0], [300, 200], [700, 0])));
const NAME = nameOf(1);
const AT = `v1/${NAME}.json`;
const textAt = async (bucket, name) => (await bucket.get(name))?.text();

test("every page comes with strict headers, and only those that need GitHub may ask it", async () => {
  for (const [path, { github, map }] of Object.entries(PAGES)) {
    const answer = await get(path, {});
    const html = await answer.text();
    assert.equal(answer.status, 200, path);
    assert.match(answer.headers.get("Content-Type"), /^text\/html/);
    const rules = answer.headers.get("Content-Security-Policy");
    assert.match(rules, /default-src 'none'/);
    assert.match(rules, /frame-ancestors 'none'/);
    assert.doesNotMatch(rules, /unsafe|\*/);
    assert.deepEqual(rules.match(/https?:\S*[^;\s]/g) ?? [], github ? ["https://api.github.com"] : [], path);
    assert.ok(!(github && map), "a page with lines asks nobody else");
    assert.equal(answer.headers.get("Cache-Control"), "no-store");
    assert.equal(answer.headers.get("Referrer-Policy"), "no-referrer");
    assert.match(answer.headers.get("X-Robots-Tag"), /noindex/);
    for (const name of ["Set-Cookie", "Access-Control-Allow-Origin"]) assert.equal(answer.headers.get(name), null);
    // Nothing inline, and nothing from elsewhere.
    assert.doesNotMatch(html, /<script(?![^>]*\ssrc="\/)|<style|\sstyle=|\son[a-z]+=|(src|href)="(https?:)?\/\//, path);
  }
  assert.equal(PAGES["/trails"].github, undefined);
  assert.equal(await (await get("/robots.txt")).text(), "User-agent: *\nDisallow: /\n");
});

test("plain files may stay in the browser, but only after asking again", async () => {
  const first = await get("/look.css", {});
  assert.equal(first.headers.get("Cache-Control"), "private, no-cache");
  await first.arrayBuffer();
  const again = await get("/look.css", { "If-None-Match": first.headers.get("ETag") });
  assert.equal(again.status, 304);
});

test("nothing else is there", async () => {
  for (const path of ["/today.html", "/nothing", "/api/nothing", "/api/__proto__", "/constructor", "/.dev.vars", "/worker.js", "/?line=1", "/api/lines?name=1"]) {
    const answer = await get(path);
    assert.equal(answer.status, 404, path);
    assert.equal(await answer.text(), "");
  }
});

test("another website can neither read nor change anything", async () => {
  await hikes.put(AT, LINE);
  const { etag } = await hikes.head(AT);
  for (const from of ["cross-site", "same-site", "none", ""]) {
    assert.equal((await get("/api/lines", { "Sec-Fetch-Site": from })).status, 403, from);
    assert.equal((await post("/api/lines/finish", { name: NAME, etag }, { headers: { "Sec-Fetch-Site": from } })).status, 403, from);
  }
  for (const origin of ["https://evil.example", "https://trailgood.app", "null", "http://admin.trailgood.app", "https://admin.trailgood.app.evil.example", ""]) {
    assert.equal((await post("/api/lines/finish", { name: NAME, etag }, { headers: { Origin: origin } })).status, 403, origin);
  }
  for (const type of ["text/plain", "application/x-www-form-urlencoded", "multipart/form-data; boundary=a", ""]) {
    assert.equal((await post("/api/lines/finish", { name: NAME, etag }, { headers: { "Content-Type": type } })).status, 415, type);
  }
  for (const method of ["PUT", "DELETE", "PATCH", "OPTIONS"]) assert.equal((await post("/api/lines/finish", { name: NAME, etag }, { method })).status, 405, method);
  assert.equal((await get("/api/lines/finish")).status, 405);
  assert.equal((await post("/api/lines", {})).status, 405);
  assert.equal(await textAt(hikes, AT), LINE);
});

test("what can't be read is refused without quoting it", async () => {
  for (const body of ["", "{", "[]", "null", "1", "\"44.51234\""]) {
    const answer = await post("/api/lines/read", body);
    assert.equal(answer.status, 400);
    assert.deepEqual(await answer.json(), { problem: "That can't be read." });
  }
  assert.equal((await post("/api/drawings/save", `{"a":"${"x".repeat(600_000)}"}`)).status, 413);
});

test("lines: listed by name and size, and counted without the marks", async () => {
  await Promise.all([hikes.put(AT, LINE), hikes.put(`v1/${nameOf(2)}.json`, MARK), hikes.put(`v1/${nameOf(3)}.json`, LOOKED_AT), hikes.put("v1/else.json", LINE), hikes.put("other", LINE)]);
  assert.deepEqual(await (await get("/api/lines/count")).json(), { waiting: 1 });
  const all = await (await get("/api/lines")).json();
  assert.equal(all.length, 4);
  assert.deepEqual(Object.keys(all[0]).sort(), ["key", "size"]);
});

test("a line is read, and the mark takes its place", async () => {
  await hikes.put(AT, LINE);
  const answer = await post("/api/lines/read", { name: NAME });
  assert.equal(await answer.text(), LINE);
  assert.equal(answer.headers.get("Cache-Control"), "no-store");
  assert.match(answer.headers.get("Content-Type"), /^text\/plain/);
  const etag = answer.headers.get("TrailGood-Etag");
  assert.deepEqual(await (await post("/api/lines/finish", { name: NAME, etag })).json(), { state: "finished" });
  assert.equal(await textAt(hikes, AT), LOOKED_AT);
  assert.deepEqual(await (await post("/api/lines/finish", { name: NAME, etag })).json(), { state: "marked" });
});

test("only the line that was looked at is finished, and the hiker's mark stays", async () => {
  await hikes.put(AT, LINE);
  const etag = (await post("/api/lines/read", { name: NAME })).headers.get("TrailGood-Etag");
  await hikes.put(AT, OTHER);
  const changed = await post("/api/lines/finish", { name: NAME, etag });
  assert.equal(changed.status, 409);
  assert.doesNotMatch(await changed.text(), /\d{2}\.\d/);
  assert.equal(await textAt(hikes, AT), OTHER);
  await hikes.put(AT, MARK);
  assert.deepEqual(await (await post("/api/lines/finish", { name: NAME, etag })).json(), { state: "marked" });
  assert.equal(await textAt(hikes, AT), MARK);
});

test("without saying which line was looked at, nothing is written", async () => {
  await hikes.put(AT, LINE);
  for (const etag of [undefined, null, "", "*", "W/\"a\"", ["a"], { a: 1 }, "A".repeat(32), "0".repeat(31)]) {
    assert.equal((await post("/api/lines/finish", { name: NAME, etag })).status, 400, String(etag));
  }
  assert.equal((await post("/api/lines/finish", { name: NAME, etag: "0".repeat(32) })).status, 409);
  for (const name of [undefined, "", "../dates", "v1/a", `${NAME}x`, [NAME]]) {
    assert.equal((await post("/api/lines/read", { name })).status, 400);
    assert.equal((await post("/api/lines/finish", { name, etag: "0".repeat(32) })).status, 400);
  }
  assert.equal((await post("/api/lines/read", { name: nameOf(9) })).status, 404);
  assert.equal((await post("/api/lines/finish", { name: nameOf(9), etag: "0".repeat(32) })).status, 404);
  assert.equal(await textAt(hikes, AT), LINE);
  assert.equal(await hikes.head(`v1/${nameOf(9)}.json`), null);
});

const PARTS = [way([0, 0], [300, 100], [700, 0])];
const HIKERS = { kind: "hikers", several: true, drawn: { name: "New path", parts: PARTS, accuracy: 15, alsoShown: null, corrects: null } };
const SOURCE = {
  kind: "source",
  drawn: { name: "New path", parts: PARTS, accuracy: 20, source: "https://www.example.com/map", owner: "National Park Service", title: "map of the park", dated: "2024", terms: "Public domain" },
};
const drawing = async (id) => {
  const answer = await post("/api/drawings/read", { id });
  return { etag: answer.headers.get("TrailGood-Etag"), ...(await answer.json()) };
};

test("drawings are kept as the trail data takes them, and say truly where they are from", async () => {
  const [{ id: one }, { id: two }] = await Promise.all([HIKERS, SOURCE].map(async (body) => (await post("/api/drawings/save", body)).json()));
  assert.deepEqual((await (await get("/api/drawings")).json()).sort(), [one, two].sort());
  const [hiker, source] = await Promise.all([drawing(one), drawing(two)]);
  assert.equal(hiker.state, "ready");
  assert.equal(hiker.draft.kind, "field_report");
  assert.match(hiker.draft.method, /No line is here as it was sent/);
  assert.equal(source.draft.kind, undefined);
  assert.equal(source.draft.owner, "National Park Service");
  assert.doesNotMatch(JSON.stringify(source.draft), /hikers/);
});

test("one line alone is no trail, and what is missing is said", async () => {
  const wrong = [
    [{ ...HIKERS, several: false }, /One line alone/],
    [{ ...HIKERS, several: "yes" }, /One line alone/],
    [{ ...SOURCE, drawn: { ...SOURCE.drawn, source: "" } }, /public source/],
    [{ ...SOURCE, drawn: { ...SOURCE.drawn, owner: "TrailGood" } }, /isn't TrailGood/],
    [{ ...SOURCE, drawn: { ...SOURCE.drawn, terms: "" } }, /terms/],
    [{ ...SOURCE, drawn: { ...SOURCE.drawn, parts: [[[0, 0], [1, 1]]] } }, /Michigan/],
    [{ ...SOURCE, kind: "else" }, /no drawing/],
    [{ kind: "source" }, /no drawing/],
  ];
  for (const [body, words] of wrong) {
    const answer = await post("/api/drawings/save", body);
    assert.equal(answer.status, 400);
    assert.match((await answer.json()).problem, words);
  }
  assert.deepEqual(await (await get("/api/drawings")).json(), []);
});

test("a drawing is changed and removed only as it was seen, and a taken one isn't changed", async () => {
  const { id } = await (await post("/api/drawings/save", SOURCE)).json();
  const { etag } = await drawing(id);
  const better = { ...SOURCE, drawn: { ...SOURCE.drawn, name: "Better path" }, id };
  assert.equal((await post("/api/drawings/save", better)).status, 400);
  assert.equal((await post("/api/drawings/save", { ...better, etag })).status, 200);
  assert.equal((await post("/api/drawings/save", { ...better, etag })).status, 409);
  assert.equal((await post("/api/drawings/remove", { id, etag })).status, 409);
  const now = await drawing(id);
  assert.equal(now.draft.features[0].properties.name, "Better path");
  const { etag: taken } = now;
  const text = await textAt(own, `drawings/${id}.json`);
  const beside = { format: 1, sha256: await hashOf(text), file: "surveys/better-path.geojson", taken: "2026-12-31T12:00:00.000Z" };
  // Of another text, damaged, or of this one.
  for (const [record, state] of [[{ ...beside, sha256: await hashOf(`${text} `) }, "ready"], [{ sha256: beside.sha256 }, "ready"], [beside, "taken"]]) {
    await own.put(`taken/${id}.json`, JSON.stringify(record));
    assert.equal((await drawing(id)).state, state);
  }
  assert.equal((await post("/api/drawings/save", { ...better, etag: taken })).status, 409);
  assert.equal((await post("/api/drawings/remove", { id, etag: taken })).status, 200);
  assert.deepEqual(await (await get("/api/drawings")).json(), []);
  assert.equal((await post("/api/drawings/remove", { id: "../dates", etag: taken })).status, 400);
});

test("all drawings are listed, however many marks come before them", async () => {
  const id = (number) => number.toString(16).padStart(16, "0");
  const all = Array.from({ length: 7 }, (_, number) => ({ key: `drawings/${id(number)}.json`, size: number < 4 ? REMOVED.length : 900 }));
  // The storage gives a page at a time.
  const list = async ({ prefix, cursor = "0" }) => {
    assert.equal(prefix, "drawings/");
    const next = Number(cursor) + 2;
    return { objects: all.slice(Number(cursor), next), truncated: next < all.length, cursor: String(next) };
  };
  assert.deepEqual(await (await listed({ list })).json(), [4, 5, 6].map(id));
});

test("dates are kept in order, and never over a list that wasn't seen", async () => {
  assert.deepEqual(await (await get("/api/dates")).json(), { dates: [], etag: null });
  const late = { what: "Key", day: "2028-02-29", note: "" };
  const soon = { what: " Certificate ", day: "2027-01-31", note: "There" };
  const first = await (await post("/api/dates", { dates: [late, soon], etag: null })).json();
  assert.deepEqual(first.dates.map(({ what }) => what), ["Certificate", "Key"]);
  assert.deepEqual(await (await get("/api/dates")).json(), first);
  assert.equal((await post("/api/dates", { dates: [], etag: null })).status, 409);
  assert.equal((await post("/api/dates", { dates: [], etag: "0".repeat(32) })).status, 409);
  assert.equal((await post("/api/dates", { dates: [], etag: first.etag })).status, 200);
  for (const wrong of [{ ...late, day: "2027-02-29" }, { ...late, day: "soon" }, { ...late, what: "" }, { ...late, what: "a\nb" }, { ...late, note: "x".repeat(301) }, null]) {
    assert.equal((await post("/api/dates", { dates: [wrong], etag: first.etag })).status, 400);
  }
});

test("maps come in pieces of one size, and nothing about the owner or the piece goes along in the address", async () => {
  const name = `basemap-isle-royale-${"a".repeat(16)}.pmtiles`;
  outside["https://data.trailgood.app/"] = () => new Response("piece", { status: 206, headers: { "Content-Range": "bytes 3145728-4194303/9000000" } });
  const answer = await post("/api/files/piece", { name, from: "0003145728", bytes: 9_000_000 });
  assert.equal(await answer.text(), "piece");
  assert.equal(answer.headers.get("Content-Range"), null);
  assert.equal(answer.headers.get("Cache-Control"), "no-store");
  assert.equal(asked.length, 1);
  assert.equal(asked[0].url, `https://data.trailgood.app/app-files/${name}`);
  assert.equal(asked[0].headers.range, "bytes=0003145728-0004194303");
  for (const header of ["cf-access-jwt-assertion", "cookie", "origin", "referer"]) assert.equal(asked[0].headers[header], undefined);
});

test("only the public files of the app are there, and a whole map never comes as a piece", async () => {
  outside["https://data.trailgood.app/"] = () => new Response("all of it", { status: 200 });
  for (const name of ["../secret", "basemap-a.pmtiles", "https://evil.example/", `basemap-a-${"a".repeat(16)}.pmtiles?x`, "", null]) {
    assert.equal((await post("/api/files/piece", { name, from: "0000000000", bytes: 9_000_000 })).status, 400, String(name));
    assert.equal((await post("/api/files/whole", { name })).status, 400, String(name));
  }
  const name = `basemap-a-${"a".repeat(16)}.pmtiles`;
  for (const from of [0, "0", "-000000001", "0000000000-", "00000000001", null]) assert.equal((await post("/api/files/piece", { name, from, bytes: 9_000_000 })).status, 400, String(from));
  // One that would end after the map is shorter than the others, so it is never asked for.
  for (const [from, bytes] of [["0007951425", 9_000_000], ["0000000001", 1000], ["0000000000", 0], ["0000000000", "9000000"], ["0000000000", 2 ** 31], ["0000000000", undefined]]) {
    assert.equal((await post("/api/files/piece", { name, from, bytes })).status, 400, `${from} of ${bytes}`);
  }
  assert.equal(asked.length, 0);
  // All of it, or another part than was asked for.
  const first = { name, from: "0000000000", bytes: 9_000_000 };
  assert.equal((await post("/api/files/piece", first)).status, 502);
  outside["https://data.trailgood.app/"] = () => new Response("part", { status: 206, headers: { "Content-Range": "bytes 0-3/9000000" } });
  assert.equal((await post("/api/files/piece", first)).status, 502);
});

test("a service that is gone, broken or slow to say why leaks nothing", async () => {
  const secret = "internal detail 44.51234";
  for (const answer of [undefined, () => new Response(secret, { status: 500 }), () => new Response(secret, { status: 302, headers: { Location: "https://evil.example/" } })]) {
    outside = answer ? { "https://": answer } : {};
    for (const path of ["/api/files/index", "/api/files/weather"]) {
      const got = await get(path);
      assert.equal(got.status, 502);
      assert.doesNotMatch(await got.text(), /internal|evil/);
    }
    const servers = await (await get("/api/servers")).json();
    assert.equal(servers.length, 3);
    for (const { state } of servers) assert.notEqual(state, "answers");
  }
  await own.put("dates.json", "{ broken 44.51234");
  const broken = await get("/api/dates");
  assert.equal(broken.status, 500);
  assert.deepEqual(await broken.json(), { problem: "Something went wrong here. Try again." });
});

test("without their keys, the totals and Apple say that they aren't connected and ask nobody", async () => {
  assert.deepEqual(await (await get("/api/servers/numbers")).json(), { connected: false });
  assert.deepEqual(await (await get("/api/app")).json(), { connected: false });
  assert.equal(asked.length, 0);
});

test("nothing was written down", () => assert.deepEqual(said, []));
