// The signed index, the cache, and the file that a drawing becomes.
import assert from "node:assert/strict";
import { existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { after, before, test } from "node:test";
import { LIMITS } from "../hike.js";
import { Plain } from "../plain.js";
import { ABOUT, isNamedWell, tells } from "../review/data-rules.js";
import { makeDraft, saveDraft } from "../review/draft.js";
import { makeSurvey } from "../review/drawing.js";
import { KEYS, Maps, readIndex } from "../review/maps.js";
import { RegionMaps } from "../review/regions.js";
import { HERE, mapServer, way } from "./review-world.js";

const trail = { id: "long-trail", name: "Long Trail", line: way([-1500, 0], [1500, 0]) };
let world;
const folders = [];
const folder = () => {
  folders.push(mkdtempSync(`${tmpdir()}/review-maps-`));
  return folders.at(-1);
};
before(async () => (world = await mapServer({ trails: [trail], roads: [{ kind: "path", line: way([0, 0], [0, 900]) }, { kind: "rail", line: way([0, 0], [900, 0]) }], regions: 3 })));
after(async () => {
  await world.close();
  for (const one of folders) rmSync(one, { recursive: true });
});
const maps = (more = {}) => new Maps({ folder: folder(), server: world.server, keys: world.keys, ...more });

test("trusts the same key as the app", () => {
  const swift = readFileSync(new URL("../../Packages/TrailKit/Sources/TrailKit/Library/LibraryInApp.swift", import.meta.url), "utf8");
  const [, id, key] = /SigningKey\(id: "([^"]+)", base64: "([^"]+)"\)/.exec(swift);
  assert.deepEqual(KEYS, { [id]: key });
});

test("uses an index only when the key has signed it", () => {
  const signed = world.files.get("index-1.json").toString();
  assert.equal(readIndex(signed, world.keys).regions.length, 3);
  assert.throws(() => readIndex(signed), /isn't signed/);
  const { payload, signatures } = JSON.parse(signed);
  const other = Buffer.from(JSON.stringify({ ...world.payload, edition: 101 })).toString("base64");
  const [{ key, ed25519 }] = signatures;
  for (const changed of [{ payload: other, signatures }, { payload, signatures: [] }, { payload }, { payload, signatures: [{ key: "constructor", ed25519 }] },
    { payload, signatures: [{ key, ed25519: Buffer.alloc(64).toString("base64") }] }]) {
    assert.throws(() => readIndex(JSON.stringify(changed), world.keys), /isn't signed/);
  }
  for (const text of ["", "{", "null"]) assert.throws(() => readIndex(text, world.keys), Plain);
  // Signed, but nothing that leads out of the folder.
  const [region] = world.payload.regions;
  for (const name of ["../x", "a/b", ".x", ""]) {
    const bad = world.signedIndex({ ...world.payload, regions: [{ ...region, trails: { ...region.trails, name } }] });
    assert.throws(() => readIndex(bad, world.keys), /can't be read/, name);
  }
  assert.throws(() => readIndex(world.signedIndex({ ...world.payload, format: 2 }), world.keys), /newer format/);
});

test("fetches whole files only, only the map that is needed, and once", async () => {
  const cache = folder();
  const first = maps({ folder: cache });
  world.asked.length = world.headers.length = 0;
  await first.open();
  assert.deepEqual((await first.trails()).map(({ id }) => id), ["long-trail"]);
  const [here, ...others] = first.regionsFor([HERE, [HERE[0] + 0.01, HERE[1]], [-80, 40]]);
  assert.deepEqual([here.id, others], ["here", []]);
  await first.openMap(here);
  const ways = [];
  for await (const line of first.ways("here", [HERE])) ways.push(line);
  // The path in each of the tiles around, and never the railway.
  assert.ok(ways.length > 0);
  assert.ok(ways.every((line) => Math.abs(line.at(-1)[1] - way([0, 900])[0][1]) < 1e-4));
  await first.close();
  const maps_ = world.asked.filter((name) => name.startsWith("basemap"));
  assert.deepEqual(maps_, [here.basemap.name]);
  assert.ok(world.headers.every((headers) => headers.range === undefined));
  assert.ok(world.asked.every((name) => !name.includes("?")));

  world.asked.length = 0;
  const second = maps({ folder: cache });
  await second.open();
  await second.trails();
  await second.openMap(here);
  await second.close();
  assert.deepEqual(world.asked, ["index-1.json"]);

  // Without a connection it all still works, but not with a file that was changed.
  const third = maps({ folder: cache, server: "http://127.0.0.1:1/" });
  await third.open();
  assert.equal(third.offline, true);
  assert.equal((await third.trails()).length, 1);
  const path = `${cache}/${here.basemap.name}`;
  const data = readFileSync(path);
  data[data.length - 1] ^= 1;
  writeFileSync(path, data);
  await assert.rejects(third.openMap(here), /isn't on this computer/);
  await assert.rejects(maps({ server: "http://127.0.0.1:1/" }).open(), /aren't on this computer yet/);
});

test("uses no file that isn't what the index says, and leaves none behind", async () => {
  const { name } = world.payload.regions[0].trails;
  const right = world.files.get(name);
  const cache = folder();
  try {
    for (const wrong of [right.subarray(1), Buffer.concat([right, Buffer.from("x")]), Buffer.from(right).fill(0, 20, 21)]) {
      world.files.set(name, wrong);
      const some = maps({ folder: cache });
      await some.open();
      await assert.rejects(some.trails(), /damaged/);
      assert.deepEqual(readdirSync(cache), ["index-1.json"]);
    }
  } finally {
    world.files.set(name, right);
  }
});

test("never goes back to an older edition, and stops at one that isn't signed", async () => {
  const cache = folder();
  await maps({ folder: cache }).open();
  const now = world.files.get("index-1.json");
  try {
    world.files.set("index-1.json", Buffer.from(world.signedIndex({ ...world.payload, edition: 99 })));
    const later = maps({ folder: cache });
    await later.open();
    assert.equal(later.index.edition, 100);
    world.files.set("index-1.json", Buffer.from("{}"));
    await assert.rejects(maps({ folder: cache }).open(), /isn't signed/);
  } finally {
    world.files.set("index-1.json", now);
  }
});

const drawn = { name: "Path to the lake", parts: [[[-84.700001, 44.500004], [-84.69, 44.51]]], accuracy: 15, alsoShown: null, corrects: null };
const rules = { hikes: new Set(["long-trail"]), several: true, year: 2026 };

test("a drawing becomes exactly the file that trailgood-data reads", async () => {
  const target = `${folder()}/drafts`;
  const path = await saveDraft(makeDraft(drawn, rules), target);
  assert.equal(path, `${target}/path-to-the-lake.geojson`);
  assert.deepEqual(JSON.parse(readFileSync(path, "utf8")), {
    type: "FeatureCollection",
    kind: "field_report",
    owner: "TrailGood",
    title: "lines that hikers sent",
    dated: "2026",
    accuracy: 15,
    source: "https://github.com/esaueng/trailgood-data#lines-that-hikers-sent",
    terms: "Open Database License",
    method: "Drawn by hand by a person over a map, with the help of lines that hikers sent. No line is here as it was sent.",
    also_shown: null,
    corrects: null,
    features: [{ type: "Feature", properties: { name: "Path to the lake" }, geometry: { type: "LineString", coordinates: [[-84.7, 44.5], [-84.69, 44.51]] } }],
  });
  // Never over another one, and never elsewhere.
  assert.equal(await saveDraft(makeDraft(drawn, rules), target), `${target}/path-to-the-lake-2.geojson`);
  assert.equal(await saveDraft(makeDraft({ ...drawn, name: "../../x/.y" }, rules), target), `${target}/x-y.geojson`);
  assert.equal(await saveDraft(makeDraft({ ...drawn, name: "…" }, rules), target), `${target}/trail.geojson`);
  // trailgood-data takes no name that begins with a number.
  assert.equal(await saveDraft(makeDraft({ ...drawn, name: "2nd path" }, rules), target), `${target}/trail-2nd-path.geojson`);
  assert.equal(existsSync(`${target}/../x`), false);
});

test("one line alone is no trail, unless another public source shows it", () => {
  const alone = { ...rules, several: false };
  assert.throws(() => makeDraft(drawn, alone), /One line alone/);
  assert.equal(makeDraft({ ...drawn, alsoShown: " https://example.org/map " }, alone).also_shown, "https://example.org/map");
  assert.equal(makeDraft({ ...drawn, corrects: "long-trail" }, alone).corrects, "long-trail");
});

test("a drawing from a public source alone says whose it is, and nothing about hikers", () => {
  const { name, parts, accuracy } = drawn;
  const from = { name, parts, accuracy, source: "https://example.org/map", owner: "Invented County", title: "Map of the trails", dated: "2024", terms: "Public domain" };
  const made = makeSurvey(from);
  assert.deepEqual([made.owner, made.title, made.dated, made.terms, made.source], ["Invented County", "Map of the trails", "2024", "Public domain", "https://example.org/map"]);
  assert.equal("kind" in made, false);
  assert.doesNotMatch(JSON.stringify(made), /hiker|field_report/);
  // The source can be the file of the survey itself.
  assert.equal(makeSurvey({ ...from, source: "https://example.org/trails.geojson" }).source, "https://example.org/trails.geojson");
  for (const wrong of [{ source: "" }, { source: "http://example.org" }, { owner: " " }, { owner: "trailgood" }, { source: ABOUT }, { source: "https://www.alltrails.com/a" }, { source: "https://example.org/?user=1" }, { title: "" }, { dated: "" }, { terms: "" }, { parts: [] }]) {
    assert.throws(() => makeSurvey({ ...from, ...wrong }), Plain, JSON.stringify(wrong));
  }
});

// The same examples were run through trailgood/surveys.py of trailgood-data on January 1, 2027 (dbe4a04), and it says the same of each.
const examples = JSON.parse(readFileSync(new URL("./data-rules.json", import.meta.url), "utf8"));

test("links that trailgood-data would refuse are refused while one draws", () => {
  for (const alsoShown of examples.links.good) assert.doesNotThrow(() => makeDraft({ ...drawn, alsoShown }, rules), alsoShown);
  for (const alsoShown of examples.links.bad) assert.throws(() => makeDraft({ ...drawn, alsoShown }, rules), Plain, alsoShown);
  assert.throws(() => makeDraft({ ...drawn, alsoShown: "https://example.org/path.gpx" }, rules), /file of a track/);
  assert.throws(() => makeDraft({ ...drawn, alsoShown: "https://www.alltrails.com/a" }, rules), /take nothing from that service/);
  assert.throws(() => makeDraft({ ...drawn, alsoShown: "https://example.org/?user=1" }, rules), /name a person/);
});

test("names that could tell of a hiker, and names of files that trailgood-data refuses, aren't used", async () => {
  for (const name of examples.names.good) assert.equal(tells(name), false, name);
  for (const name of examples.names.bad) assert.throws(() => makeDraft({ ...drawn, name }, rules), /Name it after the trail/, name);
  for (const stem of examples.files.good) assert.equal(isNamedWell(stem), true, stem);
  for (const stem of examples.files.bad) assert.equal(isNamedWell(stem), false, stem);
  const target = `${folder()}/names`;
  const saved = async (name) => (await saveDraft(makeDraft({ ...drawn, name }, rules), target)).slice(target.length + 1, -".geojson".length);
  assert.equal(await saved("M22 path"), "trail-m22-path");
  assert.deepEqual([await saved("Nature walk"), await saved("Nature walk"), await saved("Nature walk")], ["nature-walk", "nature-walk-b", "nature-walk-c"]);
  // Cut off after 60 letters, and not with a dash at its end.
  assert.equal(await saved(`${"a".repeat(59)} path`), "a".repeat(59));
});

test("refuses a drawing that can't be right", () => {
  const { west, north } = LIMITS;
  for (const wrong of [
    { name: "" }, { name: "x".repeat(101) }, { name: "a\nb" }, { name: 5 }, { name: "a\u00a0b" }, { name: "a\u200bb" }, { accuracy: 9 }, { accuracy: 51 }, { accuracy: 15.5 }, { accuracy: "15" }, { corrects: "no-trail" }, { corrects: undefined },
    { alsoShown: "http://example.org" }, { alsoShown: "javascript:alert(1)" }, { alsoShown: "https://me:secret@example.org" }, { parts: [] }, { parts: [[]] }, { parts: "x" }, { parts: [null] },
    { parts: [[[-84.7, 44.5]]] }, { parts: [[[-84.7, 44.5], [-84.7, 44.5]]] }, { parts: [[[-84.7, 44.5], [west - 1, north]]] }, { parts: [[[44.5, -84.7], [44.6, -84.7]]] },
    { parts: [[["-84.7", "44.5"], [-84.7, 44.6]]] }, { parts: [[[-84.7, 44.5, 200], [-84.7, 44.6, 200]]] }, { parts: [Array(5001).fill([-84.7, 44.5])] },
  ]) assert.throws(() => makeDraft({ ...drawn, ...wrong }, rules), Plain, JSON.stringify(wrong).slice(0, 80));
});

test("gives trails with all that is known about them, and what is closed", async () => {
  const some = maps();
  await some.open();
  const features = await some.features();
  assert.deepEqual(features.map(({ properties }) => properties.id), ["long-trail"]);
  const counts = await Promise.all(some.index.regions.map(async (region) => (await some.features([region])).length));
  assert.deepEqual(counts.sort(), [0, 0, 1]);
  // An index from before there was such a list.
  await assert.rejects(some.closures(), /can't be read/);

  // From files that somebody else has got, as the admin site does.
  const held = { trails: "{}", closures: '{"hikes":{"long-trail":{}}}' };
  const other = Object.assign(new RegionMaps(), {
    index: { regions: [{ name: "Here" }] },
    trailsOf: async () => new TextEncoder().encode(held.trails),
    closuresFile: async () => new TextEncoder().encode(held.closures),
  });
  assert.deepEqual(await other.closures(), { hikes: { "long-trail": {} } });
  for (const text of ["", "null", "[]", "{}"]) {
    held.trails = held.closures = text;
    await assert.rejects(other.closures(), /The list of closures can't be read/);
    await assert.rejects(other.features(), /The trails of Here can't be read/);
  }
});
