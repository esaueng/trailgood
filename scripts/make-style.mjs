// Usage: node make-style.mjs <light|dark> <out.json>
// The map style in the colors of DESIGN.md. {BASEMAP}, {TERRAIN} and {ASSETS} are replaced with file URLs by the app
// (MapStyle.swift). It also leaves out layers for the small maps, by the start of their id, and repeats sources and
// layers where a hike needs the maps of two regions.
import { writeFileSync } from "node:fs";

const [name, out] = process.argv.slice(2);
const color = {
  light: {
    land: "#EEF0E2", woods: "#D3E2BE", wetland: "#D9E6DC", sand: "#F3E6BD", water: "#A5D2EC", stream: "#5FA9D3",
    road: "#FFFFFF", roadEdge: "#9D9A8C", track: "#A79F8B", path: "#8A7D66", ink: "#0F2226", waterName: "#0B3B5D",
    shade: "#8A8468", light: "#FFFFFF",
  },
  dark: {
    land: "#19211C", woods: "#1F2F24", wetland: "#1D2E2C", sand: "#3A3524", water: "#123A52", stream: "#2D6A8D",
    road: "#59635C", roadEdge: "#0C1210", track: "#5A5A4C", path: "#6E6A59", ink: "#F1F6F4", waterName: "#9FD0EE",
    shade: "#000000", light: "#2A332C",
  },
}[name];
if (!color) throw new Error("light or dark?");

/** Widths in the guide are for the size a hike is walked at. The map of an area is much smaller. */
const width = (full, far) => ["interpolate", ["linear"], ["zoom"], 7, far, 11, far * 1.4, 14, full];
const kind = (...kinds) => ["in", ["get", "kind"], ["literal", kinds]];
const fill = (id, layer, filter, paint, more = {}) => ({
  id, type: "fill", source: "basemap", "source-layer": layer, filter: ["all", ["==", ["geometry-type"], "Polygon"], filter],
  paint: { "fill-color": paint }, ...more,
});
const line = (id, layer, filter, paint, wide, minzoom, dash) => ({
  id, type: "line", source: "basemap", "source-layer": layer, filter, minzoom,
  layout: { "line-cap": dash ? "butt" : "round", "line-join": "round" },
  paint: { "line-color": paint, "line-width": wide, ...(dash && { "line-dasharray": dash }) },
});
const text = (id, layer, filter, size, more = {}) => ({
  id: `name-${id}`, type: "symbol", source: "basemap", "source-layer": layer, filter: ["all", ["has", "name"], filter],
  ...more,
  layout: {
    "text-field": ["coalesce", ["get", "name:en"], ["get", "name"]], "text-font": ["Noto Sans Medium"], "text-size": size,
    "text-max-width": 8, ...more.layout,
  },
  paint: { "text-color": color.ink, "text-halo-color": color.land, "text-halo-width": 1.8, ...more.paint },
});
const along = { "symbol-placement": "line", "symbol-spacing": 320, "text-max-angle": 35 };
const water = {
  layout: { "text-font": ["Noto Sans Italic"] }, paint: { "text-color": color.waterName, "text-halo-color": color.water },
};

const big = kind("highway", "major_road", "medium_road");
const small = ["all", kind("minor_road"), ["!=", ["get", "kind_detail"], "service"]];
const track = ["any", ["all", kind("minor_road"), ["==", ["get", "kind_detail"], "service"]],
  ["==", ["get", "kind_detail"], "track"]];
const path = ["all", kind("path", "other"), ["!=", ["get", "kind_detail"], "track"], ["!=", ["get", "kind_detail"], "pier"]];

const style = {
  version: 8,
  name: `TrailGood ${name}`,
  glyphs: "{ASSETS}/fonts/{fontstack}/{range}.pbf",
  sources: {
    basemap: { type: "vector", url: "pmtiles://{BASEMAP}" },
    // OpenStreetMap has drawn only some of the woods up close, so those of the wide map stay under them.
    wide: { type: "vector", url: "pmtiles://{BASEMAP}", maxzoom: 7 },
    terrain: { type: "raster-dem", url: "pmtiles://{TERRAIN}", encoding: "terrarium", tileSize: 512 },
  },
  layers: [
    { id: "land", type: "background", paint: { "background-color": color.land } },
    { ...fill("woods-wide", "landcover", kind("forest"), color.woods), source: "wide" },
    fill("woods", "landuse", kind("wood", "forest"), color.woods),
    fill("wetland", "landuse", kind("wetland"), color.wetland),
    fill("sand", "landuse", kind("beach", "sand"), color.sand),
    {
      id: "hills", type: "hillshade", source: "terrain",
      paint: {
        "hillshade-exaggeration": 0.25, "hillshade-shadow-color": color.shade, "hillshade-highlight-color": color.light,
        "hillshade-accent-color": color.shade,
      },
    },
    line("stream", "water", kind("stream", "river"), color.stream, width(1.3, 0.6), 9),
    fill("water", "water", ["!=", ["get", "kind"], "swimming_pool"], color.water),
    line("way-path", "roads", path, color.path, width(1, 0.5), 13, [2, 3]),
    line("way-track", "roads", track, color.track, width(1.2, 0.5), 12, [5, 2.5]),
    line("road-small-edge", "roads", small, color.roadEdge, width(3.6, 0.8), 11),
    line("road-small", "roads", small, color.road, width(2.2, 0.5), 11),
    line("road-edge", "roads", big, color.roadEdge, width(6, 1.4), 6),
    line("road", "roads", big, color.road, width(4.2, 0.8), 6),
    // The last ones get their place first.
    text("road-small", "roads", kind("minor_road"), 12, { minzoom: 14, layout: along }),
    text("road", "roads", big, 13, { minzoom: 11, layout: along }),
    text("stream", "water", kind("stream", "river"), 13, {
      minzoom: 13, layout: { ...water.layout, ...along }, paint: { ...water.paint, "text-halo-color": color.land },
    }),
    text("place", "pois", kind("peak", "campground", "camp_site", "viewpoint", "waterfall"), 13, { minzoom: 13 }),
    text("trail", "roads", path, 13, { minzoom: 13, layout: along }),
    text("lake", "water", kind("lake", "water", "ocean", "bay"), ["interpolate", ["linear"], ["zoom"], 8, 12, 14, 14], water),
    text("town", "places", kind("locality"), ["interpolate", ["linear"], ["zoom"], 7, 13, 12, 16], {
      layout: { "symbol-sort-key": ["-", 0, ["to-number", ["get", "population"], 0]] },
    }),
  ],
};
writeFileSync(out, JSON.stringify(style, null, 1) + "\n");
