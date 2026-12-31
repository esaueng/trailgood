// What is beside the map. Nothing here is kept: the lines are gone when the page is closed or the command ends.
import { ReviewMap } from "/map.js";

// The secret of this run. It came in the page itself, from an address that no longer works. A reload needs it again.
const given = document.querySelector("meta[name=secret]").content;
document.querySelector("meta[name=secret]").remove();
if (given) sessionStorage.setItem("review", given);
const secret = given || sessionStorage.getItem("review");
history.replaceState(null, "", "/");

const panel = document.getElementById("panel");
const dialog = document.getElementById("ask");
let map;
let overview;
let beat;
/** Drawings by place, so that going back loses nothing, and the places that were left for now. */
const drawings = new Map();
const left = new Set();

async function ask(path, body) {
  const answer = await fetch(path, {
    method: body ? "POST" : "GET",
    body: body && JSON.stringify(body),
    headers: { "TrailGood-Review": secret ?? "", ...(body && { "Content-Type": "application/json" }) },
    cache: "no-store",
  });
  if (!answer.ok) throw Object.assign(new Error((await answer.text()) || "That didn't work."), { status: answer.status });
  return answer;
}
const get = async (path, body) => (await ask(path, body)).json();

// Words

const count = (number, one, many = `${one}s`) => `${number.toLocaleString("en-US")} ${number === 1 ? one : many}`;
const howFar = (m) => (m < 402 ? `${Math.max(10, Math.round(m / 3.048) * 10)} ft` : `${(m / 1609.344).toFixed(1)} mi`);
const where = ({ near }) => (!near ? "Away from our trails" : near.off < 100 ? `By ${near.name}` : `${howFar(near.off)} from ${near.name}`);
const showing = ({ lines, same }) =>
  lines.length === 1 ? "1 line" : same === lines.length ? `${same} lines` : `${lines.length} lines, up to ${same} on the same stretch`;
const oneHiker = "Several can be from one person. We can't know.";

// Pieces of the page

function element(tag, properties = {}, ...children) {
  const { on = {}, ...rest } = properties;
  const made = Object.assign(document.createElement(tag), rest);
  for (const [event, act] of Object.entries(on)) made.addEventListener(event, act);
  made.append(...children.flat().filter((child) => child !== null && child !== undefined && child !== false));
  return made;
}
const text = (words, className = "") => element("p", { className }, words);
const button = (words, click, className = "") => element("button", { type: "button", className, on: { click } }, words);
const heading = (words) => element("h1", { tabIndex: -1 }, words);

/** Another view. The heading gets the focus, so that the keyboard and VoiceOver go on from there. */
function show(...children) {
  panel.replaceChildren(...children.flat().filter(Boolean));
  panel.scrollTop = 0;
  panel.querySelector("h1")?.focus();
}

const credit = () =>
  element("footer", {}, element("details", {
    on: {
      toggle: async ({ target }) => {
        if (target.open && !target.querySelector("pre")) target.append(element("pre", {}, await (await ask("/api/attribution")).text().catch(() => "Not known")));
      },
    },
  }, element("summary", {}, "Map data © OpenStreetMap contributors, and others")));

// The list

