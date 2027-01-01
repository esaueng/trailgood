// Our trails and the base maps, from the app's own server or from the cache on this computer. Only whole files of a region are
// ever fetched: a tile or a part of a file would tell the server where a line is.
import { createHash, createPublicKey, verify } from "node:crypto";
import { mkdir, open, readdir, readFile, rename, rm, stat, writeFile } from "node:fs/promises";
import { promisify } from "node:util";
import { gunzip } from "node:zlib";
import { VectorTile } from "@mapbox/vector-tile";
import { PbfReader } from "pbf";
import { PMTiles } from "pmtiles";
import { Plain } from "../plain.js";

const SERVER = "https://data.trailgood.app/app-files/";
/** The same as in LibraryInApp.swift. */
export const KEYS = { "app-1": "pCXJISPteWHR2C21UO6kPI6c4T+IDZKquT/spApDmTI=" };
const INDEX = "index-1.json";
/** Bytes. */
const LARGEST = { index: 2 << 20, file: 1 << 30, trails: 300 << 20 };
/** What one can walk along. The others are railways, ferries and runways. */
const WAYS = new Set(["highway", "major_road", "medium_road", "minor_road", "path", "other"]);

const damaged = () => new Plain("The list of maps can't be read.");
const isFile = (file) =>
  /^[A-Za-z0-9][A-Za-z0-9._-]{0,150}$/.test(file?.name) && !file.name.includes("..") && /^[0-9a-f]{64}$/.test(file.sha256) &&
  Number.isInteger(file.bytes) && file.bytes > 0 && file.bytes <= LARGEST.file;

/** What is in a signed index. Nothing in it is looked at before one of `keys` has signed for all of it. */
export function readIndex(signed, keys = KEYS) {
  let envelope;
  try {
    envelope = JSON.parse(signed);
  } catch {
    throw damaged();
  }
  const payload = Buffer.from(String(envelope?.payload), "base64");
  const isSigned = Array.isArray(envelope?.signatures) && envelope.signatures.some((one) => {
    if (typeof one?.key !== "string" || !Object.hasOwn(keys, one.key) || typeof one.ed25519 !== "string") return false;
    const x = Buffer.from(keys[one.key], "base64").toString("base64url");
    const key = createPublicKey({ key: { kty: "OKP", crv: "Ed25519", x }, format: "jwk" });
    return verify(null, payload, key, Buffer.from(one.ed25519, "base64"));
  });
  if (!isSigned) throw new Plain("The list of maps isn't signed by TrailGood, so nothing of it is used.");
  let index;
  try {
    index = JSON.parse(payload);
  } catch {
    throw damaged();
  }
  if (index.format !== 1) throw new Plain("The list of maps has a newer format than this page knows.");
  const good = Number.isInteger(index.edition) && isFile(index.attribution) && Array.isArray(index.regions) && index.regions.length > 0 &&
    index.regions.every(({ id, name, bbox, trails, basemap }) =>
      /^[a-z0-9-]{1,60}$/.test(id) && typeof name === "string" && isFile(trails) && isFile(basemap) &&
      Array.isArray(bbox) && bbox.length === 4 && bbox.every(Number.isFinite));
  if (!good) throw damaged();
  return index;
}

export class Maps {
  #folder;
  #server;
  #keys;
  #tiles = new Map();

  /**
   * @param {object} setup
   * @param {string} setup.folder The cache.
   * @param {string} [setup.server] For tests, as `keys`.
   */
  constructor({ folder, server = SERVER, keys = KEYS }) {
    this.#folder = folder;
    this.#server = server;
    this.#keys = keys;
  }

  /** Told what is being fetched. For the page. */
  tell = () => {};
  #path = (name) => `${this.#folder}/${name}`;

