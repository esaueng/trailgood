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
  const ways = new Ways(cellsOf([pieces]));
  trails.forEach((line, id) => ways.add(line, { id, name: `Trail ${id}` }));
  base.forEach((line) => ways.add(line));
  return compare(pieces, ways);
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

/** Trails side by side, 2 km long, as in a dense network. */
const legs = (apart, count = 60) => Array.from({ length: count }, (_, index) => way([-1000, (index - count / 2) * apart], [1000, (index - count / 2) * apart]));

test("whoever crosses one trail after another at an angle is on none of them", () => {
  for (const apart of [30, 45, 60, 80, 100]) {
    for (const degrees of [20, 30, 45, 60, 70]) {
      const [x, y] = [600 * Math.cos((degrees * Math.PI) / 180), 600 * Math.sin((degrees * Math.PI) / 180)];
      for (const kind of ["trails", "base"]) {
        for (const seed of [1, 2, 3]) {
          const { along, stretches } = look([noisy(way([-x, -y], [x, y]), seed)], { [kind]: legs(apart) });
          const what = `${kind}, ${apart} m apart, ${degrees} degrees, ${seed}: ${JSON.stringify(along)}`;
          assert.ok(stretches.length > 0 && along.neither > 600, what);
        }
      }
    }
  }
  // The same where our trails and those of the base map take turns.
  const mixed = legs(60);
  assert.ok(look([noisy(way([-500, -290], [500, 290]), 1)], { trails: mixed.filter((_, index) => index % 2), base: mixed.filter((_, index) => !(index % 2)) }).along.neither > 1000);
});

/** 2 km long trails side by side, `apart` m from each other and `degrees` to the north of east, over a strip 1 km wide. */
const sloping = (degrees, apart) => {
  const count = Math.round(1000 / apart);
  const [x, y] = [Math.cos((degrees * Math.PI) / 180), Math.sin((degrees * Math.PI) / 180)];
  return Array.from({ length: count }, (_, index) => {
    const off = (index - count / 2) * apart;
    return way([-1000 * x - off * y, -1000 * y + off * x], [1000 * x - off * y, 1000 * y + off * x]);
  });
};
const straight = way([-600, 0], [600, 0]);

test("whoever walks straight through a net of trails is on none, however near they are", () => {
  // The match could go zigzag, from one crossing to the next. Both at once, or only trails that lead the same way.
  const nets = [20, 30, 40, 60].flatMap((apart) => [30, 40].map((degrees) => [`${apart} m, ${degrees} degrees, crossing`, [...sloping(degrees, apart), ...sloping(-degrees, apart)]]));
  for (const degrees of [30, 45]) nets.push([`10 m, ${degrees} degrees`, sloping(degrees, 10)]);
  for (const [what, net] of nets) {
    for (const [kind, off] of [["trails", 0], ["trails", 2], ["trails", 5], ["base", 2]]) {
      const { along } = look([noisy(straight, 1, off)], { [kind]: net });
      assert.ok(along.neither > 1100, `${what}, ${kind}, ${off} m: ${JSON.stringify(along)}`);
    }
  }
  // Also a short line, and only as far as the net goes: the trail that leads there stays known.
  assert.equal(look([noisy(way([-90, 0], [90, 0]), 1, 2)], { trails: [...sloping(30, 40), ...sloping(-30, 40)] }).stretches.length, 1);
  const net = [...sloping(30, 40), ...sloping(-30, 40)];
  const { along } = look([noisy(way([-2600, 0], [600, 0]), 1, 2)], { trails: [way([-2600, 0], [-1000, 0]), ...net] });
  assert.ok(along.trails > 1500 && along.neither > 1100, JSON.stringify(along));
});

test("whoever turns with the trails of a net is on them", () => {
  const net = [...sloping(30, 40), ...sloping(-30, 40)];
  const [x, y] = [Math.cos(Math.PI / 6), Math.sin(Math.PI / 6)];
  // 200 m along one, then 200 m along the one that crosses it there. Every 40 m of it there is another one.
  const zigzag = Array.from({ length: 7 }, (_, index) => [index * 200 * x - 600 * x, index % 2 ? 200 * y : 0]);
  for (const seed of seeds) {
    for (const kind of ["trails", "base"]) assert.deepEqual(look([noisy(way(...zigzag), seed, 5)], { [kind]: net }).stretches, [], `${seed}`);
  }
});

test("a match that turns off at one junction after another is nobody who follows a trail", () => {
  // GPS that drifts slowly from side to side really runs along the legs of the net, so no direction gives it away.
  const drifting = (wide, long, end = 300) => sent(way(...Array.from({ length: (end + 300) / 5 + 1 }, (_, index) => [5 * index - 300, wide * Math.sin((2 * Math.PI * 5 * index) / long)])));
  for (const [wide, long, degrees, apart] of [[9, 120, 30, 40], [12, 160, 30, 50], [14, 180, 30, 60], [8, 110, 25, 40]]) {
    for (const kind of ["trails", "base"]) {
      const { along, stretches } = look([drifting(wide, long)], { [kind]: [...sloping(degrees, apart), ...sloping(-degrees, apart)] });
      assert.ok(stretches.length === 1 && along.neither > 450, `${wide} m, ${long} m, ${degrees} degrees, ${apart} m, ${kind}: ${JSON.stringify(along)}`);
    }
  }
});

