// What happens with a photo, by plain rules. The model only fills in the form.
import { REASONS } from "./form.js";

/**
 * held     It may be the worst there is, `because` of these answers. It is put away, and one person settles it soon (held.js).
 * refused  It isn't used, for these reasons.
 * person   Somebody looks, as at every photo that isn't held or refused, and is warned because of these answers. There is no outcome that shows a photo without that:
 *          the owner wants to approve each one.
 */
export function decide(form) {
  // Not sure is enough here, for both.
  if (form.child !== "no" && form.sexual !== "no") return { outcome: "held", because: { child: form.child, sexual: form.sexual } };
  const reasons = REASONS.filter((reason) => form[reason] === "yes");
  if (reasons.length) return { outcome: "refused", reasons };
  const open = REASONS.filter((reason) => form[reason] !== "no");
  if (form.trail !== "yes") open.push("trail");
  return { outcome: "person", reasons: open };
}