function showList(note) {
  const { places, nothingNew, uncompared, unreadable, more, offline, waiting, unsure, invented } = overview;
  map?.showAll(places, showPlace);
  const several = places.filter(({ same }) => same > 1);
  const single = places.filter(({ same }) => same === 1);
  const list = (title, some) => some.length > 0 && [
    element("h2", {}, title),
    element("ul", { className: "places" }, some.map((place) => element("li", {}, element("button", { type: "button", className: "place", on: { click: () => showPlace(place) } },
      element("span", { className: "number" }, String(places.indexOf(place) + 1)),
      element("span", {}, where(place)),
      element("small", {}, `${showing(place)}, ${howFar(place.length)}${place.beside ? ", beside our trail" : ""}${left.has(place.id) ? ". Left for now" : ""}`))))),
  ];
  show(
    heading(waiting ? `${count(waiting, "line waits", "lines wait")}` : "No lines wait"),
    note && element("p", { className: note.care ? "care" : "", role: "status" }, note.words),
    invented && text("These are invented, to try the page.", "care"),
    waiting > 1 && text(oneHiker, "soft"),
    offline && text("No connection. These are the maps from last time.", "care"),
    unsure.length > 0 && [
      text(`For ${count(unsure.length, "more line")}, Cloudflare didn't say whether ${unsure.length === 1 ? "it is" : "they are"} finished. Finishing again does no harm.`, "care"),
      button(`Finish ${count(unsure.length, "line")} again`, () => finish(unsure), "stop"),
    ],
    list("On no map we have, several lines", several),
    list("On no map we have, one line", single),
    nothingNew.length > 0 && [
      element("h2", {}, "Nothing new"),
      text(`${count(nothingNew.length, "line follows", "lines follow")} trails, paths and roads that are on our maps. No need to open ${nothingNew.length === 1 ? "it" : "them"}.`),
      button(`Finish ${nothingNew.length === 1 ? "this line" : `these ${nothingNew.length} lines`}`, () => finish(nothingNew), "stop"),
    ],
    uncompared.map(({ why, lines }) => text(`${count(lines, "line")} can't be compared. ${why}`, "care")),
    unreadable > 0 && text(`${count(unreadable, "file isn't a line", "files aren't lines")} that we can read. ${unreadable === 1 ? "It stays" : "They stay"} as ${unreadable === 1 ? "it is" : "they are"}.`, "care"),
    more > 0 && text(`${count(more, "more line waits", "more lines wait")}. Finish some of these, then run pnpm review again.`),
    waiting + unsure.length > 0 && credit(),
  );
}

// One place

const key = (drawing) => element("ul", { className: "key" },
  element("li", { className: "sent" }, "Sent"), element("li", {}, "Our trails"), drawing && element("li", { className: "drawn" }, "Your drawing"));

let current;
async function showPlace(place) {
  current = place;
  let detail;
  try {
    detail = await get(`/api/places/${place.id}`);
  } catch {
    return refresh({ words: "This place has changed. Here is what there is now.", care: true });
  }
  if (current !== place) return;
  map?.show(place, detail);
  const { lines, length, beside, outside } = place;
  const one = lines.length === 1;
  const follows = ({ trails, base, neither }) =>
    [[trails, "along our trails"], [base, "along paths or roads of the base map"], [neither, "along neither"]].filter(([m]) => m >= 100).map(([m, what]) => `${howFar(m)} ${what}`).join(", ");
  show(
    button("‹ All places", () => showList(), "back"),
    heading(beside ? "Beside our trail" : "On no map we have"),
    text(`${where(place)}. ${showing(place)}, about ${howFar(length)}.`),
    beside && text(`Runs beside ${beside.name} for ${howFar(beside.length)}, about ${howFar(beside.off)} off. Our line can be wrong there, or this is another path.`, "care"),
    outside && text("A part is outside our maps, so nobody can compare that part.", "care"),
    text(one ? "One hike alone doesn't show that a trail is there, or that it is allowed." : `${oneHiker} No number of lines shows that a trail is allowed.`, "soft"),
    key(false),
    element("div", { className: "steps" },
      button(drawings.has(place.id) ? "Go on drawing" : "Draw a line", () => showDrawing(place, detail), "main"),
      button("Leave it for now", () => leave(place)),
      button("Nothing to use", () => finish(lines, detail.elsewhere), "stop")),
    element("details", {}, element("summary", {}, one ? "What the line follows" : "What each line follows"),
      element("ul", {}, detail.each.map((along) => element("li", {}, follows(along))))),
    credit(),
  );
}

function leave(place) {
  left.add(place.id);
  const next = overview.places.find(({ id }) => !left.has(id));
  if (next) showPlace(next);
  else showList();
}

// Finishing

