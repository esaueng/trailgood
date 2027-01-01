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

/** m. How far a published line can be off from the drawing that it was taken from. */
const OFF = 30;

/**
 * Whether the published trails have something of a drawing: a stretch that says it is from there, and runs along it. `features` are those
 * of a region's trails.
 */
export function isLive(draft, features) {
  const lines = draft.features.map(({ geometry }) => geometry.coordinates);
  const isReport = draft.kind === "field_report";
  return features.some(({ properties: { from_map: stretches } }) =>
    stretches?.some(({ line, url, kind }) =>
      (isReport ? kind === "field_report" : url === draft.source) && line.length > 1 && line.every((place) => lines.some((one) => isBeside(place, one)))));
}

function isBeside([lon, lat], line) {
  const side = 111_320 * Math.cos((lat * Math.PI) / 180);
  const at = line.map(([x, y]) => [(x - lon) * side, (y - lat) * 110_600]);
  return at.some(([x, y], index) => {
    const [x0, y0] = at[Math.max(0, index - 1)];
    const length = (x - x0) ** 2 + (y - y0) ** 2;
    const t = length ? Math.max(0, Math.min(1, -(x0 * (x - x0) + y0 * (y - y0)) / length)) : 0;
    return Math.hypot(x0 + t * (x - x0), y0 + t * (y - y0)) <= OFF;
  });
}
