// What this run knows: the lines that wait, only in memory, and what the comparison says about them.
import { randomInt } from "node:crypto";
import { inWords, Plain } from "../plain.js";
import { cellsOf, compare, metres, placesIn, placesOf, project, unproject, Ways } from "./compare.js";
import { makeDraft, saveDraft } from "./draft.js";
import { isIn } from "./maps.js";
import { fetchLines, finishAll } from "./storage.js";

/** m. Trails this near to a place are on its map, and those nearer than the second can be the one that it corrects. */
const [AROUND, CLOSE] = [3000, 300];

export class Session {
  /** What it is doing, for the page. Null once all is there. */
  doing = "Starting";
  problem = null;
  #storage;
  #maps;
  #drafts;
  #trails = [];
  /** By a number of this run. The page never hears the name of a line. */
  #lines = new Map();
  #results = new Map();
  #places = [];
  #uncompared = new Map();
  #unreadable = 0;
  #more = 0;

  constructor({ storage, maps, drafts, invented = false }) {
    this.invented = invented;
    this.#storage = storage;
    this.#maps = maps;
    this.#drafts = drafts;
  }

  /** Never throws: what went wrong is in `problem`. */
  async start() {
    try {
      this.doing = "Getting the lines";
      const { lines, unreadable, more } = await fetchLines(this.#storage, (done, of) => (this.doing = `Getting the lines: ${done} of ${of}`));
      [this.#unreadable, this.#more] = [unreadable, more];
      const names = [...lines.keys()];
      // Not in the order of the storage, which says nothing, but neither should the page.
      for (let number = 1; names.length; number += 1) {
        const [name] = names.splice(randomInt(names.length), 1);
        this.#lines.set(number, { name, pieces: lines.get(name) });
      }
      if (this.#lines.size) await this.#compareAll();
    } catch (error) {
      this.problem = inWords(error);
    }
    this.doing = null;
  }

  async #compareAll() {
    this.doing = "Getting the trails";
    await this.#maps.open();
    this.#trails = (await this.#maps.trails()).map((hike) => ({ ...hike, bbox: around(hike.lines.flat()) }));
    const cells = cellsOf([...this.#lines.values()].map(({ pieces }) => pieces));
    const [trails, base] = [new Ways(cells), new Ways(cells)];
    for (const { id, name, lines } of this.#trails) for (const line of lines) trails.add(line, { id, name });

    const byRegion = new Map();
    for (const [number, line] of this.#lines) {
      const places = placesOf(line.pieces);
      line.regions = this.#maps.regionsFor(places);
      for (const region of line.regions) {
        if (!byRegion.has(region)) byRegion.set(region, []);
        byRegion.get(region).push([number, places.filter((place) => isIn(place, region.bbox))]);
      }
    }
    for (const [region, wanted] of byRegion) {
      this.doing = `Getting the map of ${region.name}`;
      try {
        await this.#maps.openMap(region);
        for await (const way of this.#maps.ways(region.id, wanted.flatMap(([, places]) => places))) base.add(way, "base");
      } catch (error) {
        // Without it, nobody can say that something is on no map. The other regions go on.
        for (const [number] of wanted) this.#uncompared.set(number, inWords(error));
      }
    }
    this.doing = "Comparing";
    for (const [number, { pieces, regions }] of this.#lines) {
      if (this.#uncompared.has(number)) continue;
      const result = compare(pieces, trails, base);
      const isOutside = ({ places }) => places.some(({ at }) => !regions.some(({ bbox }) => isIn(unproject(at), bbox)));
      this.#results.set(number, { ...result, outside: result.stretches.some(isOutside) });
      // So that the page can load meanwhile.
      await new Promise((go) => setImmediate(go));
    }
    this.#group();
  }

  /** Again after lines are finished: what several showed may be shown by one now. */
  #group() {
    const before = new Map(this.#places.map((place) => [key(place), place.id]));
    let next = Math.max(0, ...before.values());
    this.#places = placesIn(this.#results).map((place) => {
      const all = place.stretches.flatMap(({ shown }) => shown);
      const outside = place.lines.some((number) => this.#results.get(number).outside);
      return { ...place, id: before.get(key(place)) ?? (next += 1), bbox: around(all), near: this.#nearest(all), outside };
    });
  }

  /** Our trails by how far they are from the places, in m, up to `AROUND`. */
  #nearest(places) {
    const box = around(places);
    const some = places.filter((_, index) => index % Math.ceil(places.length / 40) === 0).map(project);
    const near = [];
    for (const { id, name, bbox, lines } of this.#trails) {
      if (!touches(bbox, box, AROUND)) continue;
      let least = Infinity;
      for (const line of lines) {
        const points = line.map(project);
        for (const [x, y] of some) {
          const unit = metres(y);
          for (let index = 1; index < points.length; index += 1) least = Math.min(least, distance([x, y], points[index - 1], points[index]) * unit);
        }
      }
      if (least <= AROUND) near.push({ id, name, off: least });
    }
    return near.sort((a, b) => a.off - b.off);
  }

  get #nothingNew() {
    const lines = new Set(this.#results.keys());
    for (const place of this.#places) for (const number of place.lines) lines.delete(number);
    return [...lines];
  }

  /** For the list. No line is in it. */
  overview() {
    if (this.doing || this.problem) return { doing: this.doing, problem: this.problem };
    return {
      doing: null,
      problem: null,
      invented: this.invented,
      waiting: this.#lines.size,
      more: this.#more,
      unreadable: this.#unreadable,
      offline: Boolean(this.#maps.offline),
      nothingNew: this.#nothingNew,
      uncompared: [...Map.groupBy(this.#uncompared, ([, why]) => why)].map(([why, lines]) => ({ why, lines: lines.length })),
      places: this.#places.map(({ id, lines, same, length, beside, near, outside, bbox }) => ({
        id, lines, same, length, beside, outside, bbox, near: near[0] ? { name: near[0].name, off: near[0].off } : null,
      })),
      regions: this.#maps.index?.regions.filter(({ id }) => this.#maps.hasMap(id)).map(({ id, bbox }) => ({ id, bbox, zooms: this.#maps.zooms(id) })) ?? [],
    };
  }

  /** What the map of one place needs: only the stretches that are new, and a little of the lines around them. */
  place(id) {
    const place = this.#places.find((one) => one.id === id);
    if (!place) return null;
    return {
      stretches: place.stretches.map(({ shown }) => shown),
      each: place.lines.map((number) => this.#results.get(number).along),
      elsewhere: this.#elsewhere(place.lines, id),
      near: place.near.filter(({ off }) => off <= CLOSE).map(({ id, name }) => ({ id, name })),
      trails: this.#trails.filter(({ bbox }) => touches(bbox, place.bbox, AROUND)).map(({ id, name, lines }) => ({ id, name, lines })),
    };
  }

  /** How many other places these lines show. They go from there too when they are finished. */
  #elsewhere = (lines, id) => this.#places.filter((place) => place.id !== id && place.lines.some((number) => lines.includes(number))).length;

  /** Finishes exactly these lines. */
  async finish(numbers) {
    if (!Array.isArray(numbers) || !numbers.length || numbers.some((number) => !this.#results.has(number))) {
      throw new Plain("The lines have changed. Look again.");
    }
    const byName = new Map(numbers.map((number) => [this.#lines.get(number).name, number]));
    const { done, problems } = await finishAll([...byName.keys()], this.#storage);
    for (const name of done) {
      this.#lines.delete(byName.get(name));
      this.#results.delete(byName.get(name));
    }
    this.#group();
    return { finished: done.length, left: byName.size - done.length, problems };
  }

  async saveDraft(id, drawn) {
    const place = this.#places.find((one) => one.id === id);
    if (!place) throw new Plain("This place isn't there any more.");
    const rules = { hikes: new Set(this.#trails.map((hike) => hike.id)), several: place.same > 1, year: new Date().getFullYear() };
    return saveDraft(makeDraft(drawn, rules), this.#drafts);
  }

  attribution = () => this.#maps.attribution();
  hasMap = (id) => this.#maps.hasMap(id);
  tile = (...which) => this.#maps.tile(...which);
}

/** A place is the same one while the same lines show it there. */
const key = ({ lines, stretches }) => `${lines.join()} ${stretches[0].shown[0].join()}`;

function around(places) {
  const box = [Infinity, Infinity, -Infinity, -Infinity];
  for (const [lon, lat] of places) {
    if (lon < box[0]) box[0] = lon;
    if (lat < box[1]) box[1] = lat;
    if (lon > box[2]) box[2] = lon;
    if (lat > box[3]) box[3] = lat;
  }
  return box;
}

/** Whether two boxes are at most about so many metres apart. */
function touches(a, b, off) {
  const up = off / 111_000;
  const side = up / Math.cos((b[1] * Math.PI) / 180);
  return a[0] <= b[2] + side && a[2] >= b[0] - side && a[1] <= b[3] + up && a[3] >= b[1] - up;
}

function distance([x, y], a, b) {
  const length = (b[0] - a[0]) ** 2 + (b[1] - a[1]) ** 2;
  const t = length ? Math.max(0, Math.min(1, ((x - a[0]) * (b[0] - a[0]) + (y - a[1]) * (b[1] - a[1])) / length)) : 0;
  return Math.hypot(a[0] + t * (b[0] - a[0]) - x, a[1] + t * (b[1] - a[1]) - y);
}
