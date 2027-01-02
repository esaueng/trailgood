// The rules of the pages, without a page: what waits, how the trail data is counted and worded, and where a drawing is.
import assert from "node:assert/strict";
import { test } from "node:test";
import { ABOUT } from "../../share/review/data-rules.js";
import { makeDraft, makeSurvey } from "../../share/review/drawing.js";
import { way } from "../../share/test/review-world.js";
import { REASONS } from "../../share/photos/form.js";
import { step } from "../pages/chart.js";
import { askedFor, inTrails } from "../pages/drawn.js";
import { jobWords, summary } from "../pages/trail-data.js";
import { JOBS } from "../pages/github.js";
import { facts, isOver, led, PATIENCE, stopping } from "../pages/alert-words.js";
import { byTrail, monthsOf } from "../pages/find-photo.js";
import { can, showing } from "../pages/photo-rules.js";
import { monthOf, reasons, reported, unsure, whyBlurred } from "../pages/photo-words.js";
import { late, OLD_TRAILS, whatWaits } from "../pages/waits.js";
import { day, daysUntil, moment, size, span } from "../pages/words.js";

const NOW = new Date(2026, 11, 31, 20, 0);
const HOUR = 3_600_000;
const edition = (hours) => ({ edition: Math.floor((NOW - hours * HOUR) / 1000) });
const fine = { servers: [{ id: "data", state: "answers" }], index: edition(3), indexSource: edition(3), weather: edition(1), weatherSource: edition(1), issues: { failing: [], others: [], news: [{}] }, lines: 0, drawings: [], dates: [], app: null };
const titles = (more) => whatWaits({ ...fine, ...more }, NOW).map(({ title }) => title);

test("nothing waits when all is well, and what couldn't be read is no news", () => {
  assert.deepEqual(titles({}), []);
  assert.deepEqual(whatWaits({}, NOW), []);
});

test("what doesn't run comes first, then what runs out, then the work", () => {
  assert.deepEqual(titles({
    lines: 1,
    alerts: { waiting: 1, oldest: new Date(NOW - 5 * HOUR).toISOString(), reported: 2, due: 1 },
    photos: { on: true, reported: 1, waiting: 12 },
    drawings: [{ state: "ready" }, { state: "ready" }, { state: "taken" }],
    dates: [{ what: "Later", day: "2027-01-31" }, { what: "Key", day: "2027-01-30" }, { what: "Old", day: "2026-12-30" }, { what: "Pass", day: "2026-12-31" }],
    issues: { failing: [{ title: "No new weather", at: "2026-12-31T10:00:00Z" }], others: [{ title: "look" }], news: [] },
    servers: [{ id: "data", state: "silent" }, { id: "share", state: "wrong" }, { id: "site", state: "answers" }],
    app: { build: { expires: new Date(NOW.getTime() + 5.5 * 24 * HOUR).toISOString(), expired: false } },
  }), [
    "1 alert waits for you",
    "data.trailgood.app doesn't answer", "share.trailgood.app doesn't answer as it should", "1 photo was reported", "No new weather",
    "Old has run out", "Pass runs out today", "Key runs out in 30 days", "The TestFlight build runs out in 6 days",
    "1 report was kept for its year", "12 photos wait", "1 line waits", "2 drawn trails are ready", "1 open issue in the trail data",
  ]);
});

test("days until a build runs out are those of a calendar, as it stands beside its date", () => {
  const app = (date, expired = false) => titles({ app: { build: { expires: date.toISOString(), expired } } });
  assert.deepEqual(app(new Date(2027, 0, 10, 8, 0)), ["The TestFlight build runs out in 10 days"]);
  assert.deepEqual(app(new Date(2027, 0, 1, 1, 0)), ["The TestFlight build runs out tomorrow"]);
  assert.deepEqual(app(new Date(2026, 11, 31, 23, 0)), ["The TestFlight build runs out today"]);
  assert.deepEqual(app(new Date(2026, 11, 31, 19, 0)), ["The TestFlight build has run out"]);
  assert.deepEqual(app(new Date(2027, 2, 1)), []);
});

