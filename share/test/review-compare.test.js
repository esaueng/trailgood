// What the review page says about a line, with invented trails and the noise of GPS.
import assert from "node:assert/strict";
import { test } from "node:test";
import { cellsOf, compare, placesIn, Ways } from "../review/compare.js";
import { dice, shifted, walk } from "../review/invented.js";
import { sent, way } from "./review-world.js";

const seeds = [1, 2, 3, 4, 5, 6, 7, 8];
const noisy = (line, seed, off = 7) => walk(line, { random: dice(seed), off });
/** `trails` and `base` are lines. Trails have their place in the list as id. */
const look = (pieces, { trails = [], base = [] }) => {
  const cells = cellsOf([pieces]);
  const [ours, map] = [new Ways(cells), new Ways(cells)];
  trails.forEach((line, id) => ours.add(line, { id, name: `Trail ${id}` }));
  base.forEach((line) => map.add(line, "base"));
  return compare(pieces, ours, map);
};
const about = (value, wanted, by) => assert.ok(Math.abs(value - wanted) <= by, `${value} is not about ${wanted}`);
const places = (world, ...lines) => placesIn(new Map(lines.map((pieces, index) => [index, look(pieces, world)])));

const bent = way([0, 0], [400, 60], [700, 300], [900, 700], [1400, 900], [2000, 800]);

// `off` is to each side, so 9 m is up to about 25 m in all.
test("a walk along our trail has nothing new, also with GPS that is far off", () => {
  for (const off of [5, 7, 9]) {
    for (const seed of seeds) {
      const { along, stretches } = look([noisy(bent, seed, off)], { trails: [bent] });
      assert.deepEqual(stretches, [], `${off} m, ${seed}`);
      about(along.trails, 2450, 500);
      assert.equal(along.base, 0);
    }
  }
});

test("our trail comes before the same path on the base map, and a road only there is no news", () => {
  const { along, stretches } = look([noisy(bent, 1)], { trails: [bent], base: [shifted(bent, 4)] });
  assert.ok(along.trails > 1800 && along.base < 300, JSON.stringify(along));
  assert.deepEqual(stretches, []);
  const road = look([noisy(bent, 1)], { base: [bent] });
  assert.deepEqual(road.stretches, []);
  about(road.along.base, 2450, 500);
});

test("a path that no map has is found, with about its length", () => {
  const trail = way([-1500, 0], [1500, 0]);
  const path = way([0, 0], [100, 300], [50, 700], [300, 1100]);
  for (const seed of seeds) {
    const { along, stretches } = look([noisy([...way([-1000, 0]), ...path], seed)], { trails: [trail] });
    assert.equal(stretches.length, 1);
    about(along.neither, 1200, 250);
    about(along.trails, 1000, 250);
    assert.equal(stretches[0].beside, null);
    // Shown is that stretch with a little more, not the whole line.
    const west = Math.min(...stretches[0].shown.map(([lon]) => lon));
    assert.ok(west > way([-300, 0])[0][0], "shows more than it has to");
  }
});

test("crossing a trail isn't following it", () => {
  const line = way([0, 0], [2000, 0]);
  const crossing = [300, 600, 900, 1200, 1500].map((x, index) => way([x - 400 * Math.cos(1.6 - index / 4), -400 * Math.sin(1.6 - index / 4)], [x + 400 * Math.cos(1.6 - index / 4), 400 * Math.sin(1.6 - index / 4)]));
  for (const seed of seeds) {
    const { along, stretches } = look([noisy(line, seed)], { trails: crossing.slice(0, 3), base: crossing.slice(3) });
    assert.equal(stretches.length, 1, `${seed}`);
    about(along.neither, 2100, 250);
    assert.equal(along.trails + along.base, 0);
    assert.equal(stretches[0].beside, null);
  }
});

test("paths across the way don't add up to one along it", () => {
  // As between the loops of a campground: one of them is always near.
  const across = Array.from({ length: 41 }, (_, index) => way([index * 30, -200], [index * 30, 200]));
  for (const seed of seeds) {
    const { along, stretches } = look([noisy(way([0, 0], [1200, 0]), seed)], { trails: across });
    assert.equal(stretches.length, 1);
    assert.ok(along.neither > 1100, JSON.stringify(along));
  }
});

test("of two that run side by side it takes the one that was walked", () => {
  const trail = way([0, 0], [1500, 0]);
  const road = way([0, 60], [1500, 60]);
  for (const seed of seeds) {
    const onRoad = look([noisy(road, seed)], { trails: [trail], base: [road] });
    assert.ok(onRoad.along.base > 1200 && onRoad.along.trails < 200, JSON.stringify(onRoad.along));
    assert.deepEqual(onRoad.stretches, []);
    const onTrail = look([noisy(trail, seed)], { trails: [trail], base: [road] });
    assert.ok(onTrail.along.trails > 1200 && onTrail.along.base < 200, JSON.stringify(onTrail.along));
  }
});