  /** Reads the newest index, or without a connection the one from last time. */
  async open() {
    await mkdir(this.#folder, { recursive: true });
    // What was left when a download was cut off long ago. Another one may be under way.
    for (const name of await readdir(this.#folder)) {
      if (name.endsWith(".part") && Date.now() - (await stat(this.#path(name))).mtimeMs > 3_600_000) await rm(this.#path(name), { force: true });
    }
    const kept = await readFile(this.#path(INDEX), "utf8").then((text) => readIndex(text, this.#keys)).catch(() => null);
    let text = null;
    try {
      const answer = await fetch(this.#server + INDEX, { redirect: "error", cache: "no-store", signal: AbortSignal.timeout(15_000) });
      if (answer.ok) text = await limited(answer, LARGEST.index);
    } catch {
      // No connection.
    }
    this.offline = text === null;
    if (text === null) {
      if (!kept) throw new Plain("The maps aren't on this computer yet, and the server doesn't answer.");
      this.index = kept;
      return;
    }
    const index = readIndex(text, this.#keys);
    // Never back to an older edition.
    this.index = kept && kept.edition > index.edition ? kept : index;
    if (this.index === index) await writeFile(this.#path(INDEX), text);
  }

  /** The path of a file of the index, once it is here and is what the index says. */
  async #file({ name, bytes, sha256 }, what) {
    const path = this.#path(name);
    if (await isRight(path, bytes, sha256)) return path;
    const part = `${path}.${process.pid}.part`;
    const hash = createHash("sha256");
    let size = 0;
    try {
      const answer = await fetch(this.#server + name, { redirect: "error", signal: AbortSignal.timeout(1_800_000) }).catch(() => null);
      if (!answer?.ok) throw new Plain(`${what} isn't on this computer, and the server doesn't have it for us now.`);
      const file = await open(part, "w");
      try {
        for await (const chunk of answer.body) {
          size += chunk.length;
          if (size > bytes) break;
          hash.update(chunk);
          await file.write(chunk);
          this.tell(`Getting ${what[0].toLowerCase()}${what.slice(1)}: ${Math.floor(size / 1e6)} of ${Math.ceil(bytes / 1e6)} MB`);
        }
      } catch {
        throw new Plain(`The connection was lost while getting ${what[0].toLowerCase()}${what.slice(1)}.`);
      } finally {
        await file.close();
      }
      if (size !== bytes || hash.digest("hex") !== sha256) throw new Plain(`${what} came damaged, so it isn't used.`);
      await rename(part, path);
    } finally {
      await rm(part, { force: true });
    }
    // The ones it replaces. Their names differ only in the hash.
    const kind = /^(.+)-[0-9a-f]{16}(\..+)$/.exec(name);
    for (const old of kind ? await readdir(this.#folder) : []) {
      if (old !== name && old.replace(/-[0-9a-f]{16}\./, "-.") === `${kind[1]}-${kind[2]}`) await rm(this.#path(old), { force: true });
    }
    return path;
  }

  async attribution() {
    return readFile(await this.#file(this.index.attribution, "The list of sources"), "utf8");
  }

  /** The features of the trails of every region. One that is in two regions comes twice. */
  async features() {
    const all = [];
    for (const { name, trails } of this.index.regions) {
      const { features } = await this.#unpacked(trails, `The trails of ${name}`);
      if (!Array.isArray(features) || !features.every(({ properties, geometry }) => properties && geometry)) throw new Plain(`The trails of ${name} can't be read.`);
      for (const feature of features) all.push(feature);
    }
    return all;
  }

  /** What is closed, as it is published. */
  async closures() {
    if (!isFile(this.index.closures)) throw damaged();
    const closures = await this.#unpacked(this.index.closures, "The list of closures");
    if (!closures?.hikes) throw new Plain("The list of closures can't be read.");
    return closures;
  }

  async #unpacked(file, what) {
    const packed = await readFile(await this.#file(file, what));
    try {
      return JSON.parse(await promisify(gunzip)(packed, { maxOutputLength: LARGEST.trails }));
    } catch {
      throw new Plain(`${what} can't be read.`);
    }
  }

  /** The hikes of every region: `{ id, name, lines }`, each line `[lon, lat]`s. One that is in two regions comes once. */
  async trails() {
    const hikes = new Map();
    for (const { properties, geometry } of await this.features()) {
      const lines = geometry.type === "LineString" ? [geometry.coordinates] : geometry.coordinates;
      const known = hikes.get(properties.id);
      if (known) known.lines.push(...lines);
      else hikes.set(properties.id, { id: properties.id, name: properties.name, lines: [...lines] });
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
    const path = await this.#file(region.basemap, `The map of ${region.name}`);
    const file = await open(path);
    const getBytes = async (offset, length) => {
      const data = new Uint8Array(length);
      const { bytesRead } = await file.read(data, 0, length, offset);
      return { data: data.buffer.slice(0, bytesRead) };
    };
    const tiles = new PMTiles({ getKey: () => region.id, getBytes });
    try {
      this.#tiles.set(region.id, { tiles, file, header: await tiles.getHeader() });
    } catch {
      await file.close();
      throw new Plain(`The map of ${region.name} can't be read.`);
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
    for (const { file } of this.#tiles.values()) await file.close();
    this.#tiles.clear();
  }
}

export const isIn = ([lon, lat], [west, south, east, north]) => lon >= west && lon <= east && lat >= south && lat <= north;

const tileAt = (lon, lat, zoom) => [
  Math.floor(((lon + 180) / 360) * 2 ** zoom),
  Math.floor(((1 - Math.asinh(Math.tan((lat * Math.PI) / 180)) / Math.PI) / 2) * 2 ** zoom),
];

async function isRight(path, bytes, sha256) {
  let file;
  try {
    file = await open(path);
    if ((await file.stat()).size !== bytes) return false;
    const hash = createHash("sha256");
    for await (const chunk of file.createReadStream({ autoClose: false })) hash.update(chunk);
    return hash.digest("hex") === sha256;
  } catch {
    return false;
  } finally {
    await file?.close();
  }
}

async function limited(answer, most) {
  const parts = [];
  let size = 0;
  for await (const part of answer.body) {
    size += part.length;
    if (size > most) throw damaged();
    parts.push(part);
  }
  return Buffer.concat(parts).toString("utf8");
}
