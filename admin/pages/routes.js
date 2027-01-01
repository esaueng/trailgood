// Nobody can publish a route yet. What comes before that is in ../../ROADMAP.md, step 8.
import { element, heading, text } from "../../share/review/page/parts.js";
import { fill } from "./frame.js";

fill(
  heading("Routes"),
  text("Nobody can publish a route yet, so there is nothing to look at."),
  element("h2", {}, "What comes before that"),
  element("ul", {}, [
    "The service that takes the routes, and the part in the app.",
    "Sign-in with Apple, without a name or an email address, so that hikers can take their routes back and be blocked.",
    "A check of each name, and a person who approves each route.",
  ].map((words) => element("li", {}, words))),
  text("Then the routes that wait for a yes are here.", "soft"),
);
