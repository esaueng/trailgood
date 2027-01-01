// Whether a route stays on trails that we have, and where nobody should be led along. Works on plain numbers, like ../review/compare.js,
// but that one is for recorded lines, which GPS moves about by 25 m. A route was laid on our trails by the app, so it has to be right on them.
import { metres, project, unproject } from "../review/compare.js";
import { decode } from "./route.js";

/** m, between two places of a route that are looked at. */
const STEP = 5;
/** m. The line was thinned by 3, and the app bridges gaps of 10 between trails. */
const ON = 12;
/** m. Trails that are less further off than the nearest one may be meant as well. */
const ALIKE = 3;
/** m. A shorter stretch is where a route crosses something, or a junction. */
const [OFF, LEAST] = [20, 40];
/** Units of the map, for finding what is near. More than `ON` anywhere in Michigan. */
const CELL = 50;

export class Trails {
  #lines = [];

  /**
   * @param {Iterable<object>} features Those of all files with trails.
   * @param {{ hikes: Record<string, object> }} closures
   */
  constructor(features, closures) {
    for (const { properties, geometry } of features) {
      const { access, sections = [] } = closures.hikes[properties.id] ?? {};
      const own = sections.filter(({ kind }) => kind === "closed").flatMap(({ lines }) => lines);
      // As in the app: a closure that nobody can place closes all of it (Hike.hasUnplacedClosure).
      const isShut = access?.status === "closed" || (["partly_closed", "rerouted"].includes(access?.status) && (access.sections_placed === false || !own.length));
      const trail = { id: properties.id, name: properties.name, isPrivate: Boolean(properties.may_be_private) };
      const lines = geometry.type === "LineString" ? [geometry.coordinates] : geometry.coordinates;
      for (const line of lines) this.#add(line, { trail, isClosed: isShut });
      if (!isShut) for (const line of own) this.#add(line, { trail, isClosed: true });
    }
  }

  #add(line, what) {
    const points = line.map(project);
    const [xs, ys] = [points.map(([x]) => x), points.map(([, y]) => y)];
    const box = points.reduce(([w, s, e, n], [x, y]) => [Math.min(w, x), Math.min(s, y), Math.max(e, x), Math.max(n, y)], [xs[0], ys[0], xs[0], ys[0]]);
    this.#lines.push({ points, box, ...what });
  }

  /** What finds the trails near a place of this line, with how many m they are off. */
  around(points) {
    const wanted = new Set();
    for (const [x, y] of points) for (const cell of cellsAt(x, y)) wanted.add(cell);
    const [xs, ys] = [points.map(([x]) => x), points.map(([, y]) => y)];
    const [west, east] = [xs, xs].map((all, index) => all.reduce((a, b) => (index ? Math.max(a, b) : Math.min(a, b))));
    const [south, north] = [ys, ys].map((all, index) => all.reduce((a, b) => (index ? Math.max(a, b) : Math.min(a, b))));
    const cells = new Map();
    for (const { points: own, box, ...what } of this.#lines) {
      if (box[0] > east + CELL || box[2] < west - CELL || box[1] > north + CELL || box[3] < south - CELL) continue;
      for (let index = 1; index < own.length; index += 1) {
        const [[x1, y1], [x2, y2]] = [own[index - 1], own[index]];
        const piece = { from: own[index - 1], to: own[index], ...what };
        const steps = Math.ceil(Math.max(Math.abs(x2 - x1), Math.abs(y2 - y1)) / (CELL / 2)) || 1;
        let last;
        for (let step = 0; step <= steps; step += 1) {
          const cell = cellAt(x1 + ((x2 - x1) * step) / steps, y1 + ((y2 - y1) * step) / steps);
          if (cell === last || !wanted.has(cell)) continue;
          last = cell;
          if (!cells.has(cell)) cells.set(cell, new Set());
          cells.get(cell).add(piece);
        }
      }
    }
    return ([x, y]) => {
      const near = new Map();
      for (const cell of cellsAt(x, y)) {
        for (const { from, to, trail, isClosed } of cells.get(cell) ?? []) {
          const off = distance([x, y], from, to) * metres(y);
          if (off > ON) continue;
          const known = near.get(trail.id);
          if (!known) near.set(trail.id, { trail, off, closed: isClosed ? off : Infinity });
          else {
            known.off = Math.min(known.off, off);
            if (isClosed) known.closed = Math.min(known.closed, off);
          }
        }
      }
      const nearest = Math.min(...[...near.values()].map(({ off }) => off));
      return [...near.values()].filter(({ off }) => off <= nearest + ALIKE).map(({ trail, closed }) => ({ trail, isClosed: closed <= nearest + ALIKE }));
    };
  }
}