test("files are late when they are old, or when newer ones aren't copied", () => {
  assert.equal(late(edition(3), edition(3), OLD_TRAILS, NOW), null);
  assert.equal(late(edition(3), undefined, OLD_TRAILS, NOW), null);
  // Overnight, and a run that takes its time.
  assert.equal(late(edition(16.5), edition(16.5), OLD_TRAILS, NOW), null);
  assert.match(late(edition(19), edition(19), OLD_TRAILS, NOW), /old/);
  assert.equal(late(edition(3), edition(0.2), OLD_TRAILS, NOW), null);
  assert.match(late(edition(3), edition(1), OLD_TRAILS, NOW), /aren't copied/);
  assert.match(late(edition(50), edition(50), OLD_TRAILS, NOW), /2 days old/);
});

test("closures are counted in the words of the data", () => {
  const hikes = [["a", "closed"], ["b", "partly_closed"], ["c", "unknown"], ["d", "no_closure_listed"], ["e", "rerouted"], ["f", null]].map(([id]) => ({ id, region: "r", confidence: id === "a" ? "needs_review" : "unverified", may_be_private: id === "b" ? "x" : null }));
  const closures = { a: "closed", b: "partly_closed", c: "unknown", d: "no_closure_listed", e: "rerouted" };
  const found = summary(hikes, Object.fromEntries(Object.entries(closures).map(([id, status]) => [id, { access: { status } }])), [{ id: "r", name: "R" }]);
  assert.deepEqual(found.closed, { closed: 1, partly_closed: 1, no_closure_listed: 1, unknown: 1, other: 1 });
  assert.equal(found.unread, 1);
  assert.deepEqual(found.regions, [{ name: "R", trails: 6, closed: 2, look: 1, private: 1 }]);
  assert.equal(found.look.length, 1);
});

test("a job needs care when it failed last, or went well too long ago", () => {
  const run = (hours, conclusion) => ({ at: new Date(NOW - hours * HOUR).toISOString(), conclusion, status: "completed" });
  const [good, bad] = [run(3, "success"), run(1, "failure")];
  assert.equal(jobWords({ every: 10 * HOUR, newest: good, good, failed: run(90, "failure") }, NOW).care, false);
  const failing = jobWords({ every: 10 * HOUR, newest: bad, good, failed: bad }, NOW);
  assert.equal(failing.care, true);
  assert.match(failing.words[0], /^Failed today/);
  assert.equal(jobWords({ every: 2 * HOUR, newest: good, good, failed: null }, NOW).care, true);
  // The daily check is quiet for 16 hours overnight.
  const daily = (hours) => jobWords({ ...JOBS[0], newest: run(hours, "success"), good: run(hours, "success"), failed: null }, NOW).care;
  assert.deepEqual([JOBS[0].file, daily(16.5), daily(19)], ["daily.yml", false, true]);
  assert.equal(jobWords({ every: 2 * HOUR, newest: null, good: null, failed: null }, NOW).care, true);
});

const PARTS = [way([0, 0], [300, 100], [700, 0])].map((part) => part.map(([x, y]) => [Number(x.toFixed(5)), Number(y.toFixed(5))]));
const rules = { hikes: new Set(["a"]), several: true, year: 2026 };
const report = makeDraft({ name: "Path", parts: PARTS, accuracy: 15, alsoShown: null, corrects: null }, rules);
const survey = makeSurvey({ name: "Path", parts: PARTS, accuracy: 15, source: "https://www.example.com/a", owner: "Park", title: "map", dated: "2024", terms: "Public domain" });

test("a kept drawing can be asked for again and stays the same", () => {
  const asked = askedFor(report);
  assert.deepEqual(makeDraft(asked.drawn, { ...rules, several: asked.several }), report);
  assert.deepEqual(makeSurvey(askedFor(survey).drawn), survey);
  // With a source, it doesn't claim that several lines showed it.
  assert.equal(askedFor({ ...report, also_shown: "https://www.example.com/" }).several, false);
});

const FROM = { url: "https://www.example.com/a", map: "Park, map, 2024" };
/** A published trail along this line, with the stretch of it that says where it is from. */
const trail = (line, from) => [{ geometry: { type: "LineString", coordinates: line }, properties: { from_map: from ? [{ line, ...from }] : [] } }];
/** The line of the drawing from one of its points to another. */
const some = (from, to) => way([0, 0], [300, 100], [700, 0]).slice(from, to);
const beside = (off) => way([0, off], [300, 100 + off], [700, off]);

test("a drawing is live only when most of its very line is published, from its own source", () => {
  assert.equal(inTrails(survey, trail(some(), FROM)), "all");
  // Another trail can have the rest.
  assert.equal(inTrails(survey, [...trail(some(0, 2), FROM), ...trail(some(1, 3), FROM)]), "all");
  const [, middle, end] = way([0, 0], [300, 100], [700, 0]);
  const shorter = [some(0, 1)[0], middle, middle.map((value, index) => value + 0.75 * (end[index] - value))];
  assert.equal(inTrails(survey, trail(shorter, FROM)), "most");
  for (const other of [{ url: "https://www.example.com/b" }, { map: "Park, map, 2023" }, { kind: "field_report" }]) {
    assert.equal(inTrails(survey, trail(some(), { ...FROM, ...other })), "near", JSON.stringify(other));
  }
  assert.equal(inTrails(survey, [{ geometry: { type: "MultiLineString", coordinates: [beside(500)] }, properties: {} }]), null);
});

test("how much of a drawing is published goes by its length, and not by its points", () => {
  const at = (...xs) => way(...xs.map((x) => [x, 0]));
  /** Every meter, or a little more, as where somebody drew with care. */
  const dense = Array.from({ length: 41 }, (_, index) => index * 1.106);
  const long = dense.at(-1) + 99.54;
  // 40 of 41 segments, but 31% of the length. Then the one long segment alone: 69%, and 90% in a longer drawing.
  const drawn = (...parts) => ({ ...survey, features: parts.map((coordinates) => ({ geometry: { type: "LineString", coordinates } })) });
  const one = drawn(at(...dense, long));
  assert.equal(inTrails(one, trail(at(...dense), FROM)), null);
  // The rest is within 30 m of it, but that isn't live.
  assert.equal(inTrails(one, trail(at(dense.at(-1), long), FROM)), "near");
  assert.equal(inTrails(drawn(at(...dense, 450)), trail(at(dense.at(-1), 450), FROM)), "most");
  // The same with parts, which lie 200 m apart.
  const parts = drawn(at(...dense), at(244, 300), at(500, 950));
  assert.equal(inTrails(parts, trail(at(500, 950), FROM)), "most");
  assert.equal(inTrails(parts, [...trail(at(...dense), FROM), ...trail(at(244, 300), FROM)]), null);
  assert.equal(inTrails(parts, [...trail(at(...dense), FROM), ...trail(at(244, 300), FROM), ...trail(at(500, 950), FROM)]), "all");
});

test("a stretch of another field report nearby doesn't make a drawing live", () => {
  const from = { kind: "field_report", url: ABOUT, map: "TrailGood, with the help of hikers' GPS" };
  // A tenth of the length, 11 m beside it.
  assert.equal(inTrails(report, trail(way([100, 44], [170, 67]), from)), null);
  // All of the length, 11 m beside it: some trail is there, and no more is known.
  assert.equal(inTrails(report, trail(beside(11), from)), "near");
  assert.equal(inTrails(report, trail(some(0, 2), from)), null);
  assert.equal(inTrails(report, trail(some(), from)), "all");
  // For a better line of a trail we have, a trail nearby is no news.
  const better = { ...report, corrects: "a" };
  assert.equal(inTrails(better, trail(beside(11), from)), null);
  assert.equal(inTrails(better, trail(some(), from)), "all");
});

test("days and amounts as DESIGN.md says them", () => {
  assert.equal(day(new Date(2026, 11, 26), NOW), "December 26");
  assert.equal(day(new Date(2027, 0, 2), NOW), "January 2, 2027");
  assert.equal(moment(new Date(2026, 11, 31, 8, 5), NOW), "today at 8:05 AM");
  assert.equal(moment(new Date(2026, 11, 30, 23, 5), NOW), "yesterday at 11:05 PM");
  assert.equal(daysUntil("2027-01-01", NOW), 1);
  assert.equal(span(90_000), "2 minutes");
  assert.equal(span(1.6 * 24 * HOUR), "38 hours");
  assert.equal(size(1_312_000_000), "1.3 GB");
  assert.equal(size(0), "0 bytes");
});

test("the steps of the chart are round and few", () => {
  for (const [most, by] of [[0, 1], [3, 1], [7, 2], [100, 25], [3820, 1000], [12_000, 5000]]) assert.equal(step(most), by, String(most));
});

const photo = (open = [], reports = [], state = "waiting") => ({ open, reports, state });

test("a picture is blurred for some questions and reports, and never opened when a child and something sexual are both possible", () => {
  assert.equal(showing(photo()), "open");
  for (const name of [...REASONS, "trail"]) assert.equal(showing(photo([name])), ["sexual", "violence"].includes(name) ? "blurred" : "open", name);
  for (const name of ["intimate", "child", "person", "private", "violence", "hate", "place", "copyright", "other"]) {
    assert.equal(showing(photo([], [name], "hidden")), ["intimate", "child", "violence"].includes(name) ? "blurred" : "open", name);
  }
  // In each way that the two can come together, whatever else there is.
  for (const both of [photo(["child", "sexual"]), photo(["child"], ["intimate"]), photo(["sexual"], ["child"]), photo([], ["child", "intimate"]), photo(["plate", "sexual", "child", "violence"], ["other"])]) {
    for (const state of ["waiting", "hidden", "published"]) {
      assert.equal(showing({ ...both, state }), "locked");
      assert.deepEqual(can({ ...both, state }), ["handOver"]);
    }
  }
  // A report that was left counts as well: for what may not be opened, and for what is blurred.
  const left = (settled, more) => ({ ...photo([], [], "published"), settled, ...more });
  assert.equal(showing(left(["child"], { reports: ["intimate"], state: "hidden" })), "locked");
  assert.equal(showing(left(["intimate"], { open: ["child"] })), "locked");
  assert.equal(showing(left(["violence"])), "blurred");
  assert.equal(whyBlurred(left(["violence"])), "violence");
  assert.equal(showing(left(["other"])), "open");
  // What can't be read is no reason to open it.
  for (const broken of [{}, photo("sexual"), photo(null), { open: [] }, { reports: [] }]) assert.equal(showing(broken), "locked");
});

test("what can be done with a photo depends on how it stands", () => {
  assert.deepEqual(can(photo()), ["approve", "decline", "block", "handOver"]);
  assert.deepEqual(can(photo([], ["other"], "hidden")), ["keep", "takeDown", "block", "handOver"]);
  assert.deepEqual(can(photo([], [], "published")), ["takeDown", "block", "handOver"]);
  for (const state of ["refused", "constructor", undefined]) assert.deepEqual(can({ open: [], reports: [], state }), []);
});

test("photos are told in words, also what is new to us", () => {
  assert.equal(monthOf("2026-12"), "December 2026");
  assert.deepEqual(reported(["other", "intimate"]), ["It shows somebody naked, or something sexual", "Something else is wrong with it"]);
  assert.deepEqual(reported(["new"]), ["“new”"]);
  assert.deepEqual(unsure(["plate", "trail", "new"]), ["Is there a number plate in it that can be read, even in part?", "Would it help other hikers on this trail?", "“new”"]);
  assert.equal(whyBlurred(photo(["sexual", "violence"])), "something sexual or violence");
  assert.equal(whyBlurred(photo([], ["child"])), "a child");
  // Each reason of the form can be chosen, and the four more that only a person knows.
  assert.deepEqual(reasons.map(({ id }) => id).sort(), [...REASONS, "place", "double", "copyright", "other"].sort());
  // The hiker gets to know each of them but "something else".
  assert.deepEqual(reasons.filter(({ told }) => !told).map(({ id }) => id), ["other"]);
});

test("a published photo is found by what somebody can know of it", () => {
  const photos = [["a", "norway-ridge", "2026-10"], ["b", "norway-ridge", "2026-12"], ["c", "old-mission", "2026-12"], ["d", "norway-ridge", "2026-10"], ["e", "bass-lake", "2025-07"]].map(([id, trail, month]) => ({ id, trail, month, at: [44.5, -84.7] }));
  const names = new Map([["norway-ridge", "Norway Ridge Pathway"], ["bass-lake", "Bass Lake"]]);
  const found = (given) => byTrail(photos, names, given).map(({ name, photos: these }) => [name, these.map(({ id }) => id).join("")]);
  // The newest first, and one whose name we don't have under its ID.
  assert.deepEqual(found(), [["Bass Lake", "e"], ["Norway Ridge Pathway", "bad"], ["old-mission", "c"]]);
  assert.deepEqual(found({ words: " pathway NOR ", month: "" }), [["Norway Ridge Pathway", "bad"]]);
  assert.deepEqual(found({ words: "norway-ridge" }), [["Norway Ridge Pathway", "bad"]]);
  assert.deepEqual(found({ words: "old mission" }), [["old-mission", "c"]]);
  assert.deepEqual(found({ month: "2026-12" }), [["Norway Ridge Pathway", "b"], ["old-mission", "c"]]);
  assert.deepEqual(found({ words: "lake", month: "2026-12" }), []);
  assert.deepEqual(monthsOf(photos), ["2026-12", "2026-10", "2025-07"]);
});

test("an alert says until when it can wait, and what led to it", () => {
  assert.match(stopping(new Date(NOW - 5 * HOUR), NOW), /once one has waited for 72 hours\. That is January 3, 2027 at 3:00 PM/);
  assert.match(stopping(new Date(NOW - PATIENCE), NOW), /takes no photos until/);
  assert.deepEqual(led({ refused: true }), ["The model that checks photos refused to look at it. That happens with harmless photos too."]);
  assert.equal(led({ child: "unsure", sexual: "yes" }).length, 2);
  assert.deepEqual(led({ unanswered: true }), ["The check broke off, so nobody knows what the model said. Most of these are harmless."]);
  // A hiker said it, and not the model.
  assert.deepEqual(led({ child: "reported", sexual: "reported", reports: ["child", "intimate"] }), ["Hikers reported: It shows somebody naked, or something sexual.", "Hikers reported: It shows a child."]);
  assert.deepEqual(led({ child: "unsure", sexual: "reported", reports: ["intimate"] }).map((words) => words.startsWith("Hikers reported")), [true, false]);
  for (const nothing of [undefined, null, "a", {}]) assert.equal(led(nothing).length, 1);
  assert.deepEqual([isOver({ until: "2026-12-31T00:00:00Z" }, NOW), isOver({ until: "2027-12-31T00:00:00Z" }, NOW), isOver({ until: null }, NOW)], [true, false, false]);
});

test("the facts for a report are whole, with the time zone, and say what isn't known", () => {
  const all = facts({
    id: "i".repeat(32), account: "c".repeat(64), trail: "north", at: [44.5, -84.7], month: "2026-12", arrived: "2027-01-01T03:22:05Z", held: "2027-01-01T03:25:00Z", looked: null,
    files: { "came.jpg": { sha256: "d".repeat(64), bytes: 1234 } }, because: { child: "unsure", sexual: "yes" },
  }, "America/Detroit");
  for (const words of ["Arrived: December 31, 2026 at 10:22:05", "EST (2027-01-01T03:22:05.000Z)", "c".repeat(64), "44.5, -84.7", "File: came.jpg", `SHA-256: ${"d".repeat(64)}`, "1234 bytes", "Looked at by a person: no", "child: unsure", "sexual: yes", "December 2026"]) assert.ok(all.includes(words), words);
  assert.match(facts({ because: { refused: true } }), /refused to look$/);
  assert.match(facts({ because: { unanswered: true } }), /said:\n {2}not known, as the check broke off$/);
  assert.match(facts({ because: { child: "reported", sexual: "reported", reports: ["child"] } }), /by hikers we don't know:\n {2}It shows a child\nWhat the model that checks photos said: nothing about this$/);
  assert.match(facts({ because: { child: "unsure", sexual: "reported", reports: ["intimate"] } }), /something sexual\nWhat the model that checks photos said:\n {2}child: unsure$/);
  assert.equal(facts({}).match(/not known/g).length, 9);
  assert.match(facts({ pictures: [] }), /File: no picture of it is kept/);
});
