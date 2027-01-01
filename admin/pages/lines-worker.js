// Everything heavy, away from the page so that it stays quick: getting the lines, comparing them with our trails and maps, and the tiles.
// The lines are here, in memory, and nowhere else in the browser.
import { Session } from "../../share/review/session.js";
import { isIn } from "../../share/review/regions.js";
import { inWords } from "../../share/plain.js";
import { get } from "./ask.js";
import { BrowserMaps } from "./browser-maps.js";
import { askedFor, inTrails } from "./drawn.js";
import { json } from "./public-files.js";
import { Sent } from "./sent.js";

const maps = new BrowserMaps();
let session;

const can = {
  /** Goes on by itself. `overview` says how far it is. */
  start() {
    if (session && !session.problem) return;
    session = new Session({ storage: new Sent(), maps, save: (draft) => get("/api/drawings/save", askedFor(draft)) });
    session.start();
  },
  overview: () => session.overview(),
  place: (id) => session.place(id),
  finish: (numbers) => session.finish(numbers),
  saveDraft: (id, drawn) => session.saveDraft(id, drawn),
  async attribution() {
    await maps.open();
    return maps.attribution();
  },
  async regions() {
    await maps.open();
    return maps.index.regions.map(({ id, name, bbox }) => ({ id, name, bbox }));
  },
  /** The map of one region with its trails, to draw on. */
  async region(id) {
    await maps.open();
    const region = maps.index.regions.find((one) => one.id === id);
    const [trails] = await Promise.all([maps.trailsIn([region]), maps.openMap(region)]);
    return { trails, region: { id, bbox: region.bbox, zooms: maps.zooms(id) } };
  },
  tile: async (...which) => (await maps.tile(...which))?.buffer ?? null,
  /** What the published trails have of each of these drawings (drawn.js). */
  async live(drafts) {
    await maps.open();
    const trails = new Map();
    const found = [];
    for (const draft of drafts) {
      const places = draft.features.flatMap(({ geometry }) => geometry.coordinates);
      const regions = maps.index.regions.filter(({ bbox }) => places.some((place) => isIn(place, bbox)));
      for (const { id, trails: file } of regions) if (!trails.has(id)) trails.set(id, (await json(file)).features);
      found.push(inTrails(draft, regions.flatMap(({ id }) => trails.get(id))));
    }
    return found;
  },
};

addEventListener("message", async ({ data: { id, call, given } }) => {
  try {
    const result = await can[call](...given);
    postMessage({ id, result }, { transfer: result instanceof ArrayBuffer ? [result] : [] });
  } catch (error) {
    // Only words that are made for people. Anything else could quote a line.
    postMessage({ id, problem: inWords(error), status: error.status ?? 400 });
  }
});
