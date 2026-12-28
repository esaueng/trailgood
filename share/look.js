// Makes a file to look at from hikes that were fetched from the storage, on this computer and without a connection (README.md).
//
//   node look.js <file.json> ... > hikes.geojson
//
// Don't open it on a website: that would hand on where somebody hiked.
import { readFileSync } from "node:fs";
import { rebuild } from "./hike.js";

const features = process.argv.slice(2).map((file) => ({
  type: "Feature",
  properties: { file: file.split("/").at(-1) },
  geometry: {
    type: "MultiLineString",
    coordinates: JSON.parse(rebuild(readFileSync(file, "utf8"))).pieces.map((piece) => piece.map(([lat, lon]) => [lon, lat])),
  },
}));
console.log(JSON.stringify({ type: "FeatureCollection", features }));
