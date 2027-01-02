// How a photo may be looked at, and what can be done with it. The Worker (../photos.js) and the page (photos.js) both go by this, so that
// what isn't offered can't be asked for either.
//
// What may not be opened in the review can only become an alert (alert.js), where one person looks at it once, or reports it.
// Which ones those are is in ../../share/photos/review.js, for everything that deals with photos.
import { isLocked } from "../../share/photos/review.js";

const has = (list, ...names) => names.some((name) => list.includes(name));
/** One whose answers can't be read is no better. */
const mayNotBeOpened = (photo) => !Array.isArray(photo.open) || !Array.isArray(photo.reports) || isLocked(photo);

/** What the page says instead of the picture, and what can be done then. No other answer, as it may be evidence. */
export const LOCKED = {
  title: "This photo may not be opened here",
  words: [
    "It may show a child, and something sexual. Nobody opens such a photo in a row with others.",
    "Make it an alert. There you can look at it once, delete it or report it. No hiker gets it.",
  ],
  can: ["handOver"],
};

/** Said before a blurred picture is opened. */
export const BEFORE_OPENING = "If you think that it shows a child without clothes, don't open it. It has to be reported.";

/** "locked": never. "blurred": only after a tap. "open": at once. */
export function showing(photo) {
  if (mayNotBeOpened(photo)) return "locked";
  return has(photo.open, "sexual", "violence") || has([...photo.reports, ...(photo.settled ?? [])], "intimate", "child", "violence") ? "blurred" : "open";
}

const CAN = { waiting: ["approve", "decline"], hidden: ["keep", "takeDown"], published: ["takeDown"] };
/** What can be done with a photo: "approve", "decline", "keep", "takeDown", "block" and "handOver", which makes it an alert. */
export function can(photo) {
  if (showing(photo) === "locked") return LOCKED.can;
  const here = Object.hasOwn(CAN, photo.state) ? CAN[photo.state] : [];
  return here.length ? [...here, "block", "handOver"] : [];
}
