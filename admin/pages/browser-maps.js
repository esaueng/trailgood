// The maps of ../../share/review for the browser: trails as whole files, and base maps in pieces that are all of one size (../README.md,
// "Maps").
import { RegionMaps } from "../../share/review/regions.js";
import { Plain } from "../../share/plain.js";
import { digits } from "../files.js";
import { PIECE } from "../maps/piece.js";
import { ask } from "./ask.js";
import { openIndex, unpacked, whole } from "./public-files.js";

/** Pieces that stay in memory. */
const KEPT = 96;
/** Degrees. A trail a little outside of the area can be beside a line that is inside. */
const MARGIN = [0.045, 0.03];

export class BrowserMaps extends RegionMaps {
  offline = false;
  #keys;

  /** `keys` are for tests. */
  constructor({ keys } = {}) {
    super();
    this.#keys = keys;
  }

  async open() {
    this.index ??= await openIndex("index", this.#keys);
  }

  /** Only those around the places. All of them are 11 MB, which is much on a phone. */
  trailRegions = (places) =>
    this.index.regions.filter(({ bbox: [west, south, east, north] }) =>
      places.some(([lon, lat]) => lon >= west - MARGIN[0] && lon <= east + MARGIN[0] && lat >= south - MARGIN[1] && lat <= north + MARGIN[1]));

  async trailsOf(region) {
    this.tell(`Getting the trails of ${region.name}`);
    return unpacked(await whole(region.trails));
  }

  attribution = async () => new TextDecoder().decode(await whole(this.index.attribution));

  async source({ name, basemap }) {
    /** The last piece begins earlier and has some of the one before, as all are of one size. */
    const begins = (number) => Math.min(number * PIECE, Math.max(0, basemap.bytes - PIECE));
    /** Those asked for last are at the end. */
    const pieces = new Map();
    const piece = (number) => {
      const known = pieces.get(number);
      const one = known ?? this.#piece(basemap, begins(number)).catch((error) => {
        // Asked for again the next time.
        pieces.delete(number);
        throw error instanceof Plain ? error : new Plain(`The map of ${name} can't be read.`);
      });
      pieces.delete(number);
      pieces.set(number, one);
      if (pieces.size > KEPT) pieces.delete(pieces.keys().next().value);
      return one;
    };
    return {
      async read(offset, length) {
        const end = Math.min(offset + length, basemap.bytes);
        const data = new Uint8Array(Math.max(0, end - offset));
        const numbers = [];
        for (let number = Math.floor(offset / PIECE); number * PIECE < end; number += 1) numbers.push(number);
        await Promise.all(numbers.map(async (number) => {
          const from = begins(number);
          const part = (await piece(number)).subarray(Math.max(0, offset - from), end - from);
          data.set(part, Math.max(0, from - offset));
        }));
        return data.buffer;
      },
      close: () => pieces.clear(),
    };
  }

  async #piece({ name, bytes }, from) {
    const data = new Uint8Array(await (await ask("/api/files/piece", { name, from: digits(from), bytes })).arrayBuffer());
    if (data.length !== Math.min(PIECE, bytes)) throw new Plain("A piece of the map came damaged, so it isn't used.");
    return data;
  }
}
