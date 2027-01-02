// Drawn trails: between the form of the page and the files of surveys/ (../../share/review/drawing.js), and where each of them is.

/** What the Worker takes to keep a drawing, from a file as makeDraft or makeSurvey made it. */
export function askedFor(draft) {
  const { name } = draft.features[0].properties;
  const parts = draft.features.map(({ geometry }) => geometry.coordinates);
  const { accuracy } = draft;
  if (draft.kind !== "field_report") {
    const { source, owner, title, dated, terms } = draft;
    return { kind: "source", drawn: { name, parts, accuracy, source, owner, title, dated, terms } };
  }
  const { also_shown: alsoShown, corrects } = draft;
  // Without a source, a new trail was only let through because several lines show it.
  return { kind: "hikers", drawn: { name, parts, accuracy, alsoShown, corrects }, several: !alsoShown && corrects === null };
}

/** m. The published trails take a stretch over as it was drawn. All five that there were in December 2026 are within 0.03 m of their drawing. */
const EXACT = 1;
/** m. Within this, a published trail can be the same path, whoever drew it. */
const NEAR = 30;
/** How much of a drawing has to be there. A trail can leave out its ends. */
const MOST = 0.8;
/** m, between the places of a drawing that are looked at. */
const STEP = 10;

/**
 * What the published trails have of a drawing. `features` are the trails around it.
 *
 * A stretch of them says from which source it is, but not from which file in surveys/, and for those that hikers helped with only that.
 * So the line itself has to be there too, and most of it.
 *
 * @returns {"all" | "most" | "near" | null} "all" or "most" of the line, just as it was drawn and from its source. "near" when only some trail
 *   runs there, which says nothing about this drawing. Never for a better line of a trail we have, as that one was there before.
 */
export function inTrails(draft, features) {
  const isReport = draft.kind === "field_report";
  const map = `${draft.owner}, ${draft.title}, ${draft.dated}`;
  const isOurs = (one) => (isReport ? one.kind === "field_report" : one.kind === undefined && one.url === draft.source && one.map === map);
  const drawn = features.flatMap(({ properties }) => (properties.from_map ?? []).filter(isOurs).map(({ line }) => line));
  const exact = share(draft, drawn, EXACT);
  if (exact >= MOST) return exact > 0.99 ? "all" : "most";
  if (isReport && draft.corrects !== null) return null;
  const trails = features.flatMap(({ geometry: { type, coordinates } }) => (type === "LineString" ? [coordinates] : type === "MultiLineString" ? coordinates : []));
  return share(draft, trails, NEAR) >= MOST ? "near" : null;
}

/** How much of a drawing has one of these lines within `off` meters, from 0 to 1. */
function share(draft, lines, off) {
  const parts = draft.features.map(({ geometry }) => geometry.coordinates);
  const [lon0, lat0] = parts[0][0];
  const side = 111_320 * Math.cos((lat0 * Math.PI) / 180);
  const flat = (line) => line.map(([lon, lat]) => [(lon - lon0) * side, (lat - lat0) * 110_600]);
  const places = parts.flatMap((part) => along(flat(part)));
  const edge = (index, pick) => places.reduce((most, { place }) => pick(most, place[index]), places[0].place[index]);
  const [west, south, east, north] = [edge(0, Math.min) - off, edge(1, Math.min) - off, edge(0, Math.max) + off, edge(1, Math.max) + off];
  const pieces = lines.flatMap((line) => {
    const all = flat(line);
    return all.slice(1).map((to, index) => [...all[index], ...to]);
  }).filter(([x0, y0, x1, y1]) => Math.max(x0, x1) >= west && Math.min(x0, x1) <= east && Math.max(y0, y1) >= south && Math.min(y0, y1) <= north);
  const length = (some) => some.reduce((sum, { stands }) => sum + stands, 0);
  return length(places.filter(({ place }) => pieces.some((piece) => distance(place, piece) <= off))) / length(places);
}

/** Places on a line, each with the meters of it that it `stands` for, so that a stretch counts by its length and not by its points. */
function along(line) {
  const found = [];
  for (let index = 1; index < line.length; index += 1) {
    const [[x0, y0], [x1, y1]] = [line[index - 1], line[index]];
    const length = Math.hypot(x1 - x0, y1 - y0);
    const count = Math.max(1, Math.round(length / STEP));
    for (let step = 0; step < count; step += 1) {
      const t = (step + 0.5) / count;
      found.push({ place: [x0 + t * (x1 - x0), y0 + t * (y1 - y0)], stands: length / count });
    }
  }
  return found;
}

function distance([x, y], [x0, y0, x1, y1]) {
  const [dx, dy] = [x1 - x0, y1 - y0];
  const length = dx ** 2 + dy ** 2;
  const t = length ? Math.max(0, Math.min(1, ((x - x0) * dx + (y - y0) * dy) / length)) : 0;
  return Math.hypot(x0 + t * dx - x, y0 + t * dy - y);
}
