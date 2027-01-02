// New trails: the lines that hikers sent, drawing a trail, and where the drawn ones are. What can be done with the lines is the same as in
// `pnpm review`, and comes from there (../../share/review/page/views.js). The heavy part runs in lines-worker.js.
import { ReviewMap, serveTiles } from "../../share/review/page/map.js";
import { begin, button, count, element, heading, setWhat, show, showDrawing, showList, text } from "../../share/review/page/views.js";
import { get, Problem } from "./ask.js";
import { readDrawings } from "./drawings.js";
import { askedFor } from "./drawn.js";
import { away, dialog, fill, load, panel, sign, sure, tried } from "./frame.js";
import { day } from "./words.js";

const container = document.getElementById("map");

// The worker

const worker = new Worker("/lines-worker.js", { type: "module" });
const open = new Map();
let asked = 0;
worker.addEventListener("message", ({ data: { id, result, problem, status } }) => {
  const { done, fail } = open.get(id);
  open.delete(id);
  if (problem) fail(new Problem(status, problem));
  else done(result);
});
worker.addEventListener("error", () => {
  for (const { fail } of open.values()) fail(new Problem(500, "Something went wrong here. Load the page again."));
  open.clear();
});
/** Runs one of the calls of lines-worker.js. */
const call = (name, ...given) =>
  new Promise((done, fail) => {
    asked += 1;
    open.set(asked, { done, fail });
    worker.postMessage({ id: asked, call: name, given });
  });
const lines = Object.fromEntries(["start", "overview", "place", "finish", "saveDraft", "attribution", "regions", "region", "tile", "live"].map((name) => [name, (...given) => call(name, ...given)]));

serveTiles((...which) => lines.tile(...which));

// The map next to what is said

let map;
/** Goes up with each view, so that one that was left can't come back when its files are there. */
let turn = 0;

async function mapOf(regions) {
  map?.remove();
  map = undefined;
  container.replaceChildren();
  container.hidden = false;
  try {
    map = await ReviewMap.open(container, regions, { tiles: "ours:/", isDark: true });
  } catch {
    throw new Problem(400, "This browser can't show the map.");
  }
  return map;
}

function toMap() {
  document.body.classList.add("mapping");
  panel.scrollTop = 0;
  return (turn += 1);
}

/** Back to the page without a map. */
function leave(to = "") {
  turn += 1;
  map?.remove();
  map = undefined;
  setWhat({}, undefined);
  container.hidden = true;
  document.body.classList.remove("mapping");
  history.replaceState(null, "", `/trails${to}`);
  return start();
}
const back = () => button("‹ New trails", () => leave(), "back");

// A drawing is only in this page until it is saved.
addEventListener("beforeunload", (event) => {
  if (container.querySelector(".dot")) event.preventDefault();
});

// The lines

const number = (path) => Number(path.split("/")[3]);
/** What the views ask for, as `pnpm review` has it at these addresses. */
const views = async (path, body) => {
  if (path === "/api/overview") return lines.overview();
  if (path === "/api/finish") return lines.finish(body.lines);
  if (path.endsWith("/draft")) return lines.saveDraft(number(path), body);
  const place = await lines.place(number(path));
  if (!place) throw new Problem(404, "This place isn't there any more.");
  return place;
};

const next = (...more) => [
  element("h2", {}, "What comes next"),
  element("ol", {}, [
    "On your computer, run pnpm take in the folder admin. It puts the drawing into a checkout of trailgood-data.",
    "Open a pull request there. A person reviews it. Nothing is published before that.",
    ...more,
  ].map((words) => element("li", {}, words))),
];

begin({
  panel,
  dialog,
  get: views,
  attribution: () => lines.attribution(),
  words: {
    noAnswer: "That didn't work. Try again.",
    more: "load the page again",
    above: () => [back()],
    saved: (_, finish) => [text("The drawing is kept here, with nothing but what you drew and typed. No sent line is in it."), ...next(finish)],
  },
});

async function showLines() {
  const mine = toMap();
  history.replaceState(null, "", "/trails#lines");
  const state = element("p", { role: "status" }, "Starting");
  show(back(), heading("Lines that hikers sent"), state);
  container.hidden = true;
  try {
    await lines.start();
    let overview;
    for (;;) {
      overview = await lines.overview();
      if (mine !== turn) return;
      if (!overview.doing) break;
      state.textContent = overview.doing;
      await new Promise((go) => setTimeout(go, 300));
    }
    if (overview.problem) throw new Problem(400, overview.problem);
    const on = overview.regions.length ? await mapOf(overview.regions) : undefined;
    if (mine !== turn) return;
    setWhat(overview, on);
    showList();
  } catch (error) {
    if (mine === turn) failed(error, showLines);
  }
}

