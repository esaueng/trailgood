// GitHub's public API, asked by the page itself and without any key: the repository is public. GitHub allows 60 questions an hour then.
// Only the pages that need it may (../answers.js), and never the one with the lines.
import { Problem } from "./ask.js";

export const REPOSITORY = "https://github.com/esaueng/trailgood-data";
const API = "https://api.github.com/repos/esaueng/trailgood-data";

async function ask(path) {
  let answer;
  try {
    answer = await fetch(API + path, { headers: { Accept: "application/vnd.github+json" }, credentials: "omit", referrerPolicy: "no-referrer", cache: "no-store" });
  } catch {
    throw new Problem(0, "GitHub doesn't answer.");
  }
  if (answer.status === 403 || answer.status === 429) throw new Problem(answer.status, "GitHub answers only 60 questions an hour. Try again later.");
  if (!answer.ok) throw new Problem(answer.status, "GitHub doesn't answer as it should.");
  return answer.json();
}

const HOUR = 3_600_000;
/**
 * `every` is how long there is between two runs at most, with some time for a run to take. The daily check is started at 9:20 and 17:20 UTC,
 * so 16 hours pass overnight. GitHub's own schedule comes hours late, and can't be counted on.
 */
export const JOBS = [
  { file: "daily.yml", name: "Daily check", every: 18 * HOUR },
  { file: "weather.yml", name: "Weather", every: 2 * HOUR },
];

const about = (run) => (run ? { at: run.run_started_at, conclusion: run.conclusion, status: run.status, address: linkOf(run.html_url) } : null);
/** Only to GitHub, whatever the answer says. */
const linkOf = (address) => (typeof address === "string" && address.startsWith(`${REPOSITORY}/`) ? address : REPOSITORY);

/** How the jobs of the trail data run: the last one that went well, the newest, and the last that failed. */
export const jobs = () =>
  Promise.all(JOBS.map(async ({ file, name, every }) => {
    const runs = (query) => ask(`/actions/workflows/${file}/runs?branch=main&${query}`).then(({ workflow_runs: all }) => all);
    const [newest, good, failed] = await Promise.all([runs("per_page=1"), runs("status=success&per_page=1"), runs("status=failure&per_page=1")]);
    return { name, every, newest: about(newest[0]), good: about(good[0]), failed: about(failed[0]) };
  }));

/** Issues that only tell what has changed. */
const NEWS = "data-change";

/** What is open: `failing` says that something doesn't run, `others` need a person, and `news` is only to read. */
export async function issues() {
  const open = (await ask("/issues?state=open&per_page=100"))
    .filter((one) => !one.pull_request)
    .map(({ title, html_url: address, labels, created_at: at }) => ({ title, at, address: linkOf(address), labels: labels.map(({ name }) => name) }));
  const isFailing = ({ labels }) => labels.some((name) => name.endsWith("-failing"));
  const isNews = ({ labels }) => labels.includes(NEWS);
  return { failing: open.filter(isFailing), news: open.filter(isNews), others: open.filter((one) => !isFailing(one) && !isNews(one)) };
}
