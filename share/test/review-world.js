// An invented bit of country for the tests of the review page: straight trails and roads around a point in the woods, a base
// map with them, and a server with the files as data.trailgood.app has them, signed with a key of its own.
import { createHash, generateKeyPairSync, sign } from "node:crypto";
import { createServer } from "node:http";
import { gzipSync } from "node:zlib";
import { createRequire } from "node:module";
import { moved } from "../review/invented.js";

const require = createRequire(new URL("../review/package.json", import.meta.url));
const { PbfWriter } = await import(require.resolve("pbf"));
const { zxyToTileId } = await import(require.resolve("pmtiles"));

export const HERE = [-84.7, 44.5];
/** `[lon, lat]`s from metres to the east and north of there. */
export const way = (...places) => places.map((place) => moved(HERE, place));
/** As it is sent: `[lat, lon]`s with 5 decimals. */
export const sent = (line) => line.map(([lon, lat]) => [Number(lat.toFixed(5)), Number(lon.toFixed(5))]);
export const inStorage = (...pieces) => JSON.stringify({ format: 1, pieces });
export const nameOf = (number) => createHash("sha256").update(`test ${number}`).digest("hex");

/** A vector tile with one layer, "roads", of `{ kind, line }`. Lines go on beyond its edge, which readers allow. */
function tile(roads, z, x, y) {
  const at = ([lon, lat]) => [
    Math.round((((lon + 180) / 360) * 2 ** z - x) * 4096),
    Math.round((((1 - Math.asinh(Math.tan((lat * Math.PI) / 180)) / Math.PI) / 2) * 2 ** z - y) * 4096),
  ];
  const signed = (number) => (number << 1) ^ (number >> 31);
  const layer = (_, out) => {
    out.writeVarintField(15, 2);
    out.writeStringField(1, "roads");
    roads.forEach(({ line }, index) => {
      const points = line.map(at);
      const steps = points.slice(1).flatMap(([px, py], step) => [signed(px - points[step][0]), signed(py - points[step][1])]);
      out.writeMessage(2, (_, feature) => {
        feature.writePackedVarint(2, [0, index]);
        feature.writeVarintField(3, 2);
        feature.writePackedVarint(4, [9, signed(points[0][0]), signed(points[0][1]), ((points.length - 1) << 3) | 2, ...steps]);
      });
    });
    out.writeStringField(3, "kind");
    for (const { kind } of roads) out.writeMessage(4, (_, value) => value.writeStringField(1, kind));
    out.writeVarintField(5, 4096);
  };
  const out = new PbfWriter();
  out.writeMessage(3, layer);
  return Buffer.from(out.finish());
}

/** A PMTiles file with the tiles of zoom 15 around there. */
export function baseMap(roads, [west, south, east, north]) {
  const z = 15;
  const [cx, cy] = [Math.floor(((HERE[0] + 180) / 360) * 2 ** z), Math.floor(((1 - Math.asinh(Math.tan((HERE[1] * Math.PI) / 180)) / Math.PI) / 2) * 2 ** z)];
  const tiles = [];
  for (let x = cx - 6; x <= cx + 6; x += 1) for (let y = cy - 6; y <= cy + 6; y += 1) tiles.push({ id: zxyToTileId(z, x, y), data: tile(roads, z, x, y) });
  tiles.sort((a, b) => a.id - b.id);
  const list = new PbfWriter();
  list.writeVarint(tiles.length);
  tiles.forEach(({ id }, index) => list.writeVarint(id - (tiles[index - 1]?.id ?? 0)));
  tiles.forEach(() => list.writeVarint(1));
  tiles.forEach(({ data }) => list.writeVarint(data.length));
  tiles.forEach((_, index) => list.writeVarint(index ? 0 : 1));
  const root = Buffer.from(list.finish());
  const about = Buffer.from("{}");
  const data = Buffer.concat(tiles.map((one) => one.data));
  const head = Buffer.alloc(127);
  head.write("PMTiles");
  head[7] = 3;
  const sizes = [127, root.length, 127 + root.length, about.length, 127 + root.length + about.length, 0, 127 + root.length + about.length, data.length, tiles.length, tiles.length, tiles.length];
  sizes.forEach((size, index) => head.writeBigUInt64LE(BigInt(size), 8 + index * 8));
  head.set([1, 1, 1, 1, z, z], 96);
  [west, south, east, north].forEach((degrees, index) => head.writeInt32LE(degrees * 1e7, 102 + index * 4));
  return Buffer.concat([head, root, about, data]);
}

/** The server with the maps. `asked` are the names it was asked for, and `files` what it has. */
export async function mapServer({ trails, roads, edition = 100, regions = 1 }) {
  const { publicKey, privateKey } = generateKeyPairSync("ed25519");
  const files = new Map();
  const put = (start, data, end) => {
    const sha256 = createHash("sha256").update(data).digest("hex");
    const name = `${start}-${sha256.slice(0, 16)}${end}`;
    files.set(name, data);
    return { name, bytes: data.length, sha256 };
  };
  const signedIndex = (payload) => {
    const bytes = Buffer.from(JSON.stringify(payload));
    return JSON.stringify({ payload: bytes.toString("base64"), signatures: [{ key: "test", ed25519: sign(null, bytes, privateKey).toString("base64") }] });
  };
  const area = [HERE[0] - 0.06, HERE[1] - 0.04, HERE[0] + 0.06, HERE[1] + 0.04];
  const hikes = gzipSync(JSON.stringify({
    features: trails.map(({ id, name, line }) => ({ type: "Feature", properties: { id, name }, geometry: { type: "LineString", coordinates: line } })),
  }));
  const payload = {
    format: 1, edition,
    attribution: put("attribution", Buffer.from("Invented"), ".txt"),
    regions: [
      { id: "here", name: "Here", bbox: area, trails: put("trails-here", hikes, ".json.gz"), basemap: put("basemap-here", baseMap(roads, area), ".pmtiles") },
      ...Array.from({ length: regions - 1 }, (_, index) => ({
        id: `far-${index}`, name: `Far ${index}`, bbox: [-88, 46 + index, -87, 46.5 + index],
        trails: put(`trails-far-${index}`, gzipSync('{"features":[]}'), ".json.gz"),
        basemap: put(`basemap-far-${index}`, Buffer.from(`not fetched ${index}`), ".pmtiles"),
      })),
    ],
  };
  files.set("index-1.json", Buffer.from(signedIndex(payload)));
  const asked = [];
  const headers = [];
  const server = createServer((request, response) => {
    asked.push(request.url.slice(1));
    headers.push(request.headers);
    const file = files.get(request.url.slice(1));
    response.writeHead(file ? 200 : 404).end(file);
  });
  await new Promise((ready) => server.listen(0, "127.0.0.1", ready));
  return {
    files, asked, headers, payload, signedIndex,
    keys: { test: publicKey.export({ format: "jwk" }).x.replaceAll("-", "+").replaceAll("_", "/") },
    server: `http://127.0.0.1:${server.address().port}/`,
    close: () => new Promise((end) => {
      server.close(end);
      server.closeAllConnections();
    }),
  };
}
