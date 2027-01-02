// What waits for the owner, and the few numbers that matter.
import { button, element, heading, text } from "../../share/review/page/parts.js";
import { get } from "./ask.js";
import { readDrawings } from "./drawings.js";
import { fill, load, numbers, sign, tried } from "./frame.js";
import { issues } from "./github.js";
import { json, openIndex, openWeather } from "./public-files.js";
import { whatWaits } from "./waits.js";
import { number } from "./words.js";

/** Everything that is asked, and what it is called when it can't be read. Each by itself. */
const ASKED = {
  servers: ["the servers", () => get("/api/servers")],
  index: ["the trail data", () => openIndex()],
  indexSource: [null, () => openIndex("index-source")],
  weather: ["the weather", () => openWeather()],
  weatherSource: [null, () => openWeather("weather-source")],
  issues: ["the issues at GitHub", issues],
  lines: ["the lines that hikers sent", async () => (await get("/api/lines/count")).waiting],
  // Of these two only how many, and null while they aren't switched on.
  alerts: ["the alerts", () => get("/api/held/count").then((alerts) => (alerts.on ? alerts : null))],
  photos: ["the photos that hikers sent", () => get("/api/photos/count").then((photos) => (photos.on ? photos : null))],
  drawings: ["the drawn trails", readDrawings],
  dates: ["the dates", async () => (await get("/api/dates")).dates],
  app: ["TestFlight", () => get("/api/app").then((app) => (app.connected ? (app.problem ? Promise.reject(new Error()) : app) : null))],
};

const row = ({ care, isAlarm, title, words, href }) =>
  element("li", { className: isAlarm ? "alarm" : "" }, element("a", { href }, sign(care, care ? "!" : "→", isAlarm), element("span", {}, element("strong", {}, title), words && element("small", {}, words))));

await load("Today", async () => {
  const found = {};
  const missing = [];
  await Promise.all(Object.entries(ASKED).map(async ([name, [words, read]]) => {
    const { value, problem } = await tried(read());
    found[name] = value ?? null;
    if (problem && words) missing.push(words);
  }));
  const waits = whatWaits(found);
  const catalog = found.index && (await tried(json(found.index.catalog))).value;
  const closures = found.index && (await tried(json(found.index.closures))).value;
  const isClosed = ({ access }) => ["closed", "partly_closed"].includes(access.status);
  const few = [
    catalog && ["Trails in the app", number(catalog.hikes.length)],
    closures && ["Closed or partly closed", number(Object.values(closures.hikes).filter(isClosed).length)],
    found.app?.testers != null && ["Testers", number(found.app.testers)],
    found.app?.build && found.app.build.installs !== null && ["Installs of the newest build", number(found.app.build.installs)],
  ].filter(Boolean);
  const all = Object.values(ASKED).filter(([words]) => words).map(([words]) => words);
  const notRead = missing.length > 0 && text(
    missing.length === all.length ? "Nothing could be checked. Look at your connection." : `We couldn't check ${list(all.filter((words) => missing.includes(words)))}.`, "care");
  fill(
    heading("Today"),
    waits.length
      ? [text("This waits for you, most important first.", "soft"), element("ul", { className: "waits" }, waits.map(row))]
      : missing.length < all.length && text(missing.length ? "Nothing else waits, as far as we could check." : "Nothing waits. Go for a hike."),
    notRead,
    missing.length > 0 && element("div", { className: "row" }, button("Check again", () => location.reload())),
    few.length > 0 && [element("h2", {}, "In numbers"), numbers(few)],
  );
});

function list(words) {
  return words.length < 2 ? words.join("") : `${words.slice(0, -1).join(", ")} and ${words.at(-1)}`;
}
