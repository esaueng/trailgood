// The pieces that pages are made of. Whatever comes from outside goes in as text, never as HTML.

export const count = (number, one, many = `${one}s`) => `${number.toLocaleString("en-US")} ${number === 1 ? one : many}`;

export function element(tag, properties = {}, ...children) {
  const { on = {}, ...rest } = properties;
  const made = Object.assign(document.createElement(tag), rest);
  for (const [event, act] of Object.entries(on)) made.addEventListener(event, act);
  made.append(...children.flat().filter((child) => child !== null && child !== undefined && child !== false));
  return made;
}
export const text = (words, className = "") => element("p", { className }, words);
export const button = (words, click, className = "") => element("button", { type: "button", className, on: { click } }, words);
export const heading = (words) => element("h1", { tabIndex: -1 }, words);
