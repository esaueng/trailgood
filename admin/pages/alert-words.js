// What is said about an alert. Only words and rules, and nothing of the page, so that the tests can go through them.
import { QUESTIONS_AND_TRAIL } from "../../share/photos/form.js";
import { monthOf, reported } from "./photo-words.js";
import { day, moment } from "./words.js";

const HOUR = 3_600_000;
/** ms. The service takes no photo any more once an alert has waited for so long. */
export const PATIENCE = 72 * HOUR;

/** What the service does when nobody settles the oldest one. */
export const stopping = (oldest, now = new Date()) =>
  now - new Date(oldest) >= PATIENCE
    ? "One has waited for more than 72 hours, so the service takes no photos until you have settled it."
    : `The service stops taking photos once one has waited for 72 hours. That is ${moment(new Date(new Date(oldest).getTime() + PATIENCE), now)}.`;

/** For the first page and the one with the photos. Null when nothing waits. */
export const waitingWords = ({ waiting, oldest }, now = new Date()) =>
  waiting > 0 ? { title: `${waiting} ${waiting === 1 ? "alert waits" : "alerts wait"} for you`, words: `${oldest ? `Since ${moment(new Date(oldest), now)}. ${stopping(oldest, now)}` : "Settle it soon."}` } : null;

/** What the model answered. "reported" stands where the model had nothing to say about it, and a hiker did. */
const said = (because) => Object.entries(because ?? {}).filter(([name, answer]) => Object.hasOwn(QUESTIONS_AND_TRAIL, name) && ["yes", "unsure"].includes(answer) && name !== "trail");

/** What led to an alert, in sentences. */
export function led(because) {
  if (!because || typeof because !== "object") return ["It isn't known any more what led to this."];
  const { refused, unanswered, person, reports } = because;
  const all = [
    person && "You said in the review that it has to be reported.",
    refused && "The model that checks photos refused to look at it. That happens with harmless photos too.",
    unanswered && "The check broke off, so nobody knows what the model said. Most of these are harmless.",
    ...(Array.isArray(reports) ? reported(reports).map((words) => `Hikers reported: ${words}.`) : []),
    ...said(because).map(([name, answer]) => `${QUESTIONS_AND_TRAIL[name].ask} The model said “${answer}”.`),
  ].filter(Boolean);
  return all.length ? all : ["It isn't known any more what led to this."];
}

/** "January 1, 2027 at 10:22:05 PM EST (2027-01-02T03:22:05.000Z)", so that nobody has to guess the time zone. */
export function exactly(when, timeZone) {
  const date = when ? new Date(when) : null;
  if (!date || Number.isNaN(date.getTime())) return "not known";
  return `${date.toLocaleString("en-US", { dateStyle: "long", timeStyle: "long", timeZone })} (${date.toISOString()})`;
}

/** What goes into the form of a report, as text. */
export function facts(alert, timeZone) {
  const { id, account, trail, pictures, at, month, files, arrived, held, looked, because, destroyed } = alert;
  const { refused, unanswered, person, reports } = because ?? {};
  const model = [...said(because).map(([name, answer]) => `  ${name}: ${answer}`), ...(refused ? ["  refused to look"] : []), ...(unanswered ? ["  not known, as the check broke off"] : [])];
  return [
    "Service: TrailGood, a hiking app. Hikers send photos of trails.",
    `Photo: ${id ?? "not known"}`,
    `Arrived: ${exactly(arrived, timeZone)}`,
    `Set aside: ${exactly(held, timeZone)}`,
    `Account number: ${account ?? "not known"}`,
    "The sender signed in with Apple. The account number is made from Apple's number for that person. TrailGood stores no name, email address or IP address with it.",
    `Trail: ${trail ?? "not known"}`,
    `Spot on the trail, as the sender gave it: ${at ? at.join(", ") : "not known"}`,
    `Month in which it was taken, as the sender gave it: ${month ? monthOf(month) : "not known"}`,
    ...Object.entries(files ?? {}).flatMap(([name, { sha256, bytes }]) => [`File: ${name}${name.startsWith("came") ? " (as it was sent)" : name.startsWith("drawn") ? " (made smaller by us)" : ""}`, `  SHA-256: ${sha256}`, `  Length: ${bytes} bytes`]),
    ...(Object.keys(files ?? {}).length ? [] : [`File: ${pictures?.length === 0 ? "no picture of it is kept" : "not known"}`]),
    ...(destroyed ? [`Our copies of it were destroyed, as the police asked: ${exactly(destroyed, timeZone)}`] : []),
    `Looked at by a person: ${looked ? `yes, first on ${exactly(looked, timeZone)}` : "no"}`,
    ...(person ? ["A person who reviews photos decided that it has to be reported."] : []),
    ...(Array.isArray(reports) && reports.length ? ["Reported in the app, by hikers we don't know:", ...reported(reports).map((words) => `  ${words}`)] : []),
    `What the model that checks photos said:${model.length ? "" : reports?.length ? " nothing about this" : " not known"}`,
    ...model,
  ].join("\n");
}

export const isOver = ({ until }, now = new Date()) => Boolean(until) && new Date(until) <= now;
export const keptWords = ({ report, reportedAt, until }, now = new Date()) =>
  `Report ${report}${reportedAt ? `, ${day(new Date(reportedAt), now)}` : ""}. ${isOver({ until }, now) ? "Its year is over." : until ? `Kept until ${day(new Date(until), now)}.` : ""}`.trim();
