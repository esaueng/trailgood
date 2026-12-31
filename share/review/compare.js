// Says of each stretch of a sent line whether it goes along a trail we have, along a path or road of the base map, or along
// neither. Works on plain numbers and knows nothing of where they are from. All of it is about: GPS is off by 5 to 25 m, more
// under trees.
//
// Every 10 m of a line are compared with what is near and leads the same way. What a stretch follows is then chosen for the
// whole line at once: being off costs, and so does changing from one to the other. So a line that only crosses a trail isn't
// on it, and one that is off for a few steps hasn't left it.

const EARTH = 6_378_137;
const TURN = Math.PI / 180;

/** m, between two places on a line that are compared. */
const STEP = 10;
/** m, ahead and behind, for the direction. Shorter, and GPS decides it. */
const REACH = 30;
/** Off by this many m, or by this many degrees, costs a half. */
const [OFF, TURNED] = [15, 30];
/** What following nothing costs, for each step. As much as being 25 m off a trail that leads the same way. */
const NOTHING = 1.4;
/** Nothing costs more. */
const MOST = 4;
/** What a change costs, to or from nothing, and between a trail and a road. */
const [CHANGE, SWAP] = [8, 4];
/** Where a trail of ours is on the base map too, the line is on ours. */
const NOT_OURS = 0.3;
/** m. A shorter stretch along nothing is GPS, or a few steps aside. */
export const SHORTEST = 200;
/** m. Two lines this close to each other that lead the same way are on the same path: both are off. */
const SAME = 40;
/** m, that two lines have to share to be in one place. For a short stretch, half of it. */
const SHARED = 150;
/** m. A trail this far beside a line, for this long, may be drawn in the wrong place. */
const [BESIDE, LONG] = [{ from: 20, to: 80 }, 300];
/** m, of the line on both ends of a stretch, to see where it leaves. */
const LEAD = 100;

/** Web Mercator, in which directions are true. `metres(y)` is how long one unit is there. */
export const project = ([lon, lat]) => [EARTH * lon * TURN, EARTH * Math.asinh(Math.tan(lat * TURN))];
export const metres = (y) => 1 / Math.cosh(y / EARTH);

/** Units. More than the largest distance that is looked for, 80 m, anywhere in Michigan. */
const CELL = 200;
const cell = (x, y) => `${Math.floor(x / CELL)},${Math.floor(y / CELL)}`;
function* around(x, y) {
  for (let dx = -1; dx <= 1; dx += 1) for (let dy = -1; dy <= 1; dy += 1) yield cell(x + dx * CELL, y + dy * CELL);
}

/** Degrees between two directions, whichever way each is walked: 0 to 90. */
function between(a, b) {
  const turn = Math.abs(a - b) % 180;
  return Math.min(turn, 180 - turn);
}
const direction = ([x1, y1], [x2, y2]) => Math.atan2(y2 - y1, x2 - x1) / TURN;

/** Trails, or the paths and roads of a map, to find what is near. Only those in `cells` are kept, as a region has a million. */
export class Ways {
  #cells;
  #found = new Map();

  constructor(cells) {
    this.#cells = cells;
  }

