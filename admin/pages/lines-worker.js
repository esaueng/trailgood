// Everything heavy, away from the page so that it stays quick: getting the lines, comparing them with our trails and maps, and the tiles.
// The lines are here, in memory, and nowhere else in the browser.
import { Session } from "../../share/review/session.js";
import { isIn } from "../../share/review/regions.js";
import { inWords } from "../../share/plain.js";
import { get } from "./ask.js";
import { BrowserMaps } from "./browser-maps.js";
import { askedFor, isLive } from "./drawn.js";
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
  /** Which of these drawings the published trails have. */
  async live(drafts) {
    await maps.open();
    const found = drafts.map(() => false);
    for (const region of maps.index.regions) {
      const here = drafts.map((draft, index) => [draft, index]).filter(([draft, index]) => !found[index] && isIn(draft.features[0].geometry.coordinates[0], region.bbox));
      if (!here.length) continue;
      const { features } = await json(region.trails);
      for (const [draft, index] of here) found[index] = isLive(draft, features);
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