/** Asks once, and says exactly what goes. */
function finish(lines, elsewhere = 0) {
  const what = count(lines.length, "line");
  const [it, them] = lines.length === 1 ? ["It is", "it"] : ["They are", "them"];
  const problem = element("p", { role: "status" });
  const go = button(`Finish ${what}`, async () => {
    go.disabled = keep.disabled = true;
    problem.textContent = "Finishing";
    let result;
    try {
      result = await get("/api/finish", { lines });
    } catch (error) {
      go.disabled = keep.disabled = false;
      problem.textContent = error.status ? error.message : "No answer. Look at the Terminal.";
      return;
    }
    dialog.close();
    const { finished, left: still, unsure, problems } = result;
    await refresh({
      care: still + unsure > 0,
      words: [
        finished > 0 && `${count(finished, "line is", "lines are")} finished.`,
        still > 0 && `${count(still, "line is", "lines are")} still there. ${problems.join(" ")} Try again.`,
        unsure > 0 && `We don't know about ${count(unsure, "line")}.`,
      ].filter(Boolean).join(" "),
    });
  }, "stop main");
  const keep = button(`Keep ${them}`, () => dialog.close());
  dialog.replaceChildren(
    element("h2", { id: "ask-title" }, `Finish ${what}?`),
    text(`${it} deleted for good, and a small mark takes ${lines.length === 1 ? "its" : "their"} place. This can't be undone.`),
    ...(elsewhere ? [text(`${lines.length === 1 ? "It also shows" : "They also show"} ${count(elsewhere, "other place")} in the list, and ${lines.length === 1 ? "goes" : "go"} from there too.`, "care")] : []),
    problem,
    element("div", { className: "row" }, keep, go),
  );
  dialog.showModal();
  keep.focus();
}
dialog.addEventListener("cancel", (event) => {
  // Not while it is at it.
  if (dialog.querySelector("button:disabled")) event.preventDefault();
});

// Drawing

function showDrawing(place, detail) {
  if (!drawings.has(place.id)) drawings.set(place.id, { parts: [], name: "", accuracy: "15", alsoShown: "", corrects: place.beside?.id ?? null });
  const drawing = drawings.get(place.id);
  const several = place.same > 1;
  const undo = button("Undo", () => map.undo());
  const part = button("New part", () => map.newPart());
  const state = element("p", { className: "soft", role: "status" });
  const save = element("button", { type: "submit", className: "main" }, "Save the drawing");
  const problem = element("p", { role: "alert" });

  const input = (id, label, hint, more) => {
    const field = element("input", { id, autocomplete: "off", value: drawing[id], ...more, on: { input: () => (drawing[id] = field.value) } });
    return element("div", { className: "field" }, element("label", { htmlFor: id }, label), hint, field);
  };
  const linkHint = element("span", { className: "soft" });
  const which = element("select", { ariaLabel: "Which trail", on: { change: () => (drawing.corrects = which.value) } },
    detail.near.map(({ id, name }) => element("option", { value: id, selected: id === drawing.corrects }, name)));
  const kind = (value, label) => element("label", { className: "choice" },
    element("input", { type: "radio", name: "kind", checked: (drawing.corrects !== null) === value, on: { change: () => choose(value) } }), label);
  const choose = (better) => {
    drawing.corrects = better ? which.value : null;
    which.hidden = !better;
    linkHint.textContent = better || several ? "Only if there is one." : "Needed, as one line alone isn't enough.";
  };

  show(
    button("‹ Back", () => showPlace(place), "back"),
    heading("Draw a line"),
    text("Click on the map to put a point. Drag a point to move it."),
    element("details", {}, element("summary", {}, "With the keyboard"),
      text("On the map: arrow keys move it, + and − zoom, and Enter puts a point in the middle. On a point: arrow keys move it, and Delete takes it away.")),
    key(true),
    element("div", { className: "row" }, undo, part),
    state,
    element("form", {
      noValidate: true,
      on: {
        submit: async (event) => {
          event.preventDefault();
          problem.textContent = "";
          problem.className = "";
          save.disabled = true;
          const { name, accuracy, alsoShown, corrects } = drawing;
          const parts = drawing.parts.filter((points) => points.length);
          try {
            const { path } = await get(`/api/places/${place.id}/draft`, { name, accuracy: Number(accuracy), alsoShown: alsoShown || null, corrects, parts });
            drawings.delete(place.id);
            showSaved(place, detail, path);
          } catch (error) {
            save.disabled = false;
            problem.className = "care";
            problem.textContent = error.status ? error.message : "No answer. Look at the Terminal.";
          }
        },
      },
    },
      element("fieldset", {}, element("legend", {}, "What is it?"), kind(false, "A trail we don't have"),
        detail.near.length > 0 && [kind(true, "A better line for"), which]),
      input("name", "Name", null, { maxLength: 100 }),
      input("alsoShown", "Link of a public source that shows it", linkHint, { type: "url", placeholder: "https://" }),
      input("accuracy", "How far off it can be, in meters", null, { type: "number", min: 10, max: 100, step: 1 }),
      problem, save),
  );
  choose(drawing.corrects !== null && detail.near.some(({ id }) => id === drawing.corrects));
  map?.draw(drawing.parts, () => {
    const points = drawing.parts.flat().length;
    undo.disabled = !map.canUndo;
    part.disabled = (drawing.parts.at(-1)?.length ?? 0) < 2;
    save.disabled = !drawing.parts.some((one) => one.length > 1);
    state.textContent = points ? `${count(points, "point")}${drawing.parts.length > 1 ? ` in ${drawing.parts.length} parts` : ""}` : "No points yet";
  });
}
addEventListener("keydown", (event) => {
  if (!(event.metaKey || event.ctrlKey) || event.shiftKey || event.key !== "z" || event.target.matches?.("input")) return;
  event.preventDefault();
  map?.undo();
});