test("there and back is one line over one stretch of ground", () => {
  const path = way([0, 0], [0, 800]);
  for (const seed of seeds) {
    const line = [noisy([...path, ...path.toReversed()], seed)];
    assert.ok(look(line, {}).along.neither > 1500);
    const [place, ...others] = places({}, line);
    assert.deepEqual(others, []);
    assert.deepEqual([place.lines, place.same], [[0], 1]);
    about(place.length, 800, 150);
    // A look at the lake and back again is walked for 240 m, but is only 120 m of ground.
    const spur = [...way([-800, 0], [0, 0], [0, 120], [0, 0], [800, 0])];
    assert.deepEqual(look([noisy(spur, seed)], { trails: [way([-800, 0], [800, 0])] }).stretches, []);
  }
});

test("a few steps aside, or GPS under a roof of leaves, are nothing new", () => {
  const trail = way([0, 0], [2000, 0]);
  const aside = way([0, 0], [900, 0], [930, 45], [1010, 45], [1040, 0], [2000, 0]);
  for (const seed of seeds) assert.deepEqual(look([noisy(aside, seed)], { trails: [trail] }).stretches, []);
});

test("a line beside our trail, clearly off it, is pointed out", () => {
  const trail = bent;
  for (const seed of seeds) {
    const { stretches } = look([noisy(shifted(trail, 50), seed)], { trails: [trail] });
    assert.equal(stretches.length, 1);
    const { beside } = stretches[0];
    assert.deepEqual([beside.id, beside.name], [0, "Trail 0"]);
    about(beside.off, 50, 12);
    assert.ok(beside.length > 1500);
    // Where a road is, it was the road.
    assert.deepEqual(look([noisy(shifted(trail, 50), seed)], { trails: [trail], base: [shifted(trail, 50)] }).stretches, []);
  }
  // Too short for that, or one side and then the other.
  assert.equal(look([noisy(way([0, 700], [0, 50], [200, 50], [200, 700]), 1)], { trails: [way([0, 0], [1000, 0])] }).stretches[0].beside, null);
  assert.equal(look([noisy(way([0, 220], [440, -220]), 1)], { trails: [way([0, 0], [440, 0])] }).stretches[0].beside, null);
});

test("several lines over one stretch are one place, and come first", () => {
  const long = way([2000, 0], [2000, 1900]);
  const path = way([0, 0], [150, 400], [0, 900]);
  const found = places({}, [noisy(long, 1)], [noisy(path, 2)], [noisy(path.toReversed(), 3)], [noisy(path, 4)]);
  assert.deepEqual(found.map(({ lines, same }) => [lines.toSorted(), same]), [[[1, 2, 3], 3], [[0], 1]]);
  about(found[0].length, 950, 200);
  about(found[1].length, 1900, 200);
});

test("lines that only follow one another don't all show the same stretch", () => {
  const part = (from, to) => [noisy(way([0, from], [0, to]), from + 9)];
  const [place, ...others] = places({}, part(0, 1000), part(700, 1700), part(1400, 2400));
  assert.deepEqual(others, []);
  assert.deepEqual([place.lines.length, place.same], [3, 2]);
  about(place.length, 2400, 300);
  // Two paths that cross, or start at the same place, are two places.
  assert.equal(places({}, [noisy(way([0, 0], [800, 0]), 1)], [noisy(way([400, -400], [400, 400]), 2)]).length, 2);
  assert.equal(places({}, [noisy(way([0, 0], [800, 0]), 1)], [noisy(way([0, 0], [500, 500]), 2)]).length, 2);
});

test("each piece is for itself, and one line stays one line", () => {
  const path = way([0, 0], [0, 900]);
  const [place, ...others] = places({}, [noisy(path, 1), noisy(path.toReversed(), 2)]);
  assert.deepEqual([others, place.lines, place.same], [[], [0], 1]);
  // Nothing is made up between two pieces.
  const trail = way([0, 0], [600, 0]);
  const far = way([3000, 0], [3600, 0]);
  assert.deepEqual(look([sent(trail), sent(far)], { trails: [trail, far] }).stretches, []);
  // Crumbs, and the shortest that can be sent.
  assert.deepEqual(look([sent(way([0, 0], [0, 100])), sent(way([500, 0], [500, 150]))], {}).stretches, []);
  assert.equal(look([[[44.5, -84.7], [44.5, -84.7], [44.504, -84.7]]], {}).stretches.length, 1);
  assert.deepEqual(look([[[44.5, -84.7], [44.5, -84.7]]], {}).stretches, []);
});

test("the longest line that can be sent is quick", () => {
  const line = Array.from({ length: 20_000 }, (_, index) => [44 + index * 0.00005, Number((-84.7 + Math.sin(index / 300) * 0.002).toFixed(5))]);
  const start = performance.now();
  look([line], {});
  assert.ok(performance.now() - start < 5000);
});
