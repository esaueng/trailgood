// How a photo may be looked at, and what can be done with it. The Worker (../photos.js) and the page (photos.js) both go by this, so that
// what isn't offered can't be asked for either.
//
// WHAT MAY NOT BE OPENED, AND WHAT HAPPENS THEN, IS BEING WORKED OUT. All of it is in `isLocked` and `LOCKED`, and nowhere else.

const has = (list, ...names) => names.some((name) => list.includes(name));
const isOpenOrReported = (question, report) => ({ open, reports }) => has(open, question) || has(reports, report);
/** What the check wasn't sure about has one name, and what somebody reports another one. */
const isChild = isOpenOrReported("child", "child");
const isSexual = isOpenOrReported("sexual", "intimate");

/** A child and something sexual can both not be ruled out. One whose answers can't be read is no better. */
const isLocked = (photo) => !Array.isArray(photo.open) || !Array.isArray(photo.reports) || (isChild(photo) && isSexual(photo));

/** What the page says instead of the picture, and what can be done then. Nothing for now: each "no" would also delete the photo. */
export const LOCKED = {
  title: "This photo may not be opened here",
  words: [
    "It may show a child, and something sexual. Nobody opens such a photo, and you don't decide about it here.",
    "What to do with it is being worked out. Until then it stays where it is, and no hiker gets it.",
  ],
  can: [],
};

/** Said before a blurred picture is opened. */
export const BEFORE_OPENING = "If it may show a child without clothes, don't open it. Leave it for now.";

/** "locked": never. "blurred": only after a tap. "open": at once. */
export function showing(photo) {
  if (isLocked(photo)) return "locked";
  return has(photo.open, "sexual", "violence") || has(photo.reports, "intimate", "child", "violence") ? "blurred" : "open";
}

const CAN = { waiting: ["approve", "decline"], hidden: ["keep", "takeDown"], published: ["takeDown"] };
/** What can be done with a photo: "approve", "decline", "keep", "takeDown" and "block". */
export function can(photo) {
  if (showing(photo) === "locked") return LOCKED.can;
  const here = Object.hasOwn(CAN, photo.state) ? CAN[photo.state] : [];
  return here.length ? [...here, "block"] : [];
}

/** Said about the photos that the check held. This site only knows how many there are, and never gets a picture of one. */
export const HELD = "The check held them, as they may be the worst there is. Nobody opens them, and here is only how many there are. What to do with them is being worked out.";