function showSaved(place, detail, path) {
  map?.stopDrawing();
  const what = count(place.lines.length, "line");
  show(
    heading("Saved"),
    text("Only on this computer, with nothing but what you drew and typed:"),
    element("code", {}, path),
    element("h2", {}, "What comes next"),
    element("ol", {},
      element("li", {}, "Copy the file into surveys/ of trailgood-data, on a new branch."),
      element("li", {}, "Open a pull request there. A person reviews it. Nothing is published before that."),
      element("li", {}, `Finish the ${what} here, if you are done with ${place.lines.length === 1 ? "it" : "them"}.`)),
    element("div", { className: "steps" },
      button("Leave it for now", () => leave(place), "main"),
      button(`Finish ${what}`, () => finish(place.lines, detail.elsewhere), "stop")),
  );
}

// Coming and going

async function refresh(note) {
  overview = await get("/api/overview");
  showList(note);
}

/** When the command has ended, the lines go from the page too. */
function ended(words) {
  clearInterval(beat);
  dialog.close();
  map?.remove();
  map = undefined;
  drawings.clear();
  overview = undefined;
  document.getElementById("map").hidden = true;
  show(heading("This has ended"), text(words));
}

async function start() {
  if (!secret) return ended("Run pnpm review in share/ to look at the lines.");
  const state = panel.querySelector("p");
  try {
    for (;;) {
      overview = await get("/api/overview");
      if (!overview.doing) break;
      state.textContent = overview.doing;
      await new Promise((go) => setTimeout(go, 400));
    }
  } catch {
    return ended("Run pnpm review in share/ to look at the lines.");
  }
  if (overview.problem) return show(heading("That didn't work"), text(overview.problem, "care"));
  if (overview.regions.length) {
    try {
      map = await ReviewMap.open("map", overview.regions, secret);
    } catch {
      return show(heading("That didn't work"), text("This browser can't show the map.", "care"));
    }
  }
  showList();
  let missed = 0;
  beat = setInterval(async () => {
    try {
      await get("/api/overview");
      missed = 0;
    } catch {
      if ((missed += 1) > 1) ended("The lines are gone from this page. Run pnpm review to look again.");
    }
  }, 3000);
}
start();
