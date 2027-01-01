// Counts of the trail data, in the words of the data and no stronger. Without anything of the page, for the tests.
import { moment } from "./words.js";

const SHUT = ["closed", "partly_closed"];

export function summary(hikes, closures, regions) {
  const closed = { closed: 0, partly_closed: 0, no_closure_listed: 0, unknown: 0, other: 0 };
  const sure = { checked: 0, sources_agree: 0, unverified: 0, needs_review: 0, private: 0 };
  const byRegion = new Map(regions.map(({ id, name }) => [id, { name, trails: 0, closed: 0, look: 0, private: 0 }]));
  let unread = 0;
  for (const { id, region, confidence, may_be_private: isPrivate } of hikes) {
    const status = closures[id]?.access.status;
    if (!status) unread += 1;
    else closed[Object.hasOwn(closed, status) ? status : "other"] += 1;
    if (Object.hasOwn(sure, confidence)) sure[confidence] += 1;
    if (isPrivate) sure.private += 1;
    const here = byRegion.get(region);
    if (!here) continue;
    here.trails += 1;
    if (SHUT.includes(status)) here.closed += 1;
    if (confidence === "needs_review") here.look += 1;
    if (isPrivate) here.private += 1;
  }
  return { all: hikes.length, closed, sure, regions: [...byRegion.values()], look: hikes.filter(({ confidence }) => confidence === "needs_review"), unread };
}

/** How a job runs, in words. It needs care when the newest run failed or none went well for too long. */
export function jobWords({ every, newest, good, failed }, now) {
  const at = (run) => moment(new Date(run.at), now);
  const isLate = !good || now - new Date(good.at) > every;
  const hasFailed = Boolean(newest && failed && newest.at === failed.at);
  return {
    care: isLate || hasFailed,
    words: [
      hasFailed && `Failed ${at(newest)}.`,
      good ? `Last went well ${at(good)}.` : "It never went well.",
      isLate && good && !hasFailed && "That is too long ago.",
      newest?.status !== "completed" && newest && "It is running now.",
      !hasFailed && (failed ? `Failed last ${at(failed)}.` : "No failure is known."),
    ].filter(Boolean),
  };
}