const failed = (error, again) =>
  show(back(), heading("That didn't work"), element("p", { className: "care", role: "alert" }, error.status === undefined ? "Something went wrong here." : error.message), button("Try again", again));

// Drawing without a line, and changing a drawing

const FIELDS = {
  name: ["name", "Name of the trail", null, { maxLength: 100 }],
  accuracy: ["accuracy", "How far off it can be, in meters", hint("10 to 50."), { type: "number", min: 10, max: 50, step: 1 }],
  alsoShown: ["alsoShown", "Link of a public source that shows it", hint("Only if there is one."), { type: "url", placeholder: "https://" }],
  source: ["source", "Link of the source", null, { type: "url", placeholder: "https://" }],
  owner: ["owner", "Who made it", hint("Such as U.S. Geological Survey."), { maxLength: 100 }],
  title: ["title", "What it is", hint("Such as laser scan of the ground."), { maxLength: 100 }],
  dated: ["dated", "From when it is", hint("Such as May 2018."), { maxLength: 100 }],
  terms: ["terms", "The terms that let us use it", hint("Such as public domain."), { maxLength: 100 }],
};
function hint(words) {
  return element("span", { className: "soft" }, words);
}

/** The trail that is being drawn without a line. It stays while the page is open. */
let own = null;

async function chooseRegion() {
  const mine = (turn += 1);
  await load("Draw a trail", async () => {
    const regions = await lines.regions();
    if (mine !== turn) return;
    const which = element("select", { id: "region" }, regions.map(({ id, name }) => element("option", { value: id, selected: id === own?.region }, name)));
    fill(
      button("‹ New trails", () => leave(), "back"),
      heading("Draw a trail"),
      text("From a public source that shows it, such as a map of the park or a laser scan of the ground. Open the source next to this page, and draw by hand what it shows."),
      text("Don't draw from a source whose terms don't allow it. Most printed maps and other apps don't.", "care"),
      element("form", {
        on: {
          submit: (event) => {
            event.preventDefault();
            own ??= { parts: [], name: "", source: "", owner: "", title: "", dated: "", terms: "", accuracy: "15" };
            own.region = which.value;
            drawOn(own.region, {
              drawing: own,
              fields: ["name", "source", "owner", "title", "dated", "terms", "accuracy"],
              save: async (drawn) => {
                await get("/api/drawings/save", { kind: "source", drawn });
                own = null;
              },
            });
          },
        },
      }, element("div", { className: "field" }, element("label", { htmlFor: "region" }, "Where is it?"), which), element("button", { type: "submit", className: "main" }, own?.parts.length ? "Go on drawing" : "Open the map")),
    );
    panel.querySelector("h1").focus();
  });
}

/** The map of a region with our trails, and a drawing on it. `at` is what to look at first. */
async function drawOn(region, { drawing, fields, save, at }) {
  const mine = toMap();
  container.hidden = true;
  show(back(), heading("Draw a line"), element("p", { role: "status" }, "Getting the map and our trails"));
  try {
    const { trails, region: shown } = await lines.region(region);
    if (mine !== turn) return;
    const on = await mapOf([shown]);
    if (mine !== turn) return;
    setWhat({}, on);
    on.show({ bbox: at ?? shown.bbox }, { stretches: [], trails });
    showDrawing({
      drawing,
      // The one that is new stays while the page is open.
      back: () => (drawing !== own && on.canUndo ? sure("Leave without saving?", "What you changed here is lost.", "Leave", () => leave()) : leave()),
      key: element("ul", { className: "key" }, element("li", {}, "Our trails"), element("li", { className: "drawn" }, "Your drawing")),
      fields: fields.map((name) => FIELDS[name]),
      save: async (parts) => {
        const drawn = Object.fromEntries(fields.map((name) => [name, drawing[name]]));
        await save({ ...drawn, parts, accuracy: Number(drawing.accuracy) });
        on.stopDrawing();
        show(heading("Saved"), text("The drawing is kept here, with nothing but what you drew and typed."), ...next(), element("div", { className: "steps" }, button("To the drawn trails", () => leave("#drawn"), "main")));
      },
    });
  } catch (error) {
    if (mine === turn) failed(error, () => drawOn(region, { drawing, fields, save, at }));
  }
}

