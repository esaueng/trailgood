// The drawings in the site's own storage (../drawings.js), each with what tells it from a changed one.
import { ask, get } from "./ask.js";

export async function readDrawings() {
  const ids = await get("/api/drawings");
  const all = [];
  // A few at a time.
  const left = [...ids];
  await Promise.all(Array.from({ length: 6 }, async () => {
    while (left.length) {
      const id = left.shift();
      const answer = await ask("/api/drawings/read", { id }, [404]);
      if (answer.status !== 404) all.push({ id, etag: answer.headers.get("TrailGood-Etag"), ...(await answer.json()) });
    }
  }));
  const nameOf = ({ draft }) => draft.features[0].properties.name;
  // Those to be done first, then the newest.
  return all.sort((a, b) => (a.state !== "ready") - (b.state !== "ready") || b.saved.localeCompare(a.saved) || nameOf(a).localeCompare(nameOf(b)));
}