test("bends of one way are no turns at a junction, also where others cross it or the map cuts it", () => {
  // 40 m legs with a right angle at each end, which is a turn every 40 m, and trails that go on straight there.
  const steps = Array.from({ length: 24 }, (_, index) => [Math.ceil(index / 2) * 40, Math.floor(index / 2) * 40]);
  const others = [0, 3, 6, 9].flatMap((index) => [way([index * 40 - 300, index * 40], [index * 40 + 300, index * 40]), way([index * 40, index * 40 - 300], [index * 40, index * 40 + 300])]);
  const cuts = [0, 5, 11, 17].map((begin) => way(...steps.slice(begin, begin + 7)));
  for (const seed of seeds) {
    const line = [noisy(way(...steps), seed, 3)];
    for (const world of [{ trails: [way(...steps), ...others] }, { base: [way(...steps), ...others] }, { base: [...cuts, ...others] }, { trails: [way(...steps)], base: [shifted(way(...steps), 5), ...others] }]) {
      assert.deepEqual(look(line, world).stretches, [], `${seed}`);
    }
  }
  // Three turns at junctions are a person who knows the way, and so are rounds of the campground with one every 90 m.
  const blocks = [0, 90, 180, 270].flatMap((off) => [way([off, -500], [off, 500]), way([-500, off], [500, off])]);
  for (const seed of seeds) {
    for (const line of [way([-400, 0], [0, 0], [0, 90], [90, 90], [90, 500]), way([-400, 0], [90, 0], [90, 90], [0, 90], [0, 0], [90, 0], [90, 90], [0, 90], [0, 500])]) {
      assert.deepEqual(look([noisy(line, seed, 3)], { trails: blocks }).stretches, [], `${seed}`);
    }
  }
});

test("where trails are close and lead nearly the same way, GPS can't tell, and it is a known one", () => {
  for (const seed of seeds) {
    for (const net of [sloping(10, 10), [...sloping(10, 30), ...sloping(-10, 30)]]) assert.deepEqual(look([noisy(straight, seed, 5)], { trails: net }).stretches, []);
  }
});

test("whoever hops from one trail to the next is on none of them", () => {
  for (const apart of [40, 60, 100]) {
    // 80 m along one, across to the next, 80 m along that.
    const hops = Array.from({ length: 10 }, (_, index) => [[index * 80 - 400, index * apart - 200], [index * 80 - 320, index * apart - 200]]).flat();
    for (const kind of ["trails", "base"]) {
      for (const seed of [1, 2, 3]) {
        const { along, stretches } = look([noisy(way(...hops), seed)], { [kind]: legs(apart) });
        assert.ok(stretches.length > 0 && along.neither > 700, `${kind}, ${apart} m, ${seed}: ${JSON.stringify(along)}`);
      }
    }
  }
});

test("whoever follows the switchbacks is on the trail, whoever goes straight up is not", () => {
  for (const apart of [25, 40, 60]) {
    for (const long of [80, 150, 300]) {
      const back = Array.from({ length: 12 }, (_, index) => [[index % 2 ? long : 0, index * apart], [index % 2 ? 0 : long, index * apart + apart * 0.2]]).flat();
      for (const seed of seeds) {
        for (const kind of ["trails", "base"]) {
          assert.deepEqual(look([noisy(way(...back), seed, 5)], { [kind]: [way(...back)] }).stretches, [], `${apart} m, ${long} m, ${seed}`);
        }
      }
      const straight = look([noisy(way([long / 2, -200], [long / 2, 12 * apart + 200]), 1)], { trails: [way(...back)] });
      assert.ok(straight.along.neither > 12 * apart, JSON.stringify(straight.along));
    }
  }
});

test("a trail goes on in the next one, at a junction and where a map cuts it", () => {
  const pieces = [way([0, 0], [400, 0]), way([400, 0], [700, 300]), way([706, 305], [700, 800]), way([700, 795], [300, 1100])];
  const crossing = [way([400, -500], [400, 500]), way([300, 300], [1200, 300])];
  for (const seed of seeds) {
    const line = [noisy(way([0, 0], [400, 0], [700, 300], [700, 800], [300, 1100]), seed)];
    for (const world of [{ trails: [...pieces, ...crossing] }, { base: [...pieces, ...crossing] }, { trails: [pieces[0], pieces[2], ...crossing], base: [pieces[1], pieces[3]] }]) {
      assert.deepEqual(look(line, world).stretches, [], `${seed}`);
    }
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
    // A look at the lake and back again is walked for 160 m, but is only 80 m of ground.
    const spur = [...way([-800, 0], [0, 0], [0, 80], [0, 0], [800, 0])];
    assert.deepEqual(look([noisy(spur, seed)], { trails: [way([-800, 0], [800, 0])] }).stretches, []);
  }
});

test("a few steps aside, or GPS under a roof of leaves, are nothing new", () => {
  const trail = way([0, 0], [2000, 0]);
  const aside = way([0, 0], [900, 0], [930, 45], [970, 45], [1000, 0], [2000, 0]);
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
  assert.deepEqual(look([sent(way([0, 0], [0, 100])), sent(way([500, 0], [500, 140]))], {}).stretches, []);
  assert.equal(look([[[44.5, -84.7], [44.5, -84.7], [44.504, -84.7]]], {}).stretches.length, 1);
  assert.deepEqual(look([[[44.5, -84.7], [44.5, -84.7]]], {}).stretches, []);
});

test("the longest line that can be sent is quick", () => {
  const line = Array.from({ length: 20_000 }, (_, index) => [44 + index * 0.00005, Number((-84.7 + Math.sin(index / 300) * 0.002).toFixed(5))]);
  const start = performance.now();
  look([line], {});
  assert.ok(performance.now() - start < 5000);
});
