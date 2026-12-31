// The file for surveys/ in trailgood-data, made of nothing but what a person has drawn and typed (that project's README.md,
// "Lines that hikers sent"). This module never gets a sent line, so none of it can be in here.
import { mkdir, writeFile } from "node:fs/promises";
import { LIMITS } from "../hike.js";
import { Plain } from "../plain.js";

const MOST_POINTS = 5000;

/**
 * @param {object} drawn From the page.
 * @param {string} drawn.name
 * @param {[number, number][][]} drawn.parts `[lon, lat]`
 * @param {number} drawn.accuracy m
 * @param {string | null} drawn.alsoShown The link of another public source.
 * @param {string | null} drawn.corrects The id of a hike whose line this one is better than. Null for a trail we don't have.
 * @param {{ hikes: Set<string>, several: boolean, year: number }} rules The hikes there are, and whether several lines show it.
 */
export function makeDraft({ name, parts, accuracy, alsoShown, corrects }, { hikes, several, year }) {
  const wrong = (text) => {
    throw new Plain(text);
  };
  const title = typeof name === "string" ? name.trim() : "";
  if (!title || title.length > 100 || /[\p{Cc}\p{Zl}\p{Zp}]/u.test(title)) wrong("Give it a name of up to 100 letters.");
  if (!Number.isInteger(accuracy) || accuracy < 10 || accuracy > 50) wrong("How far off it can be has to be 10 to 50 m.");
  if (corrects !== null && !hikes.has(corrects)) wrong("Choose which of our trails it corrects.");
  const link = typeof alsoShown === "string" && alsoShown.trim() ? webAddress(alsoShown.trim()) : null;
  if (link === undefined) wrong("The link has to be a full address that begins with https://");
  if (corrects === null && !several && !link) wrong("One line alone doesn't show a trail. Add the link of another public source that shows it.");
  if (!Array.isArray(parts) || !parts.length) wrong("Draw at least two points.");
  if (parts.some((part) => !Array.isArray(part)) || parts.flat().length > MOST_POINTS) wrong("That is too much for one drawing.");
  const lines = parts.map((part) => {
    const line = part.map((place) => {
      const [lon, lat] = Array.isArray(place) && place.length === 2 ? place : [];
      const inside = lon >= LIMITS.west && lon <= LIMITS.east && lat >= LIMITS.south && lat <= LIMITS.north;
      if (!inside || typeof lon !== "number" || typeof lat !== "number") wrong("A point isn't in Michigan.");
      return [Number(lon.toFixed(5)), Number(lat.toFixed(5))];
    }).filter((place, index, all) => !index || place.join() !== all[index - 1].join());
    if (line.length < 2) wrong("Each part needs at least two points.");
    return line;
  });
  return {
    type: "FeatureCollection",
    kind: "field_report",
    owner: "TrailGood",
    title: "lines that hikers sent",
    dated: String(year),
    accuracy,
    source: "https://github.com/esaueng/trailgood-data#lines-that-hikers-sent",
    terms: "Open Database License",
    method: "Drawn by hand by a person over a map, with the help of lines that hikers sent. No line is here as it was sent.",
    also_shown: link,
    corrects,
    features: lines.map((coordinates) => ({ type: "Feature", properties: { name: title }, geometry: { type: "LineString", coordinates } })),
  };
}

function webAddress(text) {
  const url = URL.canParse(text) ? new URL(text) : null;
  return url?.protocol === "https:" && url.hostname.includes(".") && !url.username && !url.password && text.length <= 500 ? url.href : undefined;
}

/** One feature on a line, like the other files of surveys/. */
const inWriting = ({ features, ...rest }) =>
  `${JSON.stringify(rest, null, 1).slice(0, -2)},\n "features": [\n${features.map((one) => `  ${JSON.stringify(one)}`).join(",\n")}\n ]\n}\n`;

/** Writes it under the name that was typed, and never over another one. Returns the path. */
export async function saveDraft(draft, folder) {
  const { name } = draft.features[0].properties;
  const plain = name.normalize("NFKD").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 60) || "trail";
  await mkdir(folder, { recursive: true });
  for (let count = 1; ; count += 1) {
    const path = `${folder}/${plain}${count > 1 ? `-${count}` : ""}.geojson`;
    try {
      await writeFile(path, inWriting(draft), { flag: "wx" });
      return path;
    } catch (error) {
      if (error.code !== "EEXIST") throw new Plain("The file can't be written.");
    }
  }
}
