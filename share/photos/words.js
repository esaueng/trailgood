// What the app says about a photo, in the words of DESIGN.md. The check itself only gives the short names.
// Never accuse: the model can be wrong, and most of these happen by mistake.

export const OUTCOMES = {
  waits: "Your photo is waiting to be checked. Nobody else can see it yet.",
  person: "Somebody will look at your photo before others can see it.",
  // The same as for a photo that can't be used, without a reason: the app must not say what it was held for.
  held: "We can't use this photo. Pick another one.",
};

/** For a refused photo: the first of its reasons, or all of them below each other. */
export const REASONS = {
  file: "The app didn't get this photo ready the right way, so we didn't take it. Look for a new version of TrailGood.",
  sexual: "This photo seems to show something that isn't for everyone. Pick another one.",
  violence: "This photo seems to show somebody or something badly hurt. Pick another one.",
  hate: "There seems to be a sign or a word in this photo that insults people. Pick another one.",
  child: "There seems to be a child in this photo. Pick one without children.",
  person: "There is a face in this photo that can be recognized. Blur it or pick another one.",
  plate: "There is a number plate in this photo that can be read. Blur it or pick another one.",
  home: "This photo seems to show somebody's home or address. Pick another one.",
  papers: "There is a paper or a screen in this photo with something personal on it. Blur it or pick another one.",
  weapons: "This photo seems to be about a weapon, alcohol, tobacco or drugs. Pick one of the trail.",
  advertising: "This photo looks like advertising. Pick one of the trail.",
  elsewhere: "This photo doesn't seem to be about a trail. Pick one that helps others on the way.",
  // Only a person says these.
  place: "This photo doesn't seem to be from that spot on the trail. Move the spot or pick another one.",
  double: "There is a photo like this one already. Pick another one.",
  copyright: "Somebody told us that this photo is theirs. Pick one you took yourself.",
};