  /** `line` is `[lon, lat]`s, and `what` comes back with whatever is found of it. */
  add(line, what) {
    const points = line.map(project);
    let along;
    for (let index = 1; index < points.length; index += 1) {
      const [a, b] = [points[index - 1], points[index]];
      const length = Math.hypot(b[0] - a[0], b[1] - a[1]);
      if (!length) continue;
      let segment;
      const pieces = Math.ceil(length / (CELL / 2));
      let last;
      for (let piece = 0; piece <= pieces; piece += 1) {
        const id = cell(a[0] + ((b[0] - a[0]) * piece) / pieces, a[1] + ((b[1] - a[1]) * piece) / pieces);
        if (id === last || !this.#cells.has(id)) continue;
        last = id;
        if (!segment) {
          along ??= lengths(points);
          const reach = REACH / metres(a[1]);
          const middle = (along[index - 1] + along[index]) / 2;
          segment = { a, b, length, what, direction: direction(at(points, along, middle - reach), at(points, along, middle + reach)) };
        }
        if (!this.#found.has(id)) this.#found.set(id, []);
        this.#found.get(id).push(segment);
      }
    }
  }

  /** What each stretch near this place is: how far off, in m, on which side of `heading`, and how many degrees it is turned. */
  *near([x, y], heading) {
    const unit = metres(y);
    for (const id of around(x, y)) {
      for (const { a, b, length, what, direction } of this.#found.get(id) ?? []) {
        const t = Math.max(0, Math.min(1, ((x - a[0]) * (b[0] - a[0]) + (y - a[1]) * (b[1] - a[1])) / length ** 2));
        const [dx, dy] = [a[0] + t * (b[0] - a[0]) - x, a[1] + t * (b[1] - a[1]) - y];
        const side = Math.sign(Math.cos(heading * TURN) * dy - Math.sin(heading * TURN) * dx);
        yield { what, side, off: Math.hypot(dx, dy) * unit, turned: between(direction, heading) };
      }
    }
  }
}

function lengths(points) {
  const along = [0];
  for (let index = 1; index < points.length; index += 1) {
    along.push(along[index - 1] + Math.hypot(points[index][0] - points[index - 1][0], points[index][1] - points[index - 1][1]));
  }
  return along;
}

/** The place this far along. */
function at(points, along, length) {
  if (length <= 0) return points[0];
  if (length >= along.at(-1)) return points.at(-1);
  let [low, high] = [0, along.length - 1];
  while (high - low > 1) {
    const middle = (low + high) >> 1;
    if (along[middle] <= length) low = middle;
    else high = middle;
  }
  const t = (length - along[low]) / (along[high] - along[low] || 1);
  return [points[low][0] + t * (points[high][0] - points[low][0]), points[low][1] + t * (points[high][1] - points[low][1])];
}

/** A piece of a line, `[lat, lon]`s as it was sent, as places 10 m apart with the direction there. */
function steps(piece) {
  const points = piece.map(([lat, lon]) => project([lon, lat]));
  const along = lengths(points);
  const unit = metres(points[0][1]);
  const count = Math.max(1, Math.round((along.at(-1) * unit) / STEP));
  const step = along.at(-1) / count;
  const reach = REACH / unit;
  return {
    along,
    // m
    step: step * unit,
    places: Array.from({ length: count + 1 }, (_, index) => {
      const here = index * step;
      return { at: at(points, along, here), along: here, heading: direction(at(points, along, here - reach), at(points, along, here + reach)) };
    }),
  };
}

/** Where ways are needed to compare these lines. */
export function cellsOf(lines) {
  const cells = new Set();
  for (const pieces of lines) {
    let last;
    for (const { at } of pieces.flatMap((piece) => steps(piece).places)) {
      if (cell(...at) === last) continue;
      last = cell(...at);
      for (const id of around(...at)) cells.add(id);
    }
  }
  return cells;
}

/** Every place of the line, as `[lon, lat]`, no more than 10 m apart: to find which tiles of a map it needs. */
export const placesOf = (pieces) => pieces.flatMap((piece) => steps(piece).places.map(({ at }) => unproject(at)));
export const unproject = ([x, y]) => [x / EARTH / TURN, Math.atan(Math.sinh(y / EARTH)) / TURN];

const cost = ({ off, turned }) => Math.min(MOST, ((off / OFF) ** 2 + (turned / TURNED) ** 2) / 2);
const cheapest = (found) => {
  let least = MOST;
  for (const one of found) least = Math.min(least, cost(one));
  return least;
};

/** For each step 0 for one of our trails, 1 for the base map and 2 for nothing, by what costs the least along the whole piece. */
function follow(costs) {
  const change = (from, to) => (from === to ? 0 : from === 2 || to === 2 ? CHANGE : SWAP);
  let sums = costs[0];
  const came = [];
  for (const here of costs.slice(1)) {
    const from = here.map((_, to) => [0, 1, 2].reduce((best, state) => (sums[state] + change(state, to) < sums[best] + change(best, to) ? state : best), to));
    came.push(from);
    sums = here.map((own, to) => own + sums[from[to]] + change(from[to], to));
  }
  const states = [sums.indexOf(Math.min(...sums))];
  for (const from of came.reverse()) states.push(from[states.at(-1)]);
  return states.reverse();
}

/**
 * What one line shows.
 *
 * @param {[number, number][][]} pieces As sent, `[lat, lon]`.
 * @param {Ways} trails Ours, each with an `id` and a `name`.
 * @param {Ways} base The paths and roads of the base map.
 * @returns How many metres go along our trails, along the base map and along neither, and the `stretches` along neither.
 */
export function compare(pieces, trails, base) {
  const along = { trails: 0, base: 0, neither: 0 };
  const stretches = [];
  for (const piece of pieces) {
    const { places, along: lengthsOf, step } = steps(piece);
    const states = follow(places.map(({ at, heading }) => [cheapest(trails.near(at, heading)), cheapest(base.near(at, heading)) + NOT_OURS, NOTHING]));
    for (let begin = 0; begin < states.length; ) {
      let end = begin;
      while (states[end + 1] === states[begin]) end += 1;
      const length = (end - begin) * step;
      if (states[begin] !== 2) along[states[begin] ? "base" : "trails"] += length;
      else {
        const own = places.slice(begin, end + 1);
        // There and back is one stretch of ground.
        if (length >= SHORTEST && ground([own]).length * step >= SHORTEST) {
          along.neither += length;
          stretches.push({ places: own, step, beside: beside(own, step, trails), shown: cut(piece, lengthsOf, own, step) });
        }
      }
      begin = end + 1;
    }
  }
  return { along, stretches };
}

/** What of the line is shown for a stretch: its own places as sent, `[lon, lat]`, with a little of the line on both ends. */
function cut(piece, along, places, step) {
  const lead = (LEAD / step) * (places[1].along - places[0].along);
  const [from, to] = [places[0].along - lead, places.at(-1).along + lead];
  return piece.filter((_, index) => (along[index + 1] ?? Infinity) >= from && (along[index - 1] ?? -Infinity) <= to).map(([lat, lon]) => [lon, lat]);
}

/** One of our trails that runs along on the same side all the way, but clearly off. Null when there is none. */
function beside(places, step, trails) {
  // By trail and side: since when, until when, and how far off.
  const running = new Map();
  let longest = null;
  places.forEach(({ at, heading }, index) => {
    const here = new Map();
    for (const { what, side, off, turned } of trails.near(at, heading)) {
      if (off < BESIDE.from || off > BESIDE.to || turned > TURNED) continue;
      const key = `${what.id} ${side}`;
      if (!(here.get(key)?.off <= off)) here.set(key, { what, off });
    }
    for (const [key, { what, off }] of here) {
      let run = running.get(key);
      // 50 m without it are only a bend.
      if (!run || (index - run.last) * step > 50) running.set(key, (run = { what, first: index, offs: [] }));
      run.last = index;
      run.offs.push(off);
      if (!longest || run.last - run.first > longest.last - longest.first) longest = run;
    }
  });
  if (!longest || (longest.last - longest.first) * step < LONG) return null;
  const off = longest.offs.sort((a, b) => a - b)[longest.offs.length >> 1];
  return { id: longest.what.id, name: longest.what.name, off, length: (longest.last - longest.first) * step };
}

/** Whether two places are on the same path, as far as GPS can tell. */
const same = (a, b) =>
  between(a.heading, b.heading) <= 40 && Math.hypot(a.at[0] - b.at[0], a.at[1] - b.at[1]) * metres(a.at[1]) <= SAME;

/** Finds places near a place. */
class Near {
  #cells = new Map();
  add(place) {
    const id = cell(...place.at);
    if (!this.#cells.has(id)) this.#cells.set(id, []);
    this.#cells.get(id).push(place);
  }
  *of(place) {
    for (const id of around(...place.at)) for (const other of this.#cells.get(id) ?? []) if (same(place, other)) yield other;
  }
}

/** The places without those that come by ground again that was there before: on the way back, or in another line. */
function ground(stretches) {
  const near = new Near();
  const fresh = [];
  stretches.forEach((places, stretch) => {
    places.forEach((place, index) => {
      let again = false;
      // The last 100 m are always near.
      for (const other of near.of(place)) if (other.stretch !== stretch || index - other.index > 100 / STEP) again = true;
      if (again) return;
      const own = { ...place, stretch, index };
      near.add(own);
      fresh.push(own);
    });
  });
  return fresh;
}

/**
 * The stretches of all lines by where they are. Those that several lines show come first, then the long ones.
 *
 * @param {Map<unknown, { stretches: object[] }>} compared By line.
 * @returns Places with their `lines`, how many of them show the `same` stretch, the `length` of the ground in m, and `beside`.
 */
export function placesIn(compared) {
  const all = [...compared].flatMap(([line, { stretches }]) => stretches.map((stretch) => ({ ...stretch, line })));
  const near = new Near();
  all.forEach((stretch, index) => stretch.places.forEach((place) => near.add({ ...place, stretch: index })));

  const group = all.map((_, index) => index);
  const root = (index) => (group[index] === index ? index : (group[index] = root(group[index])));
  /** For each place of each stretch, the lines that come by there. */
  const by = all.map((stretch, index) => {
    const shared = new Map();
    const lines = stretch.places.map((place) => {
      const others = new Set([...near.of(place)].map((other) => other.stretch));
      others.delete(index);
      for (const other of others) shared.set(other, (shared.get(other) ?? 0) + stretch.step);
      return new Set([stretch.line, ...[...others].map((other) => all[other].line)]).size;
    });
    const enough = (other) => Math.min(SHARED, ((Math.min(stretch.places.length, all[other].places.length) - 1) * stretch.step) / 2);
    for (const [other, length] of shared) if (length >= enough(other)) group[root(other)] = root(index);
    return lines;
  });

  const groups = Map.groupBy(all.keys(), root);
  const places = [...groups.values()].map((indexes) => {
    const stretches = indexes.map((index) => all[index]);
    // Of the longest one, as a step is a little different in each.
    const length = ground(stretches.map(({ places }) => places)).length * STEP;
    // So many lines come by about 100 m of it.
    const counts = indexes.flatMap((index) => by[index].slice(1).map((lines) => [lines, all[index].step])).sort(([a], [b]) => b - a);
    let covered = 0;
    let most = 1;
    for (const [lines, step] of counts) {
      covered += step / lines;
      if (covered >= 90) {
        most = lines;
        break;
      }
    }
    return {
      lines: [...new Set(stretches.map(({ line }) => line))],
      same: most,
      length,
      beside: stretches.map(({ beside }) => beside).filter(Boolean).sort((a, b) => b.length - a.length)[0] ?? null,
      stretches: stretches.map(({ line, shown }) => ({ line, shown })),
    };
  });
  return places.sort((a, b) => b.same - a.same || b.length - a.length);
}