const cellAt = (x, y) => (Math.floor(x / CELL) + 2 ** 21) * 2 ** 22 + Math.floor(y / CELL) + 2 ** 21;
function* cellsAt(x, y) {
  for (const dx of [-CELL, 0, CELL]) for (const dy of [-CELL, 0, CELL]) yield cellAt(x + dx, y + dy);
}

function distance([x, y], [x1, y1], [x2, y2]) {
  const [dx, dy] = [x2 - x1, y2 - y1];
  const t = Math.max(0, Math.min(1, ((x - x1) * dx + (y - y1) * dy) / (dx * dx + dy * dy || 1)));
  return Math.hypot(x - x1 - t * dx, y - y1 - t * dy);
}

/**
 * @param {{ line: string }} route
 * @param {Trails} trails
 * @returns Which trails it goes `along`, and the stretches that are `off` all of them, `closed`, or may be `private`. It `isGood` without any.
 */
export function compareRoute({ line }, trails) {
  const points = decode(line).map(([lat, lon]) => project([lon, lat]));
  const places = [points[0]];
  // m, to the place before.
  const steps = [0];
  for (let index = 1; index < points.length; index += 1) {
    const [[x1, y1], [x2, y2]] = [points[index - 1], points[index]];
    const length = Math.hypot(x2 - x1, y2 - y1) * metres(y1);
    const count = Math.ceil(length / STEP) || 1;
    for (let step = 1; step <= count; step += 1) {
      places.push([x1 + ((x2 - x1) * step) / count, y1 + ((y2 - y1) * step) / count]);
      steps.push(length / count);
    }
  }
  const at = trails.around(points.length > 1 ? places : points);
  const near = places.map(at);

  const along = new Map();
  near.forEach((found, index) => {
    for (const { trail } of found) {
      if (!along.has(trail.id)) along.set(trail.id, { id: trail.id, name: trail.name, length: 0 });
      along.get(trail.id).length += steps[index];
    }
  });
  const stretches = (isIn, least) => {
    const found = [];
    for (let begin = 0; begin < near.length; begin += 1) {
      if (!isIn(near[begin])) continue;
      let end = begin;
      let length = 0;
      while (end + 1 < near.length && isIn(near[end + 1])) length += steps[(end += 1)];
      if (length >= least) {
        const names = new Map(near.slice(begin, end + 1).flat().map(({ trail }) => [trail.id, trail.name]));
        found.push({ length, places: places.slice(begin, end + 1).map((place) => unproject(place).reverse()), trails: [...names].map(([id, name]) => ({ id, name })) });
      }
      begin = end;
    }
    return found;
  };
  const off = stretches((found) => !found.length, OFF);
  const closed = stretches((found) => found.some(({ isClosed }) => isClosed), LEAST);
  // Where the data doesn't doubt one of the trails there, it has no such doubt about the place (TrailNetwork.mayBePrivate).
  const inDoubt = stretches((found) => found.length > 0 && found.every(({ trail }) => trail.isPrivate), LEAST);
  return {
    isGood: !off.length && !closed.length && !inDoubt.length,
    along: [...along.values()].filter(({ length }) => length >= LEAST).sort((a, b) => b.length - a.length),
    off, closed, private: inDoubt,
  };
}
