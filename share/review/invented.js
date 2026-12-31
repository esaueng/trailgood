// Lines that nobody walked, to try the page and to test it: our own public trails, some turned to where there is nothing, with
// the noise of GPS. The numbers are always the same ones.
import { createHash } from "node:crypto";
import { LOOKED_AT, rebuild } from "../hike.js";
import { Plain } from "../plain.js";
import { cellsOf, compare, metres, placesOf, project, unproject, Ways } from "./compare.js";
import { InMemory } from "./storage.js";

/** Always the same row of numbers from 0 to 1. */
export function dice(seed) {
  let state = seed;
  return () => {
    state = (state + 0x6d2b79f5) | 0;
    let mixed = Math.imul(state ^ (state >>> 15), 1 | state);
    mixed = (mixed + Math.imul(mixed ^ (mixed >>> 7), 61 | mixed)) ^ mixed;
    return ((mixed ^ (mixed >>> 14)) >>> 0) / 2 ** 32;
  };
}

/**
 * A walk along `line`, `[lon, lat]`s, as a phone would record it: a place every 8 m that is off by about `off` m, and by nearly as
 * much as the one before it, as with real GPS. Returns `[lat, lon]`s, as they are sent.
 */
export function walk(line, { random, off = 6 }) {
  const drawn = () => Math.sqrt(-2 * Math.log(1 - random())) * Math.cos(2 * Math.PI * random());
  let error = [drawn() * off, drawn() * off];
  return spread(line, 8).map((place) => {
    error = error.map((before) => before * 0.95 + drawn() * off * Math.sqrt(1 - 0.95 ** 2));
    return moved(place, error).toReversed().map((degrees) => Number(degrees.toFixed(5)));
  });
}

/** `[lon, lat]`, so many metres to the east and north. */
export function moved(place, [east, north]) {
  const [x, y] = project(place);
  return unproject([x + east / metres(y), y + north / metres(y)]);
}

/** The line with a place about every `step` m. */
export function spread(line, step) {
  const all = [line[0]];
  for (let index = 1; index < line.length; index += 1) {
    const [a, b] = [line[index - 1], line[index]];
    const count = Math.max(1, Math.round(apart(a, b) / step));
    for (let part = 1; part <= count; part += 1) all.push([a[0] + ((b[0] - a[0]) * part) / count, a[1] + ((b[1] - a[1]) * part) / count]);
  }
  return all;
}

/** m. */
export function apart(a, b) {
  const [[x1, y1], [x2, y2]] = [project(a), project(b)];
  return Math.hypot(x2 - x1, y2 - y1) * metres(y1);
}

/** The line between so many m and so many. */
function part(line, from, to) {
  let along = 0;
  return spread(line, 5).filter((place, index, all) => {
    if (index) along += apart(all[index - 1], place);
    return along >= from && along <= to;
  });
}

const length = (line) => line.reduce((sum, place, index) => (index ? sum + apart(line[index - 1], place) : 0), 0);

const isInside = ([x, y], ring) =>
  ring.reduce((inside, [x1, y1], index) => {
    const [x2, y2] = ring.at(index - 1);
    return y1 > y !== y2 > y && x < ((x2 - x1) * (y - y1)) / (y2 - y1) + x1 ? !inside : inside;
  }, false);

/** Turned around its first place. */
function turned(line, degrees) {
  const [sin, cos] = [Math.sin((degrees * Math.PI) / 180), Math.cos((degrees * Math.PI) / 180)];
  const [x0, y0] = project(line[0]);
  return line.map(project).map(([x, y]) => unproject([x0 + (x - x0) * cos - (y - y0) * sin, y0 + (x - x0) * sin + (y - y0) * cos]));
}

/** So many m to its left. */
export function shifted(line, off) {
  const places = spread(line, 15);
  return places.map((place, index) => {
    const [[x1, y1], [x2, y2]] = [project(places[Math.max(0, index - 3)]), project(places[Math.min(places.length - 1, index + 3)])];
    const size = Math.hypot(x2 - x1, y2 - y1) || 1;
    return moved(place, [(-(y2 - y1) / size) * off, ((x2 - x1) / size) * off]);
  });
}

/** A storage in memory: three lines over one path that is on no map, one over another, one beside a trail, two with nothing new, and a mark. */
export async function invent(maps) {
  await maps.open();
  const region = maps.index.regions.toSorted((a, b) => a.basemap.bytes - b.basemap.bytes)[0];
  await maps.openMap(region);
  const hikes = await maps.trails();
  const [west, south, east, north] = region.bbox;
  const long = hikes
    .flatMap(({ lines }) => lines)
    .filter((line) => line.every(([lon, lat]) => lon > west && lon < east && lat > south && lat < north) && length(line) > 3500);
  const random = dice(8);

  const shows = async (pieces) => {
    const cells = cellsOf([pieces]);
    const [trails, base] = [new Ways(cells), new Ways(cells)];
    for (const { id, name, lines } of hikes) for (const line of lines) trails.add(line, { id, name });
    for await (const way of maps.ways(region.id, placesOf(pieces))) base.add(way, "base");
    return compare(pieces, trails, base);
  };
  /** So that nobody walks into a lake. */
  const isDry = async (way) => {
    for await (const { type, coordinates } of maps.shapes(region.id, way, "water")) {
      const areas = type === "Polygon" ? [coordinates] : type === "MultiPolygon" ? coordinates : [];
      if (areas.some((rings) => way.some((place) => rings.filter((ring) => isInside(place, ring)).length % 2))) return false;
    }
    return true;
  };
  /** The first path away from a trail that is really on no map. */
  const found = async (skip) => {
    for (const line of long.slice(skip)) {
      for (const degrees of [65, -65, 90, -90, 115, -115]) {
        const way = turned(part(line, 1200, 2100), degrees);
        const { stretches } = await shows([way.map(([lon, lat]) => [lat, lon])]);
        if (stretches.length === 1 && stretches[0].places.length > 70 && !stretches[0].beside && (await isDry(way))) return { line, way };
      }
    }
    throw new Plain("Our trails have no good place for invented lines.");
  };
  const first = await found(0);
  const second = await found(long.indexOf(first.line) + 1);
  let next = null;
  for (const line of long.slice(long.indexOf(second.line) + 1).concat(long)) {
    const way = shifted(part(line, 500, 1700), 50);
    const { stretches } = await shows([way.map(([lon, lat]) => [lat, lon])]);
    if (stretches.length === 1 && stretches[0].beside && (await isDry(way))) {
      next = way;
      break;
    }
  }
  const walks = [
    [...part(first.line, 300, 1200), ...first.way],
    [...part(first.line, 1200, 2400).toReversed(), ...first.way],
    // There and back.
    [...part(first.line, 700, 1200), ...first.way, ...first.way.toReversed()],
    [...part(second.line, 200, 1200), ...second.way],
    ...(next ? [next] : []),
    part(first.line, 0, 2500),
    part(second.line, 400, 3000),
  ];
  const texts = walks.map((line) => rebuild(JSON.stringify({ format: 1, pieces: [walk(line, { random })] })));
  return new InMemory(Object.fromEntries([...texts, LOOKED_AT].map((text, index) => [createHash("sha256").update(`invented ${index}`).digest("hex"), text])));
}
