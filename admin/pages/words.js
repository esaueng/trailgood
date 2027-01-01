// Days, times and amounts as DESIGN.md says them.

const MINUTE = 60_000;
const DAY = 86_400_000;

const sameYear = (a, b) => a.getFullYear() === b.getFullYear();
/** "December 26", with the year when it isn't this one. */
export const day = (date, now = new Date()) =>
  date.toLocaleDateString("en-US", { month: "long", day: "numeric", ...(!sameYear(date, now) && { year: "numeric" }) });
/** A day without a time, such as "2027-12-27", where the person is. */
export const dayOf = (written) => new Date(`${written}T00:00:00`);

const clock = (date) => date.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
/** "today at 5:20 PM", "yesterday at 5:20 PM" or "December 26 at 5:20 PM". */
export function moment(date, now = new Date()) {
  const start = (one) => new Date(one.getFullYear(), one.getMonth(), one.getDate()).getTime();
  const before = Math.round((start(now) - start(date)) / DAY);
  return `${before === 0 ? "today" : before === 1 ? "yesterday" : day(date, now)} at ${clock(date)}`;
}

/** "5 minutes", "3 hours" or "4 days". */
export function span(ms) {
  const [number, unit] = ms < 60 * MINUTE ? [Math.max(1, Math.round(ms / MINUTE)), "minute"] : ms < 2 * DAY ? [Math.round(ms / (60 * MINUTE)), "hour"] : [Math.round(ms / DAY), "day"];
  return `${number} ${unit}${number === 1 ? "" : "s"}`;
}

/** Days from today as in a calendar, whatever the time is. Less than 0 when it is over. */
export const daysTo = (date, now = new Date()) => {
  const start = (one) => new Date(one.getFullYear(), one.getMonth(), one.getDate());
  return Math.round((start(date) - start(now)) / DAY);
};
export const daysUntil = (written, now = new Date()) => daysTo(dayOf(written), now);

export const number = (value) => value.toLocaleString("en-US");

export function size(bytes) {
  const [value, unit] = bytes >= 1e9 ? [bytes / 1e9, "GB"] : bytes >= 1e6 ? [bytes / 1e6, "MB"] : bytes >= 1000 ? [bytes / 1000, "KB"] : [bytes, "bytes"];
  return `${value >= 10 || unit === "bytes" ? Math.round(value) : value.toFixed(1)} ${unit}`;
}

export const capital = (words) => words[0].toUpperCase() + words.slice(1);
