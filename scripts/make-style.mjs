// Usage: node make-style.mjs <light|dark> <out.json>
// The map style in the colors of DESIGN.md. {BASEMAP}, {TERRAIN} and {ASSETS} are replaced with file URLs by the app
// (MapStyle.swift). It also leaves out layers for the small maps, by the start of their id, and repeats sources and
// layers where a hike needs the maps of two regions.
// Both looks of the map are in it: layers whose id starts with "mountain-" are only shown in Mountain, and "hills" and
// "name-peak" only in the plain one. So the map changes from one to the other without being loaded again. {CONTOURS} is the
// file with the height lines, {UNIT} is "ft" or "m", {STRONG} and {METRES} are numbers: the height between two strong lines,
// and one unit in metres.
import { writeFileSync } from "node:fs";

const [name, out] = process.argv.slice(2);
const color = {
  light: {
    land: "#EEF0E2", woods: "#D3E2BE", wetland: "#D9E6DC", sand: "#F3E6BD", water: "#A5D2EC", stream: "#5FA9D3",
    road: "#FFFFFF", roadEdge: "#9D9A8C", track: "#A79F8B", path: "#8A7D66", ink: "#0F2226", waterName: "#0B3B5D",
    shade: "#8A8468", light: "#FFFFFF",
    heights: ["#DDE8CB", "#E9EBC6", "#F2E3B4", "#EFD3A2", "#E6C199", "#DDB99E", "#E8D3C4"],
    shades: ["#5C5740", "#6E6850", "#7A745C", "#7A745C"], lights: ["#FFFFFF", "#FFFFFF", "#FFFFFF", "#FFFFFF"], relief: 0.5,
    contour: "#A9713A", strong: "#8E5420", height: "#6E3D12",
  },
  dark: {
    land: "#19211C", woods: "#1F2F24", wetland: "#1D2E2C", sand: "#3A3524", water: "#123A52", stream: "#2D6A8D",
    road: "#59635C", roadEdge: "#0C1210", track: "#5A5A4C", path: "#6E6A59", ink: "#F1F6F4", waterName: "#9FD0EE",
    shade: "#000000", light: "#2A332C",
    heights: ["#17241D", "#202E1F", "#2D311E", "#383320", "#3E3424", "#40352A", "#3F3833"],
    shades: ["#000000", "#000000", "#000000", "#000000"], lights: ["#4A5A4C", "#334036", "#2A332C", "#2A332C"], relief: 0.55,
    contour: "#94794F", strong: "#B89A6A", height: "#E3C79A",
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

/** Metres above the sea. A quarter of the state is under the second, half under the third, and a tenth over the fifth. */
const levels = [176, 215, 260, 320, 400, 480, 600];
const isStrong = ["==", ["%", ["get", "e"], "{STRONG}"], 0];
const contour = (id, filter, paint, wide, minzoom) => ({
  id: `mountain-${id}`, type: "line", source: "contours", "source-layer": "{UNIT}", minzoom, filter,
  layout: { "line-join": "round" },
  paint: { "line-color": paint, "line-width": wide },
});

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
    contours: { type: "vector", url: "pmtiles://{CONTOURS}" },
  },
  layers: [
    { id: "land", type: "background", paint: { "background-color": color.land } },
    { ...fill("woods-wide", "landcover", kind("forest"), color.woods), source: "wide" },
    fill("woods", "landuse", kind("wood", "forest"), color.woods),
    fill("wetland", "landuse", kind("wetland"), color.wetland),
    fill("sand", "landuse", kind("beach", "sand"), color.sand),
    {
      id: "mountain-color", type: "color-relief", source: "terrain", minzoom: 9,
      paint: {
        "color-relief-opacity": ["interpolate", ["linear"], ["zoom"], 9, 0, 10.5, 0.5],
        "color-relief-color": ["interpolate", ["linear"], ["elevation"], ...levels.flatMap((m, i) => [m, color.heights[i]])],
      },
    },
    {
      id: "mountain-hills", type: "hillshade", source: "terrain",
      paint: {
        // From several sides, so that no slope is hidden in the light.
        "hillshade-method": "multidirectional", "hillshade-exaggeration": color.relief,
        "hillshade-illumination-direction": [315, 270, 0, 225], "hillshade-illumination-altitude": [40, 35, 35, 40],
        "hillshade-shadow-color": color.shades, "hillshade-highlight-color": color.lights,
      },
    },
    {
      id: "hills", type: "hillshade", source: "terrain",
      paint: {
        "hillshade-exaggeration": 0.25, "hillshade-shadow-color": color.shade, "hillshade-highlight-color": color.light,
        "hillshade-accent-color": color.shade,
      },
    },
    line("stream", "water", kind("stream", "river"), color.stream, width(1.3, 0.6), 9),
    // The water lies over them: where the elevation of a lake is rough, there would be lines on it.
    contour("line", ["!", isStrong], color.contour, ["interpolate", ["linear"], ["zoom"], 13, 0.5, 15, 0.8], 13),
    contour("strong", isStrong, color.strong, ["interpolate", ["linear"], ["zoom"], 11, 0.6, 13, 1, 15, 1.4], 11),
    fill("water", "water", ["!=", ["get", "kind"], "swimming_pool"], color.water),
    line("way-path", "roads", path, color.path, width(1, 0.5), 13, [2, 3]),
    line("way-track", "roads", track, color.track, width(1.2, 0.5), 12, [5, 2.5]),
    line("road-small-edge", "roads", small, color.roadEdge, width(3.6, 0.8), 11),
    line("road-small", "roads", small, color.road, width(2.2, 0.5), 11),
    line("road-edge", "roads", big, color.roadEdge, width(6, 1.4), 6),
    line("road", "roads", big, color.road, width(4.2, 0.8), 6),
    // The last ones get their place first.
    {
      id: "mountain-height", type: "symbol", source: "contours", "source-layer": "{UNIT}", minzoom: 11.5, filter: isStrong,
      layout: {
        "symbol-placement": "line", "symbol-spacing": 320, "text-max-angle": 30, "text-padding": 6,
        "text-field": ["concat", ["number-format", ["get", "e"], {}], " {UNIT}"], "text-font": ["Noto Sans Medium"], "text-size": 12,
      },
      paint: { "text-color": color.height, "text-halo-color": color.land, "text-halo-width": 2.4 },
    },
    text("road-small", "roads", kind("minor_road"), 12, { minzoom: 14, layout: along }),
    text("road", "roads", big, 13, { minzoom: 11, layout: along }),
    text("stream", "water", kind("stream", "river"), 13, {
      minzoom: 13, layout: { ...water.layout, ...along }, paint: { ...water.paint, "text-halo-color": color.land },
    }),
    text("place", "pois", kind("campground", "camp_site", "viewpoint", "waterfall"), 13, { minzoom: 13 }),
    text("peak", "pois", kind("peak"), 13, { minzoom: 13 }),
    {
      ...text("", "pois", kind("peak"), 13, {
        minzoom: 11,
        layout: {
          "text-field": ["concat", ["coalesce", ["get", "name:en"], ["get", "name"]], ["case", ["has", "elevation"], [
            "concat", "\n", ["number-format", ["round", ["/", ["to-number", ["get", "elevation"]], "{METRES}"]], {}], " {UNIT}",
          ], ""]],
          // A picture that the app draws.
          "icon-image": "peak", "text-anchor": "top", "text-offset": [0, 0.5], "text-optional": true,
        },
      }), id: "mountain-peak",
    },
    text("trail", "roads", path, 13, { minzoom: 13, layout: along }),
    text("lake", "water", kind("lake", "water", "ocean", "bay"), ["interpolate", ["linear"], ["zoom"], 8, 12, 14, 14], water),
    text("town", "places", kind("locality"), ["interpolate", ["linear"], ["zoom"], 7, 13, 12, 16], {
      layout: { "symbol-sort-key": ["-", 0, ["to-number", ["get", "population"], 0]] },
    }),
  ],
};
writeFileSync(out, JSON.stringify(style, null, 1) + "\n");
