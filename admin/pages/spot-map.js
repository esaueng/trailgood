// A small map with one spot on it, in the app's own style, with our trails around it. The large one of ../../share/review/page/map.js is for
// comparing and drawing lines. This one gets its tiles in the same way, through the Worker and in pieces that say nothing (../README.md, "Maps").
import { Map as MapLibre, Marker, NavigationControl } from "/maplibre/maplibre-gl.mjs";
// It also tells MapLibre where its worker is.
import { serveTiles } from "../../share/review/page/map.js";

const light = matchMedia("(prefers-color-scheme: light)");
const color = (name) => getComputedStyle(document.documentElement).getPropertyValue(`--${name}`).trim();
const lines = (trails) => ({
  type: "FeatureCollection",
  features: trails.flatMap(({ name, lines: all }) => all.map((coordinates) => ({ type: "Feature", properties: { name }, geometry: { type: "LineString", coordinates } }))),
});

/** The style of the app for this one region, without heights, and our trails on top. */
async function styleOf({ id, bbox, zooms }, trail, others) {
  const style = await (await fetch(`/style-${light.matches ? "light" : "dark"}.json`)).json();
  const source = { type: "vector", tiles: [`ours://${id}/{z}/{x}/{y}`], bounds: bbox, minzoom: zooms[0], maxzoom: zooms[1] };
  const line = (name, from, paint) => ({ id: name, type: "line", source: from, layout: { "line-cap": "round", "line-join": "round" }, paint });
  return {
    version: 8,
    glyphs: `${location.origin}/fonts/{fontstack}/{range}.pbf`,
    sources: {
      basemap: source,
      wide: { ...source, maxzoom: Math.min(7, zooms[1]) },
      others: { type: "geojson", data: lines(others) },
      trail: { type: "geojson", data: lines(trail ? [trail] : []) },
    },
    layers: [
      ...style.layers.filter((layer) => !layer.id.startsWith("mountain-") && [undefined, "basemap", "wide"].includes(layer.source)),
      line("others", "others", { "line-color": color("lake"), "line-width": 1.5 }),
      line("trail-edge", "trail", { "line-color": color("paper"), "line-width": 7 }),
      line("trail", "trail", { "line-color": color("lake"), "line-width": 4 }),
    ],
  };
}

/** Puts the map into `container`, and gives a function that takes it away again. `tile` gets the tiles. */
export async function showSpot(container, { region, trail, others, at: [lat, lon] }, tile) {
  serveTiles(tile);
  const map = new MapLibre({
    container,
    style: await styleOf(region, trail, others),
    center: [lon, lat],
    zoom: 14,
    maxZoom: 18,
    attributionControl: false,
    dragRotate: false,
    pitchWithRotate: false,
    // One finger and the wheel go on moving the page.
    cooperativeGestures: true,
  });
  map.touchZoomRotate.disableRotation();
  map.addControl(new NavigationControl({ showCompass: false }), "top-right");
  const spot = Object.assign(document.createElement("span"), { className: "spot" });
  new Marker({ element: spot }).setLngLat([lon, lat]).addTo(map);
  // MapLibre names a marker by itself, and this one can't be tapped.
  for (const name of ["role", "tabindex"]) spot.removeAttribute(name);
  spot.setAttribute("role", "img");
  spot.setAttribute("aria-label", "The spot of the photo");
  const turn = async () => map.setStyle(await styleOf(region, trail, others), { diff: false });
  light.addEventListener("change", turn);
  return () => {
    light.removeEventListener("change", turn);
    map.remove();
  };
}
