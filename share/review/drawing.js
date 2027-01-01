// The files for surveys/ in trailgood-data, made of nothing but what a person has drawn and typed (that project's README.md,
// "Lines that hikers sent"). This module never gets a sent line, so none of it can be in here.
import { LIMITS } from "../hike.js";
import { Plain } from "../plain.js";
import { ABOUT, isNamedWell, stemOf, tells, wrongIn } from "./data-rules.js";

const MOST_POINTS = 5000;
const wrong = (text) => {
  throw new Plain(text);
};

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
  const title = words(name, "Give it a name of up to 100 letters.");
  if (tells(title) || !isNamedWell(stemOf(title))) wrong("That name looks like a date, a time, a file or a number of people. Name it after the trail.");
  checkAccuracy(accuracy);
  if (corrects !== null && !hikes.has(corrects)) wrong("Choose which of our trails it corrects.");
  const link = linkOf(alsoShown);
  if (corrects === null && !several && !link) wrong("One line alone doesn't show a trail. Add the link of another public source that shows it.");
  return {
    type: "FeatureCollection",
    kind: "field_report",
    owner: "TrailGood",
    title: "lines that hikers sent",
    dated: String(year),
    accuracy,
    source: ABOUT,
    terms: "Open Database License",
    method: "Drawn by hand by a person over a map, with the help of lines that hikers sent. No line is here as it was sent.",
    also_shown: link,
    corrects,
    features: features(title, parts),
  };
}

/**
 * The same for a trail drawn from a public source alone. No hiker had a part in it, so it may not say so: trailgood-data takes it
 * as the survey or map of whoever made the source.
 */
export function makeSurvey({ name, parts, accuracy, source, owner, title, dated, terms }) {
  const trail = words(name, "Give it a name of up to 100 letters.");
  checkAccuracy(accuracy);
  // trailgood-data asks no more of it than to be another one. A file is fine here, as it can be the survey itself.
  const link = linkOf(source, { isFile: true }) ?? wrong("Add the link of the public source that shows it.");
  if (link === ABOUT) wrong("Add the link of the source itself. This one is about lines that hikers sent.");
  const made = {
    owner: words(owner, "Say who made the source, in up to 100 letters."),
    title: words(title, "Say what the source is, in up to 100 letters."),
    dated: words(dated, "Say from when the source is, such as 2024."),
    terms: words(terms, "Say which terms let us use the source."),
  };
  if (made.owner.toLowerCase() === "trailgood") wrong("Say who made the source. That isn't TrailGood.");
  return {
    type: "FeatureCollection",
    owner: made.owner,
    title: made.title,
    dated: made.dated,
    accuracy,
    source: link,
    terms: made.terms,
    method: "Drawn by hand by a person over a map, from this source.",
    features: features(trail, parts),
  };
}

function words(given, problem) {
  const text = typeof given === "string" ? given.trim() : "";
  // Nothing that one can't see, other than a space.
  return !text || [...text].length > 100 || /[\p{C}\p{Z}]/u.test(text.replaceAll(" ", "")) ? wrong(problem) : text;
}

function checkAccuracy(accuracy) {
  if (!Number.isInteger(accuracy) || accuracy < 10 || accuracy > 50) wrong("How far off it can be has to be 10 to 50 m.");
}

const LINKS = {
  address: "The link has to be a full address that begins with https://",
  closed: "We take nothing from that service. Link another public source, such as the page of the park.",
  who: "That link seems to name a person. Use the address of the page and nothing more.",
  track: "That link is the file of a track. Link a page that anybody can look at.",
};

/** The address, or null when there is none. */
function linkOf(given, { isFile = false } = {}) {
  const text = typeof given === "string" ? given.trim() : "";
  if (!text) return null;
  const url = URL.canParse(text) ? new URL(text) : null;
  const isGood = url?.protocol === "https:" && url.hostname.includes(".") && !url.username && !url.password && text.length <= 500;
  const problem = isGood ? wrongIn(url.href) : "address";
  return problem && !(isFile && problem === "track") ? wrong(LINKS[problem]) : url.href;
}

function features(name, parts) {
  if (!Array.isArray(parts) || !parts.length) wrong("Draw at least two points.");
  if (parts.some((part) => !Array.isArray(part)) || parts.flat().length > MOST_POINTS) wrong("That is too much for one drawing.");
  return parts.map((part) => {
    const line = part.map((place) => {
      const [lon, lat] = Array.isArray(place) && place.length === 2 ? place : [];
      const inside = lon >= LIMITS.west && lon <= LIMITS.east && lat >= LIMITS.south && lat <= LIMITS.north;
      if (!inside || typeof lon !== "number" || typeof lat !== "number") wrong("A point isn't in Michigan.");
      return [Number(lon.toFixed(5)), Number(lat.toFixed(5))];
    }).filter((place, index, all) => !index || place.join() !== all[index - 1].join());
    if (line.length < 2) wrong("Each part needs at least two points.");
    return { type: "Feature", properties: { name }, geometry: { type: "LineString", coordinates: line } };
  });
}

/** One feature on a line, like the other files of surveys/. */
export const inWriting = ({ features, ...rest }) =>
  `${JSON.stringify(rest, null, 1).slice(0, -2)},\n "features": [\n${features.map((one) => `  ${JSON.stringify(one)}`).join(",\n")}\n ]\n}\n`;
