// How likely a "yes" has to be for the words in the form (form.js). The numbers themselves are a secret of the Worker, `LIMITS`: whoever knows them
// could change a picture until nobody is warned about it. This file only says how they are written, and how loose they may be at most.

/**
 * The limits until January 2, 2027, when everybody could read them here. What is used now may be stricter, and never looser: the owner wants it to be
 * very careful, so that takes a change of this file, and not just of a setting.
 */
const [WORST, REST] = [{ no: 0.05, yes: 0.3 }, { no: 0.1, yes: 0.8 }];
export const LOOSEST = {
  sexual: WORST, violence: WORST, hate: WORST, child: WORST,
  person: REST, plate: REST, home: REST, papers: REST, weapons: REST, advertising: REST, elsewhere: REST,
  // The only one where "yes" is good.
  trail: { no: 0.1, yes: 0.7 },
};

/**
 * From the text of the secret: for each question its name, up to where it is a "no", and from where on a "yes", with commas in between. "home 0.01 0.02, …"
 * Null unless each is there once and none is looser than it may be. Then no photo is looked at, and they wait.
 */
export function limitsIn(text) {
  if (typeof text !== "string") return null;
  const limits = {};
  for (const part of text.split(",")) {
    const [, name, no, yes] = /^\s*([a-z]+) (0\.\d{1,4}) (0\.\d{1,4})\s*$/.exec(part) ?? [];
    if (!name || !Object.hasOwn(LOOSEST, name) || Object.hasOwn(limits, name)) return null;
    limits[name] = { no: Number(no), yes: Number(yes) };
  }
  const isCareful = ([name, most]) => {
    const { no, yes } = limits[name] ?? {};
    if (!(no > 0 && no < yes)) return false;
    return name === "trail" ? yes >= most.yes : no <= most.no && yes <= most.yes;
  };
  return Object.entries(LOOSEST).every(isCareful) ? limits : null;
}
