// Says of each stretch of a sent line whether it goes along a trail we have, along a path or road of the base map, or along
// neither. Works on plain numbers and knows nothing of where they are from. All of it is about: GPS is off by 5 to 25 m, more
// under trees.
//
// Our trails and the paths of the base map are one net of places, each joined to those next to it. Every 10 m of a line are
// compared with the places near it that lead the same way, and what the line follows is chosen for all of it at once. Being off
// costs. So does moving along the net by more or less than the walker did, and getting onto the net or off it costs the most.
// So what a line follows hangs together: whoever crosses one trail after another is on none of them, although one is always
// near, and whoever is off for a few steps hasn't left it.
//
// Where many trails cross, a match can zigzag from one to the next under somebody who walks straight on. So the direction is
// looked at over a longer stretch too, and a match that turns off left and right at one junction after another isn't one: GPS
// that drifts from side to side really runs along such a zigzag. This has a limit: where ways are so close that one is always
// within reach of GPS, and lead less than about 20 to 25 degrees away from the walk, nobody can tell, and it counts as along them.
// Up to about 30 degrees, GPS that drifts in step with a net can do the same, with fewer turns than the rule needs.

const EARTH = 6_378_137;
const TURN = Math.PI / 180;

/** m, between two places on a line that are compared. */
const STEP = 10;
/** m, ahead and behind, for the direction. Shorter, and GPS decides it. */
const REACH = 30;
/** m, the same for a longer look, in which GPS weighs less. In a bend the shorter one is right, so a step is only turned if both say so. */
const FURTHER = 60;
/** Whoever is turned by more than so many degrees for more than half of so many m isn't following it, however near it is. */
const [ACROSS, WINDOW] = [20, 200];
/**
 * So many turns from one way onto another, left and right by turns, of at least so many degrees each, within so many m, are more
 * than a person makes. The net is so close there that the match follows every drift of GPS to one side and back.
 */
const [TURNS, SHARP, WITHIN] = [4, 40, 300];
/** m. Turns nearer to each other than this are one: in a corner, the match can flicker between the ways that meet there. */
const CORNER = 25;
/** Off by this many m, or by this many degrees, costs a half. So does moving this many m more or less than the walker. */
const [OFF, TURNED, SLIPPED] = [15, 30, 12];
/** What following nothing costs, for each step. As much as being 23 m off a trail that leads the same way. */
const NOTHING = 1.15;
/** The wrong direction never costs more: in a sharp bend it is wrong for a few steps. */
const MOST = 4;
/** m. Further off, nobody follows it. */
const FAR = 42;
/** What it costs to get onto a trail or off it, and to go on from our trail on the base map or back. */
const [CHANGE, SWAP] = [13, 0.5];
/** Where a trail of ours is on the base map too, the line is on ours. */
const NOT_OURS = 0.3;
/** m, between two places of the net along a trail. Places of two trails this near to each other are one, if both lead the same way. */
const [MESH, ONE] = [8, 4];
/** m. Places of the net this near to each other are joined: at a junction, or where a map cuts a path. */
const JOINED = 12;
/** m. Nobody gets further along the net in one step: that would cost more than leaving it. */
const FURTHEST = 80;
/**
 * m. A shorter stretch along nothing is GPS, or a few steps aside. The first steps away from a trail still count as on it, so
 * a path has to be about 50 m longer to be found.
 */
export const SHORTEST = 150;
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
/** The same for the net, where most of what is looked for is much nearer. */
const FINE = 40;
/** A number for a square, as there are many. `size` is how wide it is. */
const cell = (x, y, size = CELL) => (Math.floor(x / size) + 2 ** 21) * 2 ** 22 + Math.floor(y / size) + 2 ** 21;
function* around(x, y, size = CELL, rings = 1) {
  for (let dx = -rings; dx <= rings; dx += 1) for (let dy = -rings; dy <= rings; dy += 1) yield cell(x + dx * size, y + dy * size, size);
}

/** Degrees between two directions, whichever way each is walked: 0 to 90. */
function between(a, b) {
  const turn = Math.abs(a - b) % 180;
  return Math.min(turn, 180 - turn);
}
const direction = ([x1, y1], [x2, y2]) => Math.atan2(y2 - y1, x2 - x1) / TURN;

/** Our trails and the paths and roads of the base map, as one net. Only what is in `cells` is kept, as a region has a million. */
export class Ways {
  #cells;
  #box = [Infinity, Infinity, -Infinity, -Infinity];
  #found = new Map();
  #reached = new Map();

  constructor(cells) {
    this.#cells = cells;
    for (const id of cells) {
      const [x, y] = [Math.floor(id / 2 ** 22) - 2 ** 21, (id % 2 ** 22) - 2 ** 21];
      this.#box = [Math.min(this.#box[0], x), Math.min(this.#box[1], y), Math.max(this.#box[2], x + 1), Math.max(this.#box[3], y + 1)];
    }
    this.#box = this.#box.map((side) => side * CELL);
  }

