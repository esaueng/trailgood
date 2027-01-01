// The map: the app's own style over the base maps on this computer, with our trails, the stretches to look at, and the drawing.
import { addProtocol, LngLatBounds, Map as MapLibre, Marker, NavigationControl, setWorkerUrl } from "/maplibre/maplibre-gl.mjs";

setWorkerUrl(`${location.origin}/maplibre/maplibre-gl-worker.mjs`);

const dark = matchMedia("(prefers-color-scheme: dark)");

/** Gets the tiles of addresses that begin with `ours://` from the page itself: `load(region, z, x, y)` has the bytes, or null. */
export const serveTiles = (load) =>
  addProtocol("ours", async ({ url }) => {
    const [region, ...place] = url.slice("ours://".length).split("/");
    return { data: (await load(region, ...place.map(Number))) ?? new ArrayBuffer(0) };
  });
const color = (name) => getComputedStyle(document.documentElement).getPropertyValue(`--${name}`).trim();
const lines = (all, properties = () => ({})) => ({
  type: "FeatureCollection",
  features: all.map((coordinates, index) => ({ type: "Feature", properties: properties(index), geometry: { type: "LineString", coordinates } })),
});

export class ReviewMap {
  #map;
  #regions;
  #tiles;
  #isDark;
  #data = { trails: lines([]), sent: lines([]), drawn: lines([]) };
  #numbers = [];
  #dots = [];
  /** The drawing: parts of `[lon, lat]`s. Null while nobody draws. */
  #parts = null;
  #before = [];
  /** The point that the arrow keys are moving, so that one undo takes all of that back. */
  #moving = null;
  #changed = () => {};

