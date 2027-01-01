// What a phone or watch is called, as Apple's API only says "iPhone18_1". From the list of devices in Xcode (`device_traits.db`), December 2026.
// One that isn't here is an "iPhone" or an "Apple Watch", so nothing goes wrong when this is old.
const NAMES = {
  iPhone12: { 1: "iPhone 11", 3: "iPhone 11 Pro", 5: "iPhone 11 Pro Max", 8: "iPhone SE 2nd generation" },
  iPhone13: { 1: "iPhone 12 mini", 2: "iPhone 12", 3: "iPhone 12 Pro", 4: "iPhone 12 Pro Max" },
  iPhone14: { 2: "iPhone 13 Pro", 3: "iPhone 13 Pro Max", 4: "iPhone 13 mini", 5: "iPhone 13", 6: "iPhone SE 3rd generation", 7: "iPhone 14", 8: "iPhone 14 Plus" },
  iPhone15: { 2: "iPhone 14 Pro", 3: "iPhone 14 Pro Max", 4: "iPhone 15", 5: "iPhone 15 Plus" },
  iPhone16: { 1: "iPhone 15 Pro", 2: "iPhone 15 Pro Max" },
  iPhone17: { 1: "iPhone 16 Pro", 2: "iPhone 16 Pro Max", 3: "iPhone 16", 4: "iPhone 16 Plus", 5: "iPhone 16e" },
  iPhone18: { 1: "iPhone 17 Pro", 2: "iPhone 17 Pro Max", 3: "iPhone 17", 4: "iPhone Air", 5: "iPhone 17e" },
  iPhone19: { 2: "iPhone 18 Pro", 3: "iPhone 18 Pro Max", 4: "iPhone Duo", 7: "iPhone 18 Pro Max" },
  Watch6: { 1: "Apple Watch Series 6", 2: "Apple Watch Series 6", 3: "Apple Watch Series 6", 4: "Apple Watch Series 6", 6: "Apple Watch Series 7", 7: "Apple Watch Series 7", 8: "Apple Watch Series 7", 9: "Apple Watch Series 7", 10: "Apple Watch SE", 11: "Apple Watch SE", 12: "Apple Watch SE", 13: "Apple Watch SE", 14: "Apple Watch Series 8", 15: "Apple Watch Series 8", 16: "Apple Watch Series 8", 17: "Apple Watch Series 8", 18: "Apple Watch Ultra" },
  Watch7: { 1: "Apple Watch Series 9", 2: "Apple Watch Series 9", 3: "Apple Watch Series 9", 4: "Apple Watch Series 9", 5: "Apple Watch Ultra 2", 8: "Apple Watch Series 10", 9: "Apple Watch Series 10", 10: "Apple Watch Series 10", 11: "Apple Watch Series 10", 12: "Apple Watch Ultra 3", 13: "Apple Watch SE 3", 14: "Apple Watch SE 3", 15: "Apple Watch SE 3", 16: "Apple Watch SE 3", 17: "Apple Watch Series 11", 18: "Apple Watch Series 11", 19: "Apple Watch Series 11", 20: "Apple Watch Series 11" },
  Watch8: { 1: "Apple Watch Ultra 4", 2: "Apple Watch Series 12", 3: "Apple Watch Series 12", 4: "Apple Watch Series 12", 5: "Apple Watch Series 12" },
};

const KINDS = [[/^iPhone/, "iPhone"], [/^iPad/, "iPad"], [/^Watch/, "Apple Watch"]];
/** Only what kind it is, or null. */
export const kindOf = (model) => KINDS.find(([begins]) => typeof model === "string" && begins.test(model))?.[1] ?? null;

/** What people call it. */
export function nameOf(model) {
  const [, family, number] = (typeof model === "string" && /^([A-Za-z]+\d+)[_,](\d+)$/.exec(model)) || [];
  return (Object.hasOwn(NAMES, family) && NAMES[family][number]) || kindOf(model);
}
