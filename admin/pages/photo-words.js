// What the page says about a photo. The names are those of ../../share/photos/form.js and ../../share/README.md.
import { QUESTIONS_AND_TRAIL } from "../../share/photos/form.js";
import { REASONS as TOLD } from "../../share/photos/words.js";

/** Why a person doesn't use a photo. `file` is missing, as only the check can tell that. */
const REASONS = {
  person: "Somebody in it can be recognized",
  plate: "A number plate can be read",
  home: "Somebody's home or address",
  papers: "A paper or a screen with something personal",
  child: "A child or teenager",
  elsewhere: "Not about a trail",
  place: "Not from this spot",
  double: "We have one like it",
  copyright: "Somebody else says it is theirs",
  advertising: "Advertising",
  weapons: "About a weapon, drugs, alcohol or tobacco",
  hate: "Hate against people",
  violence: "Violence, or somebody badly hurt",
  sexual: "Somebody naked, or something sexual",
  other: "Something else",
};
/** Each with what the app tells the hiker then, where we know it. */
export const reasons = Object.entries(REASONS).map(([id, words]) => ({ id, words, told: TOLD[id] ?? null }));

const REPORTS = {
  intimate: "It shows somebody naked, or something sexual",
  child: "It shows a child",
  violence: "It shows violence",
  hate: "It shows hate against people",
  person: "Somebody in it can be recognized",
  private: "It shows something private",
  copyright: "It belongs to somebody else",
  place: "It isn't from this spot",
  other: "Something else is wrong with it",
};
/** What it was reported for, the worst first. One that is new to us is said as it is. */
export const reported = (names) =>
  [...Object.keys(REPORTS).filter((name) => names.includes(name)), ...names.filter((name) => !Object.hasOwn(REPORTS, name))].map((name) => REPORTS[name] ?? `“${name}”`);

/** The questions that the check has no clear answer to. */
export const unsure = (names) => names.map((name) => QUESTIONS_AND_TRAIL[name]?.ask ?? `“${name}”`);

/** "December 2026". */
export const monthOf = (written) => new Date(`${written}-01T00:00:00`).toLocaleDateString("en-US", { month: "long", year: "numeric" });

/** "a child" and the like: why a picture is blurred. */
export function whyBlurred({ open, reports: fresh, settled = [] }) {
  const reports = [...fresh, ...settled];
  const has = (question, report) => open.includes(question) || reports.includes(report);
  const all = [has("sexual", "intimate") && "something sexual", reports.includes("child") && "a child", has("violence", "violence") && "violence"].filter(Boolean);
  return all.length < 2 ? all.join("") : `${all.slice(0, -1).join(", ")} or ${all.at(-1)}`;
}
