// Usage: node make-style.mjs <light|dark> <out.json>
// {PACK} and {ASSETS} are replaced with file URLs by the app (MapStyle.swift).
import { writeFileSync } from "node:fs";
import { layers, namedFlavor } from "@protomaps/basemaps";

const [name, out] = process.argv.slice(2);
const dark = name === "dark";
const base = layers("basemap", namedFlavor(name), { lang: "en" });
const hills = {
  id: "hills",
  type: "hillshade",
  source: "terrain",
  paint: {
    "hillshade-exaggeration": 0.35,
    "hillshade-shadow-color": dark ? "#000000" : "#5a5a4a",
    "hillshade-highlight-color": dark ? "#3a3f3a" : "#ffffff",
    "hillshade-accent-color": dark ? "#000000" : "#5a5a4a",
  },
};
const water = base.findIndex((l) => l.id === "water");
if (water < 0) throw new Error("no water layer to put the hills under");
base.splice(water, 0, hills);

const style = {
  version: 8,
  name: `TrailGood ${name}`,
  sprite: `{ASSETS}/sprites/${name}`,
  glyphs: "{ASSETS}/fonts/{fontstack}/{range}.pbf",
  sources: {
    basemap: { type: "vector", url: "pmtiles://{PACK}/basemap.pmtiles" },
    terrain: { type: "raster-dem", url: "pmtiles://{PACK}/terrain.pmtiles", encoding: "terrarium", tileSize: 512 },
  },
  layers: base,
};
writeFileSync(out, JSON.stringify(style, null, 1) + "\n");
