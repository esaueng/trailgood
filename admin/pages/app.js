// The app at Apple: TestFlight and the App Store.
import { element, heading, text } from "../../share/review/page/parts.js";
import { get } from "./ask.js";
import { fill, load, numbers, states } from "./frame.js";
import { capital, day, daysTo, number } from "./words.js";

/** Apple's words, in ours. What isn't here is said as Apple does. */
const INSIDE = { IN_BETA_TESTING: "Your own testers have it", READY_FOR_BETA_TESTING: "Ready for your own testers", PROCESSING: "Apple is still working on it", MISSING_EXPORT_COMPLIANCE: "Apple waits for an answer about encryption", EXPIRED: "It has run out", PROCESSING_EXCEPTION: "Apple couldn't work with it" };
const OUTSIDE = { IN_BETA_TESTING: "Invited testers have it", READY_FOR_BETA_TESTING: "Ready for invited testers", WAITING_FOR_BETA_REVIEW: "Waits for Apple's review", IN_BETA_REVIEW: "Apple is reviewing it", BETA_REJECTED: "Apple didn't let it through", BETA_APPROVED: "Apple let it through", READY_FOR_BETA_SUBMISSION: "Not sent to invited testers yet", EXPIRED: "It has run out", PROCESSING: "Apple is still working on it" };
const STORE = { PREPARE_FOR_SUBMISSION: "Being prepared", WAITING_FOR_REVIEW: "Waits for Apple's review", IN_REVIEW: "Apple is reviewing it", READY_FOR_DISTRIBUTION: "In the App Store", PENDING_DEVELOPER_RELEASE: "Let through, and waits for you", REJECTED: "Apple didn't let it through", METADATA_REJECTED: "Apple didn't let its texts through" };
const say = (words, state) => (state ? words[state] ?? capital(state.toLowerCase().replaceAll("_", " ")) : "Not known");

const PROBLEMS = {
  refused: "Apple doesn't take the key, or the key may not see this.",
  silent: "Apple doesn't answer.",
  missing: "This key doesn't see the app.",
};

await load("App", async () => {
  const { connected, problem, build, testers, store, feedback } = await get("/api/app");
  const title = heading("App");
  if (!connected) {
    return fill(title, text("App Store Connect isn't connected yet."),
      text("With a key, this page shows the newest build and when it runs out, how many testers and installs there are, crashes, and what testers wrote. It never shows who they are.", "soft"),
      text("How to make the key, and which role is enough for it, is in admin/README.md.", "soft"));
  }
  if (problem) return fill(title, text(PROBLEMS[problem] ?? "That can't be read now.", "care"));
  const ends = build && new Date(build.expires);
  const left = build && daysTo(ends);
  const ending = build && (build.expired || ends < Date.now() ? "It has run out. Testers can't open it." : `It runs out on ${day(ends)}, ${left === 0 ? "today" : left === 1 ? "tomorrow" : `in ${left} days`}.`);
  fill(
    title,
    build
      ? [
          states([{
            care: build.expired || left <= 14 || build.processing === "INVALID" || build.processing === "FAILED",
            title: `Build ${[build.version, build.number && `(${build.number})`].filter(Boolean).join(" ")}`,
            words: [`Uploaded on ${day(new Date(build.uploaded))}. ${ending}`, `${say(INSIDE, build.inside)}. ${say(OUTSIDE, build.outside)}.`],
          }]),
          numbers([["Testers", testers === null ? "Not known" : number(testers)], build.installs !== null && ["Installs of this build", number(build.installs)], ["Crashes of this build", number(build.crashes)]].filter(Boolean)),
          build.installs === null && text(testers === null ? "We don't know how many testers there are, so installs aren't shown." : "Fewer than 10 testers, so installs aren't shown.", "soft"),
          text("Apple counts these, and only of testers who share them.", "soft"),
        ]
      : text("There is no build yet."),
    element("h2", {}, "App Store"),
    text(store ? `Version ${store.version ?? "not known"}. ${say(STORE, store.state)}.` : "Not in the App Store, and no version is being prepared."),
    element("h2", {}, "What testers sent"),
    feedback.length
      ? element("ul", { className: "states" }, feedback.map(({ kind, when, words, device, system }) =>
          element("li", {}, element("span", { className: kind === "crash" ? "sign care" : "sign", ariaHidden: "true" }, kind === "crash" ? "!" : "“"),
            element("div", {}, element("h3", {}, `${kind === "crash" ? "Crash" : "Feedback"}${when ? `, ${day(new Date(when))}` : ""}`),
              words ? element("blockquote", {}, words) : text("Without words.", "soft"),
              text([device, system].filter(Boolean).join(", ") || "Device not known", "soft")))))
      : text("Nothing yet."),
  );
});
