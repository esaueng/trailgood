// What the signed index says, and what is in the files it names: our trails and the base maps. Where the files come from is for
// others to say: maps.js has them on this computer, and the admin site (../../admin) gets them in pieces in the browser.
import { VectorTile } from "@mapbox/vector-tile";
import { PbfReader } from "pbf";
import { PMTiles } from "pmtiles";
import { Plain } from "../plain.js";

export { contentOf, damaged, isFile, KEYS } from "./content.js";

/** What one can walk along. The others are railways, ferries and runways. */
const WAYS = new Set(["highway", "major_road", "medium_road", "minor_road", "path", "other"]);

export class RegionMaps {
  /** What the signed index says, once `open` has read it. */
  index;
  #tiles = new Map();

  /** Told what is being fetched. For the page. */
  tell = () => {};

  // For those who have the files:
  //   trailsOf(region)  the unpacked trails of a region, as bytes
  //   closuresFile()    the unpacked list of closures, as bytes. Only the review of routes asks for it
  //   source(region)    how to `read(offset, length)` of its base map, and to `close` it

  /** The regions whose trails are needed to compare something at these places. */
  trailRegions = () => this.index.regions;

  /** The hikes there: `{ id, name, lines }`, each line `[lon, lat]`s. One that is in two regions comes once. */
  trails = (places) => this.trailsIn(this.trailRegions(places));

  /** The trails as they are published, with all their properties. One that is in two regions comes twice. */
  async features(regions = this.index.regions) {
    const all = [];
    for (const region of regions) {
      const { features } = readable(await this.trailsOf(region), `The trails of ${region.name}`);
      if (!Array.isArray(features) || !features.every(({ properties, geometry }) => properties && geometry)) throw new Plain(`The trails of ${region.name} can't be read.`);
      for (const feature of features) all.push(feature);
    }
    return all;
  }

  /** What is closed, as it is published. */
  async closures() {
    const closures = readable(await this.closuresFile(), "The list of closures");
    if (!closures?.hikes) throw new Plain("The list of closures can't be read.");
    return closures;
  }

  async trailsIn(regions) {
    const hikes = new Map();
    for (const region of regions) {
      try {
        const { features } = JSON.parse(new TextDecoder().decode(await this.trailsOf(region)));
        for (const { properties, geometry } of features) {
          const lines = geometry.type === "LineString" ? [geometry.coordinates] : geometry.coordinates;
          const known = hikes.get(properties.id);
          if (known) known.lines.push(...lines);
          else hikes.set(properties.id, { id: properties.id, name: properties.name, lines: [...lines] });
        }
      } catch (error) {
        throw error instanceof Plain ? error : new Plain(`The trails of ${region.name} can't be read.`);
      }
    }
    return [...hikes.values()];
  }

  /**
   * The regions whose maps these places need, as few as possible, and among equals the smallest file.
   * The areas overlap, and each map has all of its area.
   */
  regionsFor(places) {
    const chosen = [];
    let left = places.filter((place) => this.index.regions.some((region) => isIn(place, region.bbox)));
    while (left.length) {
      const [best] = this.index.regions
        .map((region) => ({ region, count: left.filter((place) => isIn(place, region.bbox)).length }))
        .sort((a, b) => b.count - a.count || a.region.basemap.bytes - b.region.basemap.bytes);
      chosen.push(best.region);
      left = left.filter((place) => !isIn(place, best.region.bbox));
    }
    return chosen;
  }

  /** Gets the base map of a region and opens it. */
  async openMap(region) {
    if (this.#tiles.has(region.id)) return;
    const { read, close } = await this.source(region);
    const tiles = new PMTiles({ getKey: () => region.id, getBytes: async (offset, length) => ({ data: await read(offset, length) }) });
    try {
      this.#tiles.set(region.id, { tiles, close, header: await tiles.getHeader() });
    } catch (error) {
      await close();
      throw error instanceof Plain ? error : new Plain(`The map of ${region.name} can't be read.`);
    }
  }

  hasMap = (id) => this.#tiles.has(id);
  zooms = (id) => [this.#tiles.get(id).header.minZoom, this.#tiles.get(id).header.maxZoom];

  /** A tile, unpacked. Null where there is none. */
  async tile(id, z, x, y) {
    const tile = await this.#tiles.get(id)?.tiles.getZxy(z, x, y);
    return tile ? new Uint8Array(tile.data) : null;
  }

  /** The paths and roads around these places, as `[lon, lat]`s, in pieces as the tiles cut them. */
  async *ways(id, places) {
    for await (const { type, coordinates } of this.shapes(id, places, "roads", ({ kind }) => WAYS.has(kind))) {
      if (type === "LineString") yield coordinates;
      if (type === "MultiLineString") yield* coordinates;
    }
  }

  /** What a layer of the map has around these places. */
  async *shapes(id, places, layer, isWanted = () => true) {
    const zoom = this.zooms(id)[1];
    const wanted = new Set();
    for (const [lon, lat] of places) {
      // 100 m to each side, as a road can be in the next tile.
      const [up, side] = [0.0009, 0.0009 / Math.cos((lat * Math.PI) / 180)];
      for (const dx of [-side, side]) for (const dy of [-up, up]) wanted.add(tileAt(lon + dx, lat + dy, zoom).join());
    }
    for (const [x, y] of [...wanted].map((key) => key.split(",").map(Number))) {
      const data = await this.tile(id, zoom, x, y);
      const features = data && new VectorTile(new PbfReader(data)).layers[layer];
      for (let index = 0; index < (features?.length ?? 0); index += 1) {
        const feature = features.feature(index);
        if (isWanted(feature.properties)) yield feature.toGeoJSON(x, y, zoom).geometry;
      }
    }
  }

  async close() {
    for (const { close } of this.#tiles.values()) await close();
    this.#tiles.clear();
  }
}

function readable(bytes, what) {
  try {
    return JSON.parse(new TextDecoder().decode(bytes)) ?? {};
  } catch {
    throw new Plain(`${what} can't be read.`);
  }
}

export const isIn = ([lon, lat], [west, south, east, north]) => lon >= west && lon <= east && lat >= south && lat <= north;

const tileAt = (lon, lat, zoom) => [
  Math.floor(((lon + 180) / 360) * 2 ** zoom),
  Math.floor(((1 - Math.asinh(Math.tan((lat * Math.PI) / 180)) / Math.PI) / 2) * 2 ** zoom),
];