async function change({ id, etag, draft }) {
  const asked = askedFor(draft);
  const isReport = asked.kind === "hikers";
  const drawing = Object.fromEntries(Object.entries(asked.drawn).map(([name, value]) => [name, name === "parts" ? structuredClone(value) : String(value ?? "")]));
  const places = drawing.parts.flat();
  const side = (index, pick) => pick(...places.map((place) => place[index]));
  const at = [side(0, Math.min), side(1, Math.min), side(0, Math.max), side(1, Math.max)];
  const regions = await lines.regions();
  const region = regions.find(({ bbox: [west, south, east, north] }) => at[0] >= west && at[1] >= south && at[2] <= east && at[3] <= north) ?? regions[0];
  await drawOn(region.id, {
    drawing,
    at,
    fields: isReport ? ["name", "alsoShown", "accuracy"] : ["name", "source", "owner", "title", "dated", "terms", "accuracy"],
    save: (drawn) => get("/api/drawings/save", { ...asked, drawn: { ...asked.drawn, ...drawn, ...(isReport && { alsoShown: drawn.alsoShown || null }) }, id, etag }),
  });
}

// The page

function drawnList(all, live) {
  if (!all.length) return text("Nothing is drawn yet.");
  return element("ul", { className: "states" }, all.map((one) => {
    const { id, etag, state, saved, taken, file, draft } = one;
    const found = live?.get(id);
    const isLive = found === "all" || found === "most";
    const { name } = draft.features[0].properties;
    const link = draft.kind === "field_report" ? draft.also_shown : draft.source;
    const isReady = state === "ready";
    const where = isReady ? `Drawn on ${day(new Date(saved))}. It waits for pnpm take on your computer.`
      : isLive ? `Live: the published trails have ${found === "all" ? "this line" : "most of this line"}.`
        : `Taken into the trail data on ${day(new Date(taken))}, as ${file}. ${!live ? "We couldn't check whether the published trails have it." : found === "near" ? "The app has a trail here, but not with this line." : "The published trails don't have this line yet."}`;
    return element("li", {},
      sign(false, isReady ? "1" : isLive ? "3" : "2"),
      element("div", {},
        element("h3", {}, name),
        text(where, "soft"),
        text(`${draft.kind === "field_report" ? `${draft.corrects ? "A better line for a trail we have" : "A trail we don't have"}, with the help of lines that hikers sent.` : `From ${draft.title}, ${draft.owner}.`}`, "soft"),
        link && element("p", {}, away(link, "The public source"))),
      element("div", { className: "row" },
        isReady && button("Change", () => change(one)),
        button("Remove", () => sure(`Remove “${name}”?`, isReady ? "The drawing is deleted for good. This can't be undone." : "It goes from this list only. What is in trailgood-data stays.", "Remove it", async () => {
          await get("/api/drawings/remove", { id, etag });
          await start();
        }), "stop")));
  }));
}

async function start() {
  const mine = (turn += 1);
  await load("New trails", async () => {
    const [waiting, drawings] = await Promise.all([tried(get("/api/lines/count")), tried(readDrawings())]);
    const taken = (drawings.value ?? []).filter(({ state }) => state === "taken");
    const found = taken.length ? (await tried(lines.live(taken.map(({ draft }) => draft)))).value : [];
    if (mine !== turn) return;
    const live = found && new Map(taken.map(({ id }, index) => [id, found[index]]));
    fill(
      heading("New trails"),
      element("h2", {}, "Lines that hikers sent"),
      waiting.problem ? text(waiting.problem, "care") : text(waiting.value.waiting ? `${count(waiting.value.waiting, "line waits", "lines wait")}.` : "No lines wait."),
      text("A line only shows you where to look. It is never published as it was sent. One line alone doesn't show that a trail is there, so a new trail needs more than one line or a public source.", "soft"),
      waiting.value?.waiting > 0 && element("div", { className: "row" }, button("Look at the lines", showLines, "main")),
      element("h2", {}, "Draw a trail"),
      text("When a public source shows one that we don't have."),
      element("div", { className: "row" }, button(own?.parts.length ? "Go on drawing" : "Draw a trail", chooseRegion)),
      element("h2", { id: "drawn" }, "Drawn trails"),
      text("Each goes through three steps: 1 drawn, 2 taken into the trail data, 3 live.", "soft"),
      drawings.problem ? text(drawings.problem, "care") : drawnList(drawings.value, live),
    );
  });
}

if (location.hash === "#lines") await showLines();
else await start();
