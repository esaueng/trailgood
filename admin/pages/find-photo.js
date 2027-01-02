// Which published photos somebody may mean who writes to us. They know the trail, perhaps the month, and what they saw (photos.js has the page).

/** Trails at once. Whoever wants another one types more of its name. */
export const SHOWN = 40;

/** Words in any order and in any case, each of which has to be somewhere in it. */
const has = (name, words) => words.toLowerCase().split(/[\s-]+/).every((word) => name.toLowerCase().includes(word));

/** The months that there are photos from, the newest first. */
export const monthsOf = (photos) => [...new Set(photos.map(({ month }) => month))].sort().reverse();

/**
 * The trails whose photos it can be, by name: `{ trail, name, photos }`, the newest month first. `names` has the names by ID. A trail without one is found
 * by its ID, as that is made of its name.
 */
export function byTrail(photos, names, { words = "", month = "" } = {}) {
  const trails = new Map();
  for (const photo of photos) {
    if (month && photo.month !== month) continue;
    if (!trails.has(photo.trail)) trails.set(photo.trail, { trail: photo.trail, name: names.get(photo.trail) ?? photo.trail, photos: [] });
    trails.get(photo.trail).photos.push(photo);
  }
  const found = [...trails.values()].filter(({ trail, name }) => has(`${name} ${trail.replaceAll("-", " ")}`, words.trim()));
  // Those of one month stay as they are on the list.
  for (const one of found) one.photos.sort((a, b) => (a.month < b.month ? 1 : a.month > b.month ? -1 : 0));
  return found.sort((a, b) => a.name.localeCompare(b.name, "en") || (a.trail < b.trail ? -1 : 1));
}
