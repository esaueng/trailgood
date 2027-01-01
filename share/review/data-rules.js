// What trailgood-data takes in a drawing that lines helped with. These are the rules of its trailgood/surveys.py (`tells`, `_named_well`,
// `_check_address`, `_TRACK` and `_WHO`), so that a person hears of it while they draw, and not when the file is there already. When they change
// there, change them here. ../test/data-rules.json has examples that both were run with.

/** Closed services. From `OTHERS` in trailgood/pages.py, without openstreetmap.org and michigan.org, as in `_CLOSED` of surveys.py. */
const CLOSED =
  "alltrails.com google.com facebook.com instagram.com x.com twitter.com youtube.com wikipedia.org wikimedia.org tripadvisor.com yelp.com hikingproject.com" +
  " mtbproject.com traillink.com gaiagps.com komoot.com strava.com wikiloc.com outdooractive.com bringfido.com mapquest.com reddit.com pinterest.com" +
  " onlyinyourstate.com roadtrippers.com hipcamp.com thedyrt.com";

/** Where trailgood-data says what these drawings are. So it can't be the source of any other. */
export const ABOUT = "https://github.com/esaueng/trailgood-data#lines-that-hikers-sent";

/** A pattern as Python reads it, where `\b` and `\d` know the letters and digits of all languages. */
const pattern = (source, flags = "") => {
  const word = String.raw`[\p{L}\p{N}_]`;
  return new RegExp(source.replaceAll(String.raw`\b`, `(?:(?<=${word})(?!${word})|(?<!${word})(?=${word}))`).replaceAll(String.raw`\d`, String.raw`\p{Nd}`), `u${flags}`);
};

const MONTH = "(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)";
/** A file, a day, a time, a key or an address. */
const TELLS = pattern(
  String.raw`\.(?:gpx|fit|tcx|kml|kmz|geojson|json|csv|zip|txt|jpe?g|png|heic)\b|@|://` +
    String.raw`|\b\d{4}[-/. ]\d{1,2}\b|\b\d{1,2}[-/.]\d{1,2}[-/.]\d{2,4}\b|\d{1,2}:\d{2}|\d{1,2}h\d{2}|\d{6}` +
    String.raw`|\b${MONTH}\b\.?,? \d|\d(?:st|nd|rd|th)?(?: of)? ${MONTH}\b` +
    String.raw`|\b(?=[a-f-]*\d)[\da-f-]{8,}\b|\b(?=[a-z]*\d)[a-z\d]{12,}\b`,
  "i",
);
const UNITS = "one|two|three|four|five|six|seven|eight|nine";
const TENS = "twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety";
const NUMBER =
  String.raw`\b(?:\d+|(?:${TENS})(?:${UNITS})?|${UNITS}|zero|ten|eleven|twelve|(?:thir|four|fif|six|seven|eigh|nine)teen|hundreds?|thousands?|dozens?` +
  String.raw`|couple|pair|several|many|few|numerous|once|twice|first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth)\b`;
const PEOPLE =
  String.raw`\b(?:hike(?:rs?|s|d)?|walk(?:ers?|s|ed)?|people|persons?|men|women|kids|children|families|groups` +
  String.raw`|users?|visitors?|runners?|friends?|members?|contributors?|senders?|visits?|visited` +
  String.raw`|trips?|outings?|recordings?|recorded|submissions?|submitted|uploads?|uploaded|sent|gps|times|tracks|traces|lines|reports)\b`;
/** How many people or walks there were, and a time of day. Looked for among the words alone. */
const COUNTS = pattern(
  String.raw`${NUMBER}.*${PEOPLE}|${PEOPLE}.*${NUMBER}|\b\d+ (?:time|track|trace|report)\b|\b(?:1|one) (?:time|track|trace|report|line)\b` +
    String.raw`|${NUMBER} (?:[ap] ?m|o ?clock|h|hrs?|hours?|mins?|minutes?)\b|\b(?:half|quarter) (?:past|to)\b|\bat \d{1,4}(?: \d\d)?$` +
    String.raw`|\b(?:noon|midnight|morning|afternoon|evening|night|tonight)\b|\bat (?:dawn|dusk|sunrise|sunset)\b`,
);

/** "3Hikers_at 8 p.m." is "3 hikers at 8 p m". */
const wordsOf = (text) => (text.normalize("NFKC").replace(/(?<=[a-z])(?=[A-Z])/g, " ").match(/[\p{L}\p{Nl}\p{No}]+|\p{Nd}+/gu) ?? []).join(" ").toLowerCase();

/** Whether a name seems to say something about a line that was sent, or about who sent it. */
export const tells = (name) => TELLS.test(name.normalize("NFKC")) || COUNTS.test(wordsOf(name));

/** Whether trailgood-data takes a file with this name, without its ending. */
export const isNamedWell = (stem) => /^[a-z]+(-[a-z0-9]+)*$/.test(stem) && !tells(stem) && !tells(stem.replaceAll("-", " "));

/** The name of the file for a trail. The first word has to be of letters alone there. */
export function stemOf(name) {
  const plain = name.normalize("NFKD").toLowerCase().replace(/[^a-z0-9]+/g, "-").slice(0, 60).replace(/^-+|-+$/g, "") || "trail";
  return /^[a-z]+(-|$)/.test(plain) ? plain : `trail-${plain}`;
}

const ADDRESS = /^https:\/\/([a-z0-9-]+(?:\.[a-z0-9-]+)+)(?:\/[!-~]*)?$/i;
const NO_SOURCE = new RegExp(`(?:^|\\.)(?:${CLOSED.replaceAll(".", "\\.").replaceAll(" ", "|")})$`);
const TRACK = /\.(?:gpx|fit|tcx|kml|kmz|geojson)(?![a-z0-9])/i;
const WHO = /@|[?&;](?:hikers?|walkers?|people|persons?|users?|senders?|sent_?by|contributors?|e?-?mail)=/i;
/** As Python's `unquote`: what isn't written right stays as it is. */
const unquoted = (text) => text.replace(/(?:%[0-9a-f]{2})+/gi, (codes) => new TextDecoder().decode(Uint8Array.from(codes.slice(1).split("%"), (code) => parseInt(code, 16))));

/** What is wrong with the link of a source, or null. "address", "closed", "who" or "track". */
export function wrongIn(link) {
  const host = ADDRESS.exec(link)?.[1].toLowerCase();
  if (!host) return "address";
  if (NO_SOURCE.test(host)) return "closed";
  if (WHO.test(unquoted(link))) return "who";
  return TRACK.test(unquoted(link.slice("https://".length + host.length + 1))) ? "track" : null;
}
