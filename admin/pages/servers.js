// Whether the three addresses answer, how old their files are, and daily totals.
import { element, heading, text } from "../../share/review/page/parts.js";
import { get } from "./ask.js";
import { columns } from "./chart.js";
import { fill, load, numbers, states, tried } from "./frame.js";
import { openIndex, openWeather } from "./public-files.js";
import { late, OLD_TRAILS, OLD_WEATHER, SERVERS } from "./waits.js";
import { dayOf, day, moment, number, size } from "./words.js";

const WHAT = { data: "The maps, trails, closures and weather of the app", share: "Takes the hikes that people send", site: "The website" };

await load("Servers", async () => {
  const [servers, index, indexSource, weather, weatherSource, counts] = await Promise.all([
    tried(get("/api/servers")), tried(openIndex()), tried(openIndex("index-source")), tried(openWeather()), tried(openWeather("weather-source")), tried(get("/api/servers/numbers")),
  ]);
  const now = new Date();
  const file = (title, { value, problem }, source, old) => {
    if (!value) return { care: true, title, words: problem };
    const isLate = late(value, source.value, old, now);
    return {
      care: isLate !== null,
      title,
      words: [`Made ${moment(new Date(value.edition * 1000), now)}.`, isLate, source.problem && "We couldn't check whether newer ones wait to be copied."],
    };
  };
  fill(
    heading("Servers"),
    servers.problem ? text(servers.problem, "care") : states(servers.value.map(({ id, state, status }) => ({
      care: state !== "answers",
      title: SERVERS[id].name,
      words: [WHAT[id], state === "answers" ? "Answers." : `${state === "silent" ? "Doesn't answer." : `Doesn't answer as it should (${status}).`} ${SERVERS[id].what}`],
    }))),
    element("h2", {}, "How old the files are"),
    states([file("Trail data", index, indexSource, OLD_TRAILS), file("Weather", weather, weatherSource, OLD_WEATHER)]),
    element("h2", {}, "Files fetched a day"),
    totals(counts),
  );
});

function totals({ value, problem }) {
  if (problem) return text(problem, "care");
  if (!value.connected) return text("Not connected. This needs a key for Cloudflare that may only read the totals of the account (admin/README.md).");
  if (value.problem) {
    const why = { refused: "Cloudflare doesn't take the key. It may have run out.", silent: "Cloudflare doesn't answer.", unreadable: "Cloudflare's answer can't be read." };
    return text(why[value.problem] ?? "That can't be read now.", "care");
  }
  const { days, stored } = value;
  const words = (files) => (files === "few" ? "Fewer than 10" : number(files));
  const names = { data: "Maps, trails and weather", hikes: "Hikes that people sent", own: "This site" };
  return [
    text("By everyone together, for each day that is over. A day ends at midnight UTC, which is the evening before in Michigan. One phone fetches many files. We don't ask who, where or which.", "soft"),
    columns(days.map(({ day: on, files }) => ({ label: day(dayOf(on)), value: files === "few" ? 5 : files, words: words(files) })), "Files fetched a day"),
    element("details", {}, element("summary", {}, "As a table"), element("table", {},
      element("thead", {}, element("tr", {}, element("th", { scope: "col" }, "Day"), element("th", { scope: "col" }, "Files"))),
      element("tbody", {}, days.toReversed().map(({ day: on, files }) => element("tr", {}, element("th", { scope: "row" }, day(dayOf(on))), element("td", {}, words(files))))))),
    element("h2", {}, "How much is stored"),
    numbers(Object.entries(stored).map(([id, bytes]) => [names[id], bytes === null ? "Not known" : size(bytes)])),
  ];
}