  /** `line` is `[lon, lat]`s. `trail` has the `id` and `name` of one of ours, and is left out for the base map. */
  add(line, trail) {
    const points = line.map(project);
    const [west, south, east, north] = this.#box;
    if (points.every(([x]) => x < west) || points.every(([x]) => x > east) || points.every(([, y]) => y < south) || points.every(([, y]) => y > north)) return;
    const along = lengths(points);
    const unit = metres(points[0][1]);
    const count = Math.max(1, Math.ceil((along.at(-1) * unit) / MESH));
    let before = null;
    for (let index = 0; index <= count; index += 1) {
      const here = (along.at(-1) * index) / count;
      const place = at(points, along, here);
      if (!this.#cells.has(cell(...place))) {
        before = null;
        continue;
      }
      const heading = direction(at(points, along, here - REACH / unit), at(points, along, here + REACH / unit));
      const node = this.#node(place, heading);
      if (trail && !node.trails.some(({ id }) => id === trail.id)) node.trails.push(trail);
      if (before && before !== node) {
        join(before, node);
        before.own.add(node);
        node.own.add(before);
      }
      before = node;
    }
  }

  #node(place, heading) {
    const near = [...this.#within(place, JOINED)];
    const [same] = near.filter(({ node, off }) => off <= ONE && between(node.heading, heading) <= 20).sort((a, b) => a.off - b.off);
    if (same) return same.node;
    const node = { at: place, heading, trails: [], joined: new Map(), own: new Set() };
    for (const { node: other } of near) join(node, other);
    const id = cell(...place, FINE);
    if (!this.#found.has(id)) this.#found.set(id, []);
    this.#found.get(id).push(node);
    return node;
  }

  *#within([x, y], most) {
    const unit = metres(y);
    for (const id of around(x, y, FINE, Math.ceil(most / unit / FINE))) {
      for (const node of this.#found.get(id) ?? []) {
        const off = Math.hypot(node.at[0] - x, node.at[1] - y) * unit;
        if (off <= most) yield { node, off };
      }
    }
  }

  /** The places of the net near this one: how far off, in m, on which side of `heading`, and how many degrees they are turned. */
  *near(place, heading, most) {
    for (const { node, off } of this.#within(place, most)) {
      const side = Math.sign(Math.cos(heading * TURN) * (node.at[1] - place[1]) - Math.sin(heading * TURN) * (node.at[0] - place[0]));
      yield { node, off, side, turned: between(node.heading, heading) };
    }
  }

  /** Where one can get from here along the net, and how many m that is. */
  reached(from) {
    const known = this.#reached.get(from);
    if (known) return known;
    const reached = new Map([[from, 0]]);
    // The nearest first. There are few, so a sorted list is enough.
    const left = [[0, from]];
    while (left.length) {
      const [far, node] = left.shift();
      if (far > reached.get(node)) continue;
      for (const [next, length] of node.joined) {
        const sum = far + length;
        if (sum > FURTHEST || sum >= (reached.get(next) ?? Infinity)) continue;
        reached.set(next, sum);
        let index = left.length;
        while (index && left[index - 1][0] > sum) index -= 1;
        left.splice(index, 0, [sum, next]);
      }
    }
    this.#reached.set(from, reached);
    return reached;
  }
}

/** The direction of a way as it is walked at a place of the line, and not the other way round. */
const walked = (node, place) => node.heading + (Math.cos((node.heading - place.heading) * TURN) < 0 ? 180 : 0);

/**
 * Whether going from one place of the net to the next is a turn at a junction. It isn't where the way itself leads there, however
 * sharp its bend is, nor where the other way leads on like this one, as where a map cuts a path or has it twice.
 */
function isTurn(from, to, far) {
  const along = new Map([[from, 0]]);
  // A map goes on with what is added to it meanwhile.
  for (const [node, sum] of along) {
    if (node === to || between(node.heading, to.heading) < SHARP) return false;
    for (const next of node.own) if (!along.has(next) && sum + node.joined.get(next) <= far + JOINED) along.set(next, sum + node.joined.get(next));
  }
  return true;
}

