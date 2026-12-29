// What a hike may look like, and whom to count requests for. Apart from worker.js, as a Worker may export only its handler.

// The same limits as in the app (HikeLine.swift).
export const LIMITS = {
  // Bytes. The longest line the app sends has about 460,000.
  body: 512 * 1024,
  pieces: 200,
  points: 20_000,
  // Michigan with a margin.
  south: 41.6,
  north: 48.4,
  west: -90.6,
  east: -82.0,
  // m. A little less than in the app, as the two add up lengths in their own way.
  shortest: 395,
};
const EARTH = 6_371_000;

/** What stays under a name whose line was taken back: nothing of the hike. A line that was still on its way can't be stored then. */
export const MARK = JSON.stringify({ format: 1, takenBack: true });

/** The same for a line that a person at TrailGood has looked at (looked.js). */
export const LOOKED_AT = JSON.stringify({ format: 1, lookedAt: true });

export const isMark = (text) => text === MARK || text === LOOKED_AT;

/** The body to store. Throws when anything in it isn't as the app writes it. */
export function rebuild(text) {
  const hike = JSON.parse(text);
  const wrong = () => {
    throw new TypeError("Not a hike");
  };
  if (hike === null || typeof hike !== "object" || Array.isArray(hike)) wrong();
  if (Object.keys(hike).sort().join() !== "format,pieces" || hike.format !== 1) wrong();
  if (!Array.isArray(hike.pieces) || hike.pieces.length < 1 || hike.pieces.length > LIMITS.pieces) wrong();
  let points = 0;
  let length = 0;
  const pieces = hike.pieces.map((piece) => {
    if (!Array.isArray(piece) || piece.length < 2) wrong();
    points += piece.length;
    if (points > LIMITS.points) wrong();
    const line = piece.map((place) => {
      if (!Array.isArray(place) || place.length !== 2) wrong();
      const [latitude, longitude] = place.map(fiveDecimals);
      // Also false for what isn't a number.
      if (!(latitude >= LIMITS.south && latitude <= LIMITS.north)) wrong();
      if (!(longitude >= LIMITS.west && longitude <= LIMITS.east)) wrong();
      return [latitude, longitude];
    });
    for (let index = 1; index < line.length; index += 1) length += distance(line[index - 1], line[index]);
    return line;
  });
  if (length < LIMITS.shortest) wrong();
  return JSON.stringify({ format: 1, pieces });
}

/** NaN when there are more, as something could be hidden in them. */
function fiveDecimals(degrees) {
  if (typeof degrees !== "number") return NaN;
  const rounded = Math.round(degrees * 1e5) / 1e5;
  return Math.abs(rounded - degrees) < 1e-9 ? rounded : NaN;
}

/** m. */
function distance([lat1, lon1], [lat2, lon2]) {
  const turn = Math.PI / 180;
  const a =
    Math.sin(((lat2 - lat1) * turn) / 2) ** 2 +
    Math.cos(lat1 * turn) * Math.cos(lat2 * turn) * Math.sin(((lon2 - lon1) * turn) / 2) ** 2;
  return 2 * EARTH * Math.asin(Math.min(1, Math.sqrt(a)));
}

/** Whom to count requests for. One home has all addresses of an IPv6 network, so only its first half counts. */
export function counted(address) {
  if (!address?.includes(":")) return address ?? "none";
  const [head, tail] = address.split("::");
  const first = head ? head.split(":") : [];
  const last = tail ? tail.split(":") : [];
  const zeros = tail === undefined ? [] : Array(Math.max(8 - first.length - last.length, 0)).fill("0");
  return [...first, ...zeros, ...last].slice(0, 4).join(":");
}
