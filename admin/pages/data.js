// The trail data that is out, and whether what makes it runs.
import { button, count, element, heading, text } from "../../share/review/page/parts.js";
import { away, fill, load, numbers, states, tried } from "./frame.js";
import { issues, jobs, REPOSITORY } from "./github.js";
import { json, openIndex } from "./public-files.js";
import { jobWords, summary } from "./trail-data.js";
import { late, OLD_TRAILS } from "./waits.js";
import { day, moment, number } from "./words.js";

await load("Trail data", async () => {
  // When the files don't come, the jobs and issues say why.
  const [files, runs, open] = await Promise.all([tried(readFiles()), tried(jobs()), tried(issues())]);
  const now = new Date();
  fill(
    heading("Trail data"),
    files.problem ? [text(files.problem, "care"), button("Try again", () => location.reload())] : aboutFiles(files.value, now),

    element("h2", {}, "What runs by itself"),
    runs.problem ? text(runs.problem, "care") : states(runs.value.map((job) => {
      const { care, words } = jobWords(job, now);
      return { care, title: job.name, words, more: element("p", { className: "row" }, away(job.failed && care ? job.failed.address : job.newest?.address ?? REPOSITORY, "See it at GitHub")) };
    })),

    element("h2", { id: "issues" }, "Open issues"),
    open.problem ? text(open.problem, "care") : openIssues(open.value, now),
  );
});

async function readFiles() {
  const [index, source] = await Promise.all([openIndex(), tried(openIndex("index-source"))]);
  const [catalog, closures] = await Promise.all([json(index.catalog), json(index.closures)]);
  return { index, source, hikes: catalog.hikes, closures: closures.hikes };
}

function aboutFiles({ index, source, hikes, closures }, now) {
  const { all, closed, sure, regions, look, unread } = summary(hikes, closures, index.regions);
  const problem = late(index, source.value, OLD_TRAILS, now);
  const regionOf = new Map(index.regions.map(({ id, name }) => [id, name]));
  return [
    states([{
      care: problem !== null,
      title: `Made ${moment(new Date(index.edition * 1000), now)}`,
      words: [problem ?? "This is what the app gets.", source.problem && "We couldn't check whether a newer one waits to be copied."],
    }]),
    numbers([["Trails", number(all)], ["Regions", number(index.regions.length)], ["May be private", number(sure.private)]]),

    element("h2", {}, "Closures"),
    numbers([
      ["Closed", number(closed.closed)], ["Partly closed", number(closed.partly_closed)],
      ...(closed.other ? [["Rerouted, or out of season", number(closed.other)]] : []),
      ["No closure listed", number(closed.no_closure_listed)], ["Closures unknown", number(closed.unknown)],
    ]),
    text("“No closure listed” doesn't mean that a trail is open. Posted signs come first. “Unknown” means that none of our sources reports closures there.", "soft"),
    unread > 0 && text(`For ${count(unread, "trail")} the closures are missing in the files.`, "care"),

    element("h2", {}, "How sure we are"),
    numbers([["Checked by a person", number(sure.checked)], ["Two sources show the same route", number(sure.sources_agree)], ["No second source confirms it", number(sure.unverified)], ["Need a look, as something disagrees", number(sure.needs_review)]]),
    look.length > 0 && element("details", {}, element("summary", {}, `The ${count(look.length, "trail")} that need${look.length === 1 ? "s" : ""} a look`),
      element("ul", {}, look.map(({ name, place, region }) => element("li", {}, [name, place, regionOf.get(region)].filter(Boolean).join(", "))))),

    element("h2", {}, "By region"),
    element("div", { className: "wide" }, element("table", {},
      element("thead", {}, element("tr", {}, ["Region", "Trails", "Closed or partly", "Need a look", "May be private"].map((words) => element("th", { scope: "col" }, words)))),
      element("tbody", {}, regions.map(({ name, trails, closed: shut, look: toLook, private: own }) =>
        element("tr", {}, element("th", { scope: "row" }, name), [trails, shut, toLook, own].map((value) => element("td", {}, number(value)))))))),
    text("A trail in two regions counts once, where its page is.", "soft"),
  ];
}

function openIssues({ failing, others, news }, now) {
  const list = (some) => element("ul", {}, some.map(({ title, address, at }) => element("li", {}, away(address, title), ` from ${day(new Date(at), now)}`)));
  return [
    failing.length > 0 && [element("h3", {}, "Something doesn't run"), list(failing)],
    others.length > 0 && [element("h3", {}, "For a person"), list(others)],
    failing.length + others.length === 0 && text("Nothing is open that needs you."),
    news.length > 0 && element("p", {}, away(`${REPOSITORY}/issues?q=is%3Aopen+label%3Adata-change`, count(news.length, "list")), " of what changed in the data, only to read."),
  ];
}
