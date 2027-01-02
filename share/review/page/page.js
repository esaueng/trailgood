// What is beside the map. Nothing here is kept: the lines are gone when the page is closed or the command ends.
import { ReviewMap } from "/map.js";
import { begin, element, heading, setWhat, show, showList, text } from "/views.js";

// The secret of this run. It came in the page itself, from an address that no longer works. A reload needs it again.
const given = document.querySelector("meta[name=secret]").content;
document.querySelector("meta[name=secret]").remove();
if (given) sessionStorage.setItem("review", given);
const secret = given || sessionStorage.getItem("review");
history.replaceState(null, "", "/");

const panel = document.getElementById("panel");
const dialog = document.getElementById("ask");
let map;
let beat;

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

begin({
  panel, dialog, get,
  attribution: async () => (await ask("/api/attribution")).text(),
  words: {
    noAnswer: "No answer. Look at the Terminal.",
    more: "run pnpm review again",
    saved: ({ path }, finish) => [
      text("Only on this computer, with nothing but what you drew and typed:"),
      element("code", {}, path),
      element("h2", {}, "What comes next"),
      element("ol", {},
        element("li", {}, "Copy the file into surveys/ of trailgood-data, on a new branch."),
        element("li", {}, "Open a pull request there. A person reviews it. Nothing is published before that."),
        element("li", {}, finish)),
    ],
  },
});

/** When the command has ended, the lines go from the page too. */
function ended(words) {
  clearInterval(beat);
  dialog.close();
  map?.remove();
  map = undefined;
  setWhat();
  document.getElementById("map").hidden = true;
  show(heading("This has ended"), text(words));
}

async function start() {
  if (!secret) return ended("Run pnpm review in share/ to look at the lines.");
  const state = panel.querySelector("p");
  let overview;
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
      map = await ReviewMap.open("map", overview.regions, {
        tiles: `${location.origin}/api/tiles`,
        // Only the page itself knows it.
        headers: { "TrailGood-Review": secret },
      });
    } catch {
      return show(heading("That didn't work"), text("This browser can't show the map.", "care"));
    }
  }
  setWhat(overview, map);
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
