// Nobody can send a photo yet. What comes before that is in ../../ROADMAP.md, step 8.
import { element, heading, text } from "../../share/review/page/parts.js";
import { fill } from "./frame.js";

fill(
  heading("Photos"),
  text("Nobody can send a photo yet, so there is nothing to look at."),
  element("h2", {}, "What comes before that"),
  element("ul", {}, [
    "A check of every photo before anyone sees it. A person looks too, until a test with 1,000 photos shows how much the check misses. It is being built, and is switched off.",
    "The phone blurs faces and number plates, and sends only the spot on the trail and the month.",
    "Sign-in with Apple, without a name or an email address, so that hikers can take their photos back and be blocked.",
    "A way to report a photo, and terms and a privacy policy that say who checks them.",
  ].map((words) => element("li", {}, words))),
  text("Then the photos that the check isn't sure about wait here.", "soft"),
);