function join(a, b) {
  const length = Math.hypot(a.at[0] - b.at[0], a.at[1] - b.at[1]) * metres(a.at[1]);
  a.joined.set(b, length);
  b.joined.set(a, length);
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
  return {
    along,
    // m
    step: step * unit,
    places: Array.from({ length: count + 1 }, (_, index) => {
      const here = index * step;
      const over = (reach) => direction(at(points, along, here - reach / unit), at(points, along, here + reach / unit));
      return { at: at(points, along, here), along: here, heading: over(REACH), further: over(FURTHER) };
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

const square = (number) => number ** 2 / 2;

/** For each step the place of the net that the line follows there, or null for nothing, by what costs the least along the whole piece. */
function follow(places, ways, step) {
  // What it has cost so far to be there, and the step before.
  let nothing = { sum: 0, node: null, before: null };
  let on = [];
  places.forEach(({ at, heading }, index) => {
    const costs = new Map();
    for (const { node, off, turned } of ways.near(at, heading, FAR)) {
      costs.set(node, square(off / OFF) + Math.min(MOST, square(turned / TURNED)) + (node.trails.length ? 0 : NOT_OURS));
    }
    const best = on.reduce((least, one) => (one.sum < least.sum ? one : least), nothing);
    const next = new Map();
    const consider = (node, sum, before) => {
      if (!(next.get(node)?.sum <= sum)) next.set(node, { sum, node, before });
    };
    for (const [node, own] of costs) consider(node, nothing.sum + (index ? CHANGE : 0) + own, index ? nothing : null);
    for (const one of on) {
      // Leaving it and coming back is less.
      if (one.sum > best.sum + 2 * CHANGE + NOTHING) continue;
      for (const [node, far] of ways.reached(one.node)) {
        const own = costs.get(node);
        if (own === undefined) continue;
        const swap = Boolean(node.trails.length) === Boolean(one.node.trails.length) ? 0 : SWAP;
        consider(node, one.sum + own + swap + square((far - step) / SLIPPED), one);
      }
    }
    const left = nothing.sum <= best.sum + CHANGE ? nothing : best;
    nothing = { sum: left.sum + (left === nothing ? 0 : CHANGE) + NOTHING, node: null, before: index ? left : null };
    on = [...next.values()];
  });
  const states = [];
  for (let one = on.reduce((least, other) => (other.sum < least.sum ? other : least), nothing); one; one = one.before) states.push(one.node);
  return states.reverse();
}

/** The same without the stretches that are walked at an angle to what they are said to follow, or that turn off all the time. */
function steady(nodes, places, ways, step) {
  const across = nodes.map((node, index) => node !== null && Math.min(between(node.heading, places[index].heading), between(node.heading, places[index].further)) > ACROSS);
  const window = Math.min(nodes.length, Math.round(WINDOW / step));
  const kept = [...nodes];
  let count = 0;
  across.forEach((isAcross, last) => {
    count += isAcross - (across[last - window] ?? false);
    if (last < window - 1 || count <= window / 2) return;
    // From the first that is turned to the last, so that what comes before and after stays.
    kept.fill(null, across.indexOf(true, last - window + 1), across.lastIndexOf(true, last) + 1);
  });
  // The turns since two went to the same side.
  let turns = [];
  nodes.forEach((node, index) => {
    const before = nodes[index - 1];
    if (!node || !before || node === before || (index - turns.at(-1)?.index) * step < CORNER) return;
    if (!isTurn(before, node, ways.reached(before).get(node))) return;
    const side = Math.sign(Math.sin((walked(node, places[index]) - walked(before, places[index - 1])) * TURN));
    if (turns.at(-1)?.side === side) turns = [];
    turns.push({ index, side });
    const first = turns.at(-TURNS)?.index;
    if ((index - first) * step <= WITHIN) kept.fill(null, first, index);
  });
  return kept;
}

/**
 * What one line shows.
 *
 * @param {[number, number][][]} pieces As sent, `[lat, lon]`.
 * @param {Ways} ways Our trails, and the paths and roads of the base map.
 * @returns How many metres go along our trails, along the base map and along neither, and the `stretches` along neither.
 */
export function compare(pieces, ways) {
  const along = { trails: 0, base: 0, neither: 0 };
  const stretches = [];
  for (const piece of pieces) {
    const { places, along: lengthsOf, step } = steps(piece);
    const states = steady(follow(places, ways, step), places, ways, step).map((node) => (node ? (node.trails.length ? "trails" : "base") : "neither"));
    for (let begin = 0; begin < states.length; ) {
      let end = begin;
      while (states[end + 1] === states[begin]) end += 1;
      const length = (end - begin) * step;
      if (states[begin] !== "neither") along[states[begin]] += length;
      else {
        const own = places.slice(begin, end + 1);
        // There and back is one stretch of ground.
        if (length >= SHORTEST && ground([own]).length * step >= SHORTEST) {
          along.neither += length;
          stretches.push({ places: own, step, beside: beside(own, step, ways), shown: cut(piece, lengthsOf, own, step) });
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
function beside(places, step, ways) {
  // By trail and side: since when, until when, and how far off.
  const running = new Map();
  let longest = null;
  places.forEach(({ at, heading }, index) => {
    const here = new Map();
    for (const { node, side, off, turned } of ways.near(at, heading, BESIDE.to)) {
      if (off < BESIDE.from || turned > TURNED) continue;
      for (const trail of node.trails) {
        const key = `${trail.id} ${side}`;
        if (!(here.get(key)?.off <= off)) here.set(key, { what: trail, off });
      }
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
