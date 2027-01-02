// What is in the storages for a state of try.js. All of it is made up, but the lines and drawings are on our real maps.
import { readFile } from "node:fs/promises";
import { promisify } from "node:util";
import { gunzip } from "node:zlib";
import { makeDraft, makeSurvey } from "../../share/review/drawing.js";
import { Maps } from "../../share/review/maps.js";
import { invent } from "../../share/review/invented.js";
import { fileURLToPath } from "node:url";
import { DRAWINGS, hashOf, REMOVED, TAKEN } from "../taken.js";

const FOLDER = fileURLToPath(new URL("../../share/.maps", import.meta.url));
const day = (days) => {
  const date = new Date(Date.now() + days * 86_400_000);
  return [date.getFullYear(), date.getMonth() + 1, date.getDate()].map((part) => String(part).padStart(2, "0")).join("-");
};

const time = (days) => new Date(Date.now() + days * 86_400_000).toISOString();

/** A stretch of the published trails that came from a survey, so that one drawing is live. */
async function published(maps) {
  for (const region of maps.index.regions) {
    const { features } = JSON.parse(await promisify(gunzip)(await readFile(`${FOLDER}/${region.trails.name}`)));
    for (const { properties } of features) for (const one of properties.from_map) if (one.kind !== "field_report" && one.url.startsWith("https://") && one.map.split(", ").length === 3) return one;
  }
  return null;
}

/** Its source, as it is in the one text that the published trails have: "owner, title, from when". */
function fromMap({ url, map }) {
  const [owner, title, dated] = map.split(", ");
  return { source: url, owner, title, dated };
}

/** Our trails, to put invented photos on. */
export async function trailsToTry() {
  const maps = new Maps({ folder: FOLDER });
  await maps.open();
  return maps.trailsIn(maps.index.regions.filter(({ id }) => id === "grand-traverse"));
}

/** @returns {Promise<{ hikes: Record<string, string>, own: Record<string, string> }>} Texts by key. */
export async function seed(state) {
  if (state === "nothing") return { hikes: {}, own: {} };
  const maps = new Maps({ folder: FOLDER });
  const { texts } = await invent(maps);
  const hikes = Object.fromEntries([...texts].map(([name, text]) => [`v1/${name}.json`, text]));
  await maps.close();

  const [line] = (await maps.trails())[0].lines;
  const near = (off) => line.slice(0, 20).map(([lon, lat]) => [lon + off, lat + off]);
  const rules = { hikes: new Set(["a-trail"]), several: true, year: new Date().getUTCFullYear() };
  const source = { accuracy: 15, source: "https://www.example.com/park/map", owner: "U.S. Geological Survey", title: "laser scan of the ground", dated: "May 2018", terms: "Public domain" };
  const live = await published(maps);
  const along = near(0.00005);
  const drawings = [
    { saved: time(-1), draft: makeDraft({ name: "Path to the old fire tower", parts: [near(0.003)], accuracy: 15, alsoShown: null, corrects: null }, rules) },
    { saved: time(-3), draft: makeSurvey({ ...source, name: "The connecting path from the north parking to the long loop behind the marsh", parts: [near(0.004)] }) },
    { saved: time(-9), taken: time(-6), file: "surveys/better-line-at-the-creek.geojson", draft: makeDraft({ name: "Better line at the creek", parts: [near(0.005)], accuracy: 10, alsoShown: "https://www.example.com/creek", corrects: "a-trail" }, rules) },
    { saved: time(-12), taken: time(-11), file: "surveys/shore-path.geojson", draft: makeSurvey({ ...source, name: "Shore path", parts: [along] }) },
    ...(live ? [{ saved: time(-40), taken: time(-38), file: "surveys/harbor.geojson", draft: makeSurvey({ ...source, ...fromMap(live), name: "Harbor trail", parts: [live.line] }) }] : []),
  ];
  const dates = [
    { what: "Certificate of the invented service", day: day(12), note: "Renew it in the account of the invented service, under Certificates." },
    { what: "Membership in an invented program", day: day(-2), note: "" },
    { what: "Key for copying the files, which also starts the daily check and the weather", day: day(361), note: "" },
  ].sort((a, b) => a.day.localeCompare(b.day));
  const kept = await Promise.all(drawings.map(async ({ saved, draft, taken, file }, index) => {
    const name = `${String(index).repeat(16)}.json`;
    const text = JSON.stringify({ format: 1, saved, draft });
    return [[DRAWINGS + name, text], ...(taken ? [[TAKEN + name, JSON.stringify({ format: 1, sha256: await hashOf(text), file, taken })]] : [])];
  }));
  return {
    hikes,
    own: {
      ...Object.fromEntries(kept.flat()),
      [`${DRAWINGS}${"f".repeat(16)}.json`]: REMOVED,
      "dates.json": JSON.stringify({ format: 1, dates }),
    },
  };
}
