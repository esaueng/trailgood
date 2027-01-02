// What waits for the owner, most important first. Only rules, and nothing of the page, so that the tests can go through them.
import { count } from "../../share/review/page/parts.js";
import { waitingWords } from "./alert-words.js";
import { capital, day, dayOf, daysTo, daysUntil, moment, span } from "./words.js";

const HOUR = 3_600_000;
/** Days ahead of which a date is told. */
export const AHEAD = 30;
/** ms. After these the files are late: the trail data is made twice a day, with 16 hours between overnight, and the weather about every hour. */
export const [OLD_TRAILS, OLD_WEATHER] = [18 * HOUR, 3 * HOUR];
/** ms. The copying runs every 5 minutes. */
const COPYING = 0.5 * HOUR;

export const SERVERS = {
  data: { name: "data.trailgood.app", what: "The app may get no new maps, closures and weather." },
  share: { name: "share.trailgood.app", what: "Hikes that people send may wait on their phones until it does." },
  site: { name: "trailgood.app", what: "The website may not open." },
};

/** Whether the files that are out are old, or newer ones wait to be copied. In words, or null. */
export function late({ edition }, source, old, now) {
  if (source && source.edition > edition && now - source.edition * 1000 > COPYING) return `Newer files from ${moment(new Date(source.edition * 1000), now)} aren't copied to our server yet.`;
  if (now - edition * 1000 > old) return `They are ${span(now - edition * 1000)} old.`;
  return null;
}

/**
 * Each is null when it couldn't be read, and then nothing is said about it here.
 *
 * @returns {{ care: boolean, isAlarm?: boolean, title: string, words: string, href: string }[]}
 */
export function whatWaits({ servers, alerts, photos, index, indexSource, weather, weatherSource, issues, lines, drawings, dates, app }, now = new Date()) {
  const all = [];
  const add = (care, title, words, href) => all.push({ care, title, words, href });

  // Before everything else, as it can't wait.
  const alert = alerts && waitingWords(alerts, now);
  if (alert) all.push({ care: true, isAlarm: true, ...alert, href: "/photos#alerts" });
  for (const { id, state } of servers ?? []) {
    if (state !== "answers") add(true, `${SERVERS[id].name} ${state === "silent" ? "doesn't answer" : "doesn't answer as it should"}`, SERVERS[id].what, "/servers");
  }
  // No hiker gets one until it was looked at. But somebody found it bad, and if it is good, hikers miss it.
  if (photos?.reported) add(true, count(photos.reported, "photo was reported", "photos were reported"), "No hiker gets such a photo until you have looked.", "/photos");
  const old = index && late(index, indexSource, OLD_TRAILS, now);
  if (old) add(true, "The trail data is late", old, "/data");
  const oldWeather = weather && late(weather, weatherSource, OLD_WEATHER, now);
  if (oldWeather) add(true, "The weather is late", oldWeather, "/servers");
  for (const { title, at } of issues?.failing ?? []) add(true, title, `Since ${moment(new Date(at), now)}.`, "/data");

  const sorted = (dates ?? []).map((one) => ({ ...one, left: daysUntil(one.day, now) })).filter(({ left }) => left <= AHEAD).sort((a, b) => a.left - b.left);
  const until = (left) => (left === 0 ? "today" : left === 1 ? "tomorrow" : `in ${left} days`);
  for (const { what, day: on, left } of sorted) {
    const when = day(dayOf(on), now);
    add(true, left < 0 ? `${what} has run out` : `${what} runs out ${until(left)}`, left < 0 ? `On ${when}.` : left < 2 ? "" : `On ${when}.`, "/dates");
  }
  const ends = app?.build && new Date(app.build.expires);
  if (app?.build && !app.build.expired && !(ends < now)) {
    const left = daysTo(ends, now);
    if (left <= 14) add(true, `The TestFlight build runs out ${until(left)}`, "Testers can't open the app after that. Upload a new one.", "/app");
  } else if (app?.build) add(true, "The TestFlight build has run out", "Testers can't open the app. Upload a new one.", "/app");

  if (alerts?.due) add(true, count(alerts.due, "report was kept for its year", "reports were kept for their year"), "What was kept with it can be deleted now.", "/photos#alerts");
  if (photos?.waiting) add(false, count(photos.waiting, "photo waits", "photos wait"), "Hikers sent them. Decide which ones others may see.", "/photos");
  if (lines) add(false, count(lines, "line waits", "lines wait"), "Hikers sent them. See if they show a trail that we don't have.", "/trails#lines");
  const ready = (drawings ?? []).filter(({ state }) => state === "ready").length;
  if (ready) add(false, `${count(ready, "drawn trail is", "drawn trails are")} ready`, "Take them into the trail data on your computer, with pnpm take.", "/trails#drawn");
  if (issues?.others.length) add(false, `${count(issues.others.length, "open issue")} in the trail data`, capital(issues.others.slice(0, 2).map(({ title }) => title).join(". ")), "/data#issues");
  return all;
}
