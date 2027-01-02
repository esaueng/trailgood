// What happens with a photo, by plain rules. The model only fills in the form.
import { REASONS } from "./form.js";

/** How often a model may refuse to look at a photo before nobody looks at it anymore. */
export const REFUSALS = 3;

/**
 * held     It may be the worst there is, `because` of these answers. It is put away, and nobody opens it.
 * refused  It isn't used, for these reasons.
 * person   Somebody has to look, because of these answers. None of them: because somebody looks at every photo.
 * fine     It can be shown.
 */
export function decide(form, everyPhotoToAPerson) {
  // Not sure is enough here, for both.
  if (form.child !== "no" && form.sexual !== "no") return { outcome: "held", because: { child: form.child, sexual: form.sexual } };
  const reasons = REASONS.filter((reason) => form[reason] === "yes");
  if (reasons.length) return { outcome: "refused", reasons };
  const open = REASONS.filter((reason) => form[reason] !== "no");
  if (form.trail !== "yes") open.push("trail");
  if (open.length || everyPhotoToAPerson) return { outcome: "person", reasons: open };
  return { outcome: "fine" };
}