  /** `tiles` is where the tiles are, `headers` go with each request for one, and `isDark` is for a page that is always dark. */
  static async open(container, regions, { tiles, headers, isDark = false }) {
    const self = new ReviewMap();
    self.#regions = regions;
    self.#tiles = tiles;
    self.#isDark = isDark;
    self.#map = new MapLibre({
      container,
      style: await self.#style(),
      bounds: regions[0]?.bbox ?? [-90.6, 41.6, -82, 48.4],
      attributionControl: false,
      dragRotate: false,
      pitchWithRotate: false,
      maxZoom: 19,
      transformRequest: (url) => (headers && url.startsWith(tiles) ? { url, headers } : { url }),
    });
    self.#map.touchZoomRotate.disableRotation();
    self.#map.addControl(new NavigationControl({ showCompass: false }), "top-right");
    self.#map.on("style.load", () => self.#addOurs());
    if (!isDark) dark.addEventListener("change", async () => self.#map?.setStyle(await self.#style(), { diff: false }));
    self.#map.on("click", ({ lngLat }) => self.#add([lngLat.lng, lngLat.lat]));
    self.#map.getCanvas().addEventListener("keydown", (event) => {
      if (event.key !== "Enter" || !self.#parts) return;
      event.preventDefault();
      const { lng, lat } = self.#map.getCenter();
      self.#add([lng, lat]);
    });
    return self;
  }

  /** The style of the app without what comes from other files: heights and their lines. Each region has its own layers. */
  async #style() {
    const style = await (await fetch(`/style-${this.#isDark || dark.matches ? "dark" : "light"}.json`)).json();
    const sources = {};
    for (const { id, bbox, zooms } of this.#regions) {
      const source = { type: "vector", tiles: [`${this.#tiles}/${id}/{z}/{x}/{y}`], bounds: bbox, minzoom: zooms[0], maxzoom: zooms[1] };
      sources[`basemap-${id}`] = source;
      sources[`wide-${id}`] = { ...source, maxzoom: Math.min(7, zooms[1]) };
    }
    const layers = style.layers.filter(({ id, source }) => !id.startsWith("mountain-") && [undefined, "basemap", "wide"].includes(source));
    return {
      version: 8,
      glyphs: `${location.origin}/fonts/{fontstack}/{range}.pbf`,
      sources,
      layers: layers.flatMap((layer) =>
        layer.source ? this.#regions.map(({ id }) => ({ ...layer, id: `${layer.id}-${id}`, source: `${layer.source}-${id}` })) : [layer]),
    };
  }

  #addOurs() {
    const map = this.#map;
    for (const [id, data] of Object.entries(this.#data)) map.addSource(id, { type: "geojson", data });
    const names = map.getStyle().layers.find(({ type }) => type === "symbol")?.id;
    const add = (id, source, paint, before) =>
      map.addLayer({ id, type: "line", source, layout: { "line-cap": paint["line-dasharray"] ? "butt" : "round", "line-join": "round" }, paint }, before);
    const wide = (far, near) => ["interpolate", ["linear"], ["zoom"], 9, far, 15, near];
    add("trails-edge", "trails", { "line-color": color("paper"), "line-width": wide(2.5, 7) }, names);
    add("trails", "trails", { "line-color": color("lake"), "line-width": wide(1.5, 4) }, names);
    add("sent-edge", "sent", { "line-color": color("paper"), "line-width": wide(4, 6), "line-opacity": 0.6 }, names);
    add("sent", "sent", { "line-color": color("you"), "line-width": wide(2.5, 3.5), "line-dasharray": [2.2, 1.1] }, names);
    map.addLayer({
      id: "trails-name", type: "symbol", source: "trails", minzoom: 12,
      layout: { "symbol-placement": "line", "symbol-spacing": 400, "text-field": ["get", "name"], "text-font": ["Noto Sans Medium"], "text-size": 13, "text-offset": [0, 1] },
      paint: { "text-color": color("lake"), "text-halo-color": color("paper"), "text-halo-width": 1.8 },
    });
    add("drawn-edge", "drawn", { "line-color": color("paper"), "line-width": 7 });
    add("drawn", "drawn", { "line-color": color("ink"), "line-width": 3.5 });
  }

  #set(id, data) {
    this.#data[id] = data;
    this.#map.getSource(id)?.setData(data);
  }

  #fit([west, south, east, north]) {
    const still = matchMedia("(prefers-reduced-motion: reduce)").matches;
    this.#map.fitBounds(new LngLatBounds([west, south], [east, north]), { padding: 70, maxZoom: 16, duration: still ? 0 : 600 });
  }

  /** All places, by their number in the list. */
  showAll(places, open) {
    this.clear();
    if (!places.length) return;
    this.#numbers = places.map(({ bbox }, index) => {
      const element = Object.assign(document.createElement("button"), { type: "button", className: "number", textContent: index + 1 });
      element.addEventListener("click", () => open(places[index]));
      const marker = new Marker({ element }).setLngLat([(bbox[0] + bbox[2]) / 2, (bbox[1] + bbox[3]) / 2]).addTo(this.#map);
      element.setAttribute("aria-label", `Place ${index + 1}`);
      return marker;
    });
    this.#fit([0, 1, 2, 3].map((side) => Math[side < 2 ? "min" : "max"](...places.map(({ bbox }) => bbox[side]))));
  }

  show({ bbox }, { stretches, trails }) {
    this.clear();
    const all = trails.flatMap(({ name, lines }) => lines.map((line) => ({ name, line })));
    this.#set("trails", lines(all.map(({ line }) => line), (index) => ({ name: all[index].name })));
    this.#set("sent", lines(stretches));
    this.#fit(bbox);
  }

  clear() {
    this.stopDrawing();
    for (const marker of this.#numbers) marker.remove();
    this.#numbers = [];
    for (const id of ["trails", "sent"]) this.#set(id, lines([]));
  }

  remove() {
    this.clear();
    this.#map.remove();
  }

  // Drawing. Each point is where the person put it: nothing is ever moved to a line that is there.

  /** @param {[number, number][][]} parts What was drawn before. It is changed in place. */
  draw(parts, changed) {
    this.#parts = parts;
    this.#before = [];
    this.#changed = changed;
    this.#map.getContainer().classList.add("drawing");
    // Two quick clicks are two points.
    this.#map.doubleClickZoom.disable();
    this.#redraw();
  }

  stopDrawing() {
    if (!this.#parts) return;
    this.#parts = null;
    this.#changed = () => {};
    this.#map.getContainer().classList.remove("drawing");
    this.#map.doubleClickZoom.enable();
    this.#redraw();
  }

  get canUndo() {
    return this.#before.length > 0;
  }

  undo() {
    if (!this.#parts || !this.canUndo) return;
    this.#parts.splice(0, Infinity, ...this.#before.pop());
    this.#moving = null;
    this.#redraw();
  }

  newPart() {
    this.#remember();
    this.#parts.push([]);
    this.#redraw();
  }

  #remember() {
    this.#before.push(structuredClone(this.#parts));
    this.#moving = null;
  }

  #add(place) {
    if (!this.#parts) return;
    this.#remember();
    if (!this.#parts.length) this.#parts.push([]);
    this.#parts.at(-1).push(place);
    this.#redraw();
  }

  #redraw() {
    for (const dot of this.#dots) dot.remove();
    this.#dots = (this.#parts ?? []).flatMap((part, partIndex) => part.map((_, index) => this.#dot(partIndex, index)));
    this.#drawLine();
    this.#changed();
  }

  #drawLine() {
    this.#set("drawn", lines((this.#parts ?? []).filter((part) => part.length > 1)));
  }

  #dot(partIndex, index) {
    const part = this.#parts[partIndex];
    const element = Object.assign(document.createElement("button"), { type: "button", className: "dot" });
    if (partIndex === this.#parts.length - 1 && index === part.length - 1) element.classList.add("last");
    const dot = new Marker({ element, draggable: true }).setLngLat(part[index]).addTo(this.#map);
    element.setAttribute("aria-label", `Point ${index + 1}${this.#parts.length > 1 ? ` of part ${partIndex + 1}` : ""}`);
    const follow = () => {
      const { lng, lat } = dot.getLngLat();
      part[index] = [lng, lat];
      this.#drawLine();
    };
    dot.on("dragstart", () => this.#remember());
    dot.on("drag", follow);
    dot.on("dragend", () => this.#changed());
    // Not also a new point under it.
    element.addEventListener("click", (event) => event.stopPropagation());
    element.addEventListener("keydown", (event) => {
      const [x, y] = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] }[event.key] ?? [];
      if (x !== undefined) {
        event.preventDefault();
        event.stopPropagation();
        if (this.#moving !== element) this.#remember();
        this.#moving = element;
        const by = event.shiftKey ? 10 : 2;
        const at = this.#map.project(dot.getLngLat());
        dot.setLngLat(this.#map.unproject([at.x + x * by, at.y + y * by]));
        follow();
        this.#changed();
      } else if (event.key === "Delete" || event.key === "Backspace") {
        event.preventDefault();
        event.stopPropagation();
        this.#remember();
        part.splice(index, 1);
        if (!part.length) this.#parts.splice(partIndex, 1);
        this.#redraw();
        (this.#dots.at(Math.max(0, index - 1))?.getElement() ?? this.#map.getCanvas()).focus();
      } else if (event.key === "Enter" || event.key === " ") event.stopPropagation();
    });
    return dot;
  }
}
