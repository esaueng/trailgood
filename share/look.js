// Makes a file to look at from hikes that were fetched from the storage, on this computer and without a connection (README.md).
//
//   node look.js <file.json> ... > hikes.geojson
//
// The marks of lines that were taken back or looked at have nothing to look at, and are left out.
// Don't open it on a website: that would hand on where somebody hiked.
import { readFileSync } from "node:fs";
import { isMark, rebuild } from "./hike.js";

const hikes = process.argv.slice(2).map((file) => [file, readFileSync(file, "utf8")]).filter(([, text]) => !isMark(text));
const features = hikes.map(([file, text]) => ({
  type: "Feature",
  properties: { file: file.split("/").at(-1) },
  geometry: {
    type: "MultiLineString",
    coordinates: JSON.parse(rebuild(text)).pieces.map((piece) => piece.map(([lat, lon]) => [lon, lat])),
  },
}));
console.log(JSON.stringify({ type: "FeatureCollection", features }));
